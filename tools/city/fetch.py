"""Download com cache local de segmentos e edificios do Overture Maps + limites IBGE."""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Any

import overturemaps
import pyarrow.parquet as pq
import requests
from shapely import wkb as shapely_wkb
from shapely.geometry import Point, shape
from shapely.geometry.base import BaseGeometry
from shapely.ops import unary_union

from .project import LocalProjection

MPH_TO_KMH = 1.609344
MS_TO_KMH = 3.6

DEFAULT_WIDTHS_M: dict[str, float] = {
    "motorway": 11.0,
    "trunk": 10.5,
    "primary": 9.0,
    "secondary": 8.0,
    "tertiary": 7.5,
    "residential": 7.0,
    "living_street": 6.5,
    "unclassified": 7.0,
    "service": 4.5,
    "track": 5.0,
}

DEFAULT_SPEED_LIMITS_KMH: dict[str, int] = {
    "motorway": 100,
    "trunk": 80,
    "primary": 60,
    "secondary": 50,
    "tertiary": 40,
    "residential": 30,
    "living_street": 20,
    "unclassified": 40,
    "service": 20,
    "track": 25,
}

_DESIRED_SEGMENT_COLUMNS = (
    "id",
    "subtype",
    "class",
    "subclass",
    "subclass_rules",
    "names",
    "connectors",
    "road_surface",
    "road_flags",
    "width_rules",
    "level_rules",
    "access_restrictions",
    "speed_limits",
    "prohibited_transitions",
    "geometry",
)

_DESIRED_BUILDING_COLUMNS = (
    "id",
    "class",
    "subtype",
    "height",
    "num_floors",
    "is_underground",
    "geometry",
)

_MOTOR_MODES = {"motor_vehicle", "car", "motorcycle"}


def _circle_boundary_geom(center_lat: float, center_lon: float, radius_m: float, proj: LocalProjection) -> BaseGeometry:
    cx, cz = proj.lonlat_to_xz(center_lon, center_lat)
    return Point(cx, cz).buffer(radius_m, resolution=32)


def _ibge_boundary_geom(ibge_code: str, cache_dir: Path, proj: LocalProjection) -> BaseGeometry:
    cache_file = cache_dir / "boundary.geojson"
    if not cache_file.exists():
        url = (
            f"https://servicodados.ibge.gov.br/api/v3/malhas/municipios/{ibge_code}"
            "?formato=application/vnd.geo+json&qualidade=maxima"
        )
        resp = requests.get(url, timeout=30)
        resp.raise_for_status()
        cache_file.write_bytes(resp.content)

    gj = json.loads(cache_file.read_text(encoding="utf-8"))
    geoms = []
    if gj.get("type") == "FeatureCollection":
        for feat in gj.get("features", []):
            geoms.append(proj.geom_to_xz(shape(feat["geometry"])))
    elif gj.get("type") == "Feature":
        geoms.append(proj.geom_to_xz(shape(gj["geometry"])))
    else:
        geoms.append(proj.geom_to_xz(shape(gj)))
    return unary_union(geoms)


def _wgs84_bbox_from_local(bounds_xz: tuple[float, float, float, float], origin_lat: float, origin_lon: float, margin_m: float = 150.0) -> tuple[float, float, float, float]:
    minx, minz, maxx, maxz = bounds_xz
    minx -= margin_m
    minz -= margin_m
    maxx += margin_m
    maxz += margin_m
    # Aproximacao segura em torno de -29.8 deg (1 deg lat ~ 110850 m, 1 deg lon ~ 96650 m)
    m_per_lat = 110850.0
    m_per_lon = 111320.0 * math.cos(math.radians(origin_lat))
    # Lembrete: +z = Sul = -north
    min_lon = origin_lon + minx / m_per_lon
    max_lon = origin_lon + maxx / m_per_lon
    min_lat = origin_lat - maxz / m_per_lat
    max_lat = origin_lat - minz / m_per_lat
    return (min_lon, min_lat, max_lon, max_lat)


def _download_overture_parquet(overture_type: str, bbox: tuple[float, float, float, float], out_path: Path) -> None:
    if out_path.exists():
        return
    out_path.parent.mkdir(parents=True, exist_ok=True)
    reader = overturemaps.record_batch_reader(overture_type, bbox=bbox)
    if reader is None:
        raise RuntimeError(f"overturemaps.record_batch_reader retornou None para {overture_type}")
    table = reader.read_all()
    pq.write_table(table, out_path)


def _read_parquet_safe(path: Path, desired_columns: tuple[str, ...]) -> list[dict[str, Any]]:
    """Lê apenas colunas presentes no schema do Parquet, garantindo fallback seguro."""
    pf = pq.ParquetFile(path)
    available = set(pf.schema_arrow.names)
    cols = [c for c in desired_columns if c in available]
    if not cols:
        return []
    return pq.read_table(path, columns=cols).to_pylist()


def _extract_primary_name(names_val: Any) -> str | None:
    if isinstance(names_val, dict):
        primary = names_val.get("primary")
        if primary:
            return str(primary)
    return None


def _normalize_between(between_val: Any) -> list[float] | None:
    if isinstance(between_val, (list, tuple)) and len(between_val) >= 2:
        a, b = between_val[0], between_val[1]
        if isinstance(a, (int, float)) and isinstance(b, (int, float)):
            return [max(0.0, min(1.0, float(a))), max(0.0, min(1.0, float(b)))]
    return None


def _between_span(between: list[float] | None) -> float:
    if not between:
        return 1.0
    return max(0.0, between[1] - between[0])


def _extract_rule_value(rules_val: Any) -> Any:
    if isinstance(rules_val, list):
        for item in rules_val:
            if isinstance(item, dict) and item.get("value") is not None:
                return item["value"]
    return None


def _extract_width_m(width_rules: Any) -> float | None:
    """Extrai largura em metros priorizando a regra de maior cobertura."""
    if not isinstance(width_rules, list):
        return None
    best_val: float | None = None
    best_span = -1.0
    for item in width_rules:
        if not isinstance(item, dict):
            continue
        val = item.get("value")
        if not isinstance(val, (int, float)) or val <= 0:
            continue
        span = _between_span(_normalize_between(item.get("between")))
        if span > best_span:
            best_span = span
            best_val = float(val)
    return best_val


def normalize_connectors(connectors_val: Any) -> list[dict[str, Any]]:
    """Normaliza conectores topológicos para lista ordenada de {connector_id, at}."""
    if not isinstance(connectors_val, list):
        return []
    out: list[dict[str, Any]] = []
    for item in connectors_val:
        if not isinstance(item, dict):
            continue
        cid = item.get("connector_id")
        at = item.get("at")
        if cid is None or not isinstance(at, (int, float)):
            continue
        out.append({"connector_id": str(cid), "at": max(0.0, min(1.0, float(at)))})
    out.sort(key=lambda c: c["at"])
    return out


def _speed_to_kmh(speed_obj: Any) -> float | None:
    if isinstance(speed_obj, (int, float)):
        return round(float(speed_obj), 2)
    if not isinstance(speed_obj, dict):
        return None
    val = speed_obj.get("value")
    if not isinstance(val, (int, float)) or val <= 0:
        return None
    unit = str(speed_obj.get("unit") or "km/h").strip().lower()
    if unit in {"mph", "mi/h"}:
        return round(float(val) * MPH_TO_KMH, 2)
    if unit in {"m/s", "mps"}:
        return round(float(val) * MS_TO_KMH, 2)
    return round(float(val), 2)


def normalize_speed_limits(speed_val: Any) -> tuple[list[dict[str, Any]], float | None, float | None, float | None]:
    """Extrai limites de velocidade em km/h e heading (forward/backward/both)."""
    if not isinstance(speed_val, list):
        return [], None, None, None

    entries: list[dict[str, Any]] = []
    fwd_kmh: float | None = None
    bwd_kmh: float | None = None
    both_kmh: float | None = None

    for sl in speed_val:
        if not isinstance(sl, dict):
            continue
        max_kmh = _speed_to_kmh(sl.get("max_speed"))
        min_kmh = _speed_to_kmh(sl.get("min_speed"))
        when = sl.get("when") if isinstance(sl.get("when"), dict) else {}
        raw_heading = str(when.get("heading") or "").strip().lower()
        heading = raw_heading if raw_heading in {"forward", "backward"} else "both"
        mode = [str(m) for m in (when.get("mode") or []) if m] if isinstance(when.get("mode"), list) else []
        between = _normalize_between(sl.get("between"))

        if max_kmh is None and min_kmh is None:
            continue

        entries.append(
            {
                "max_kmh": max_kmh,
                "min_kmh": min_kmh,
                "heading": heading,
                "mode": mode,
                "between": between,
                "is_variable": bool(sl.get("is_max_speed_variable")),
            }
        )

        # Prioriza limites gerais (sem restricao de modo ou para motor_vehicle/car)
        applies_motor = not mode or any(m in _MOTOR_MODES for m in mode)
        if applies_motor and max_kmh is not None:
            if heading == "forward" and fwd_kmh is None:
                fwd_kmh = max_kmh
            elif heading == "backward" and bwd_kmh is None:
                bwd_kmh = max_kmh
            elif heading == "both" and both_kmh is None:
                both_kmh = max_kmh

    eff_fwd = fwd_kmh if fwd_kmh is not None else both_kmh
    eff_bwd = bwd_kmh if bwd_kmh is not None else both_kmh
    primary = eff_fwd if eff_fwd is not None else eff_bwd
    return entries, primary, eff_fwd, eff_bwd


def normalize_access_restrictions(access_val: Any) -> dict[str, Any]:
    """Detecta sentido único (oneway) e restrições gerais/veiculares de acesso."""
    if not isinstance(access_val, list):
        return {
            "rules": [],
            "is_oneway": False,
            "oneway_direction": None,
            "allows_motor_vehicle": True,
            "is_private": False,
        }

    rules: list[dict[str, Any]] = []
    denied_fwd = False
    denied_bwd = False
    allowed_fwd = False
    allowed_bwd = False
    general_denied = False
    general_allowed = False
    is_private = False

    for ar in access_val:
        if not isinstance(ar, dict):
            continue
        access_type = str(ar.get("access_type") or "").strip().lower()
        when = ar.get("when") if isinstance(ar.get("when"), dict) else {}
        heading = str(when.get("heading") or "").strip().lower() or None
        during = when.get("during")
        mode = [str(m) for m in (when.get("mode") or []) if m] if isinstance(when.get("mode"), list) else []
        recognized = [str(rc) for rc in (when.get("recognized") or []) if rc] if isinstance(when.get("recognized"), list) else []
        between = _normalize_between(ar.get("between"))

        rules.append(
            {
                "access_type": access_type,
                "heading": heading,
                "mode": mode,
                "recognized": recognized,
                "during": str(during) if during else None,
                "between": between,
            }
        )

        if "as_private" in recognized:
            is_private = True

        # Ignora janelas temporais ou segmentos muito parciais ao inferir oneway permanente
        if during or _between_span(between) < 0.75:
            continue

        applies_motor = not mode or any(m in _MOTOR_MODES for m in mode)
        if not applies_motor:
            continue

        if access_type == "denied":
            if heading == "backward":
                denied_bwd = True
            elif heading == "forward":
                denied_fwd = True
            elif heading is None:
                general_denied = True
        elif access_type in {"allowed", "designated"}:
            if heading == "forward":
                allowed_fwd = True
            elif heading == "backward":
                allowed_bwd = True
            elif heading is None and not recognized:
                general_allowed = True

    is_oneway = False
    oneway_direction: str | None = None
    if denied_bwd and not denied_fwd:
        is_oneway = True
        oneway_direction = "forward"
    elif denied_fwd and not denied_bwd:
        is_oneway = True
        oneway_direction = "backward"
    elif allowed_fwd and not allowed_bwd:
        is_oneway = True
        oneway_direction = "forward"
    elif allowed_bwd and not allowed_fwd:
        is_oneway = True
        oneway_direction = "backward"

    allows_motor = not (general_denied and not general_allowed)
    return {
        "rules": rules,
        "is_oneway": is_oneway,
        "oneway_direction": oneway_direction,
        "allows_motor_vehicle": allows_motor,
        "is_private": is_private,
    }


def normalize_prohibited_transitions(pt_val: Any) -> list[dict[str, Any]]:
    """Extrai restrições de conversão nos conectores."""
    if not isinstance(pt_val, list):
        return []
    out: list[dict[str, Any]] = []
    for item in pt_val:
        if not isinstance(item, dict):
            continue
        seq_raw = item.get("sequence")
        seq: list[dict[str, str]] = []
        if isinstance(seq_raw, list):
            for step in seq_raw:
                if not isinstance(step, dict):
                    continue
                cid = step.get("connector_id")
                sid = step.get("segment_id")
                if cid and sid:
                    seq.append({"connector_id": str(cid), "segment_id": str(sid)})
        if not seq:
            continue
        when_raw = item.get("when") if isinstance(item.get("when"), dict) else {}
        when_norm = {
            "heading": str(when_raw.get("heading")).lower() if when_raw.get("heading") else None,
            "during": str(when_raw.get("during")) if when_raw.get("during") else None,
            "mode": [str(m) for m in (when_raw.get("mode") or []) if m] if isinstance(when_raw.get("mode"), list) else [],
            "recognized": [str(r) for r in (when_raw.get("recognized") or []) if r] if isinstance(when_raw.get("recognized"), list) else [],
        }
        out.append(
            {
                "sequence": seq,
                "final_heading": str(item.get("final_heading")).lower() if item.get("final_heading") else None,
                "when": when_norm,
                "between": _normalize_between(item.get("between")),
            }
        )
    return out


def normalize_subclass(subclass_val: Any, subclass_rules_val: Any) -> tuple[str | None, list[dict[str, Any]]]:
    """Extrai subclass e subclass_rules normalizados."""
    rules: list[dict[str, Any]] = []
    if isinstance(subclass_rules_val, list):
        for sr in subclass_rules_val:
            if not isinstance(sr, dict):
                continue
            val = sr.get("value")
            if val:
                rules.append({"value": str(val), "between": _normalize_between(sr.get("between"))})
    sub = str(subclass_val) if subclass_val else (rules[0]["value"] if rules else None)
    return sub, rules


def normalize_road_flags(road_flags_val: Any, level_rules_val: Any, rclass: str, subclass: str | None, subclass_rules: list[dict[str, Any]]) -> dict[str, Any]:
    """Normaliza road_flags (is_bridge, is_tunnel, is_link, is_roundabout, etc.)."""
    flag_set: set[str] = set()
    flag_rules: list[dict[str, Any]] = []
    if isinstance(road_flags_val, list):
        for rf in road_flags_val:
            if not isinstance(rf, dict):
                continue
            vals = [str(v) for v in (rf.get("values") or []) if v] if isinstance(rf.get("values"), list) else []
            if vals:
                flag_set.update(vals)
                flag_rules.append({"values": vals, "between": _normalize_between(rf.get("between"))})

    is_tunnel = "is_tunnel" in flag_set
    is_bridge = "is_bridge" in flag_set
    if isinstance(level_rules_val, list):
        for lr in level_rules_val:
            if not isinstance(lr, dict):
                continue
            lv = lr.get("value")
            if isinstance(lv, (int, float)):
                if lv < 0:
                    is_tunnel = True
                elif lv > 0:
                    is_bridge = True

    sub_vals = {sr["value"] for sr in subclass_rules}
    if subclass:
        sub_vals.add(subclass)

    is_link = ("is_link" in flag_set) or ("link" in sub_vals) or rclass.endswith("_link")
    is_roundabout = ("is_roundabout" in flag_set) or ("roundabout" in sub_vals) or (rclass == "roundabout")

    return {
        "flags": sorted(flag_set),
        "flag_rules": flag_rules,
        "is_tunnel": is_tunnel,
        "is_bridge": is_bridge,
        "is_link": is_link,
        "is_roundabout": is_roundabout,
    }


def estimate_lanes(
    rclass: str,
    width_m: float | None,
    is_oneway: bool = False,
    oneway_direction: str | None = None,
    is_link: bool = False,
) -> tuple[int, int, float]:
    """Estima (lanes_forward, lanes_backward, lane_width_m) a partir da largura e classe viária."""
    eff_width = float(width_m) if (width_m is not None and 2.5 <= float(width_m) <= 30.0) else DEFAULT_WIDTHS_M.get(rclass, 7.0)

    if rclass in {"motorway", "trunk", "primary"}:
        target_lane_w = 3.5
    elif rclass in {"secondary", "tertiary"}:
        target_lane_w = 3.4
    elif rclass in {"residential", "unclassified"}:
        target_lane_w = 3.2
    else:
        target_lane_w = 3.0

    if is_oneway:
        if is_link and width_m is None:
            total = 1
        elif rclass in {"service", "track", "living_street"} and eff_width < 5.5:
            total = 1
        else:
            total = max(1, min(6, int(round(eff_width / target_lane_w))))
        lane_w = round(eff_width / total, 2)
        if oneway_direction == "backward":
            return 0, total, lane_w
        return total, 0, lane_w

    # Via bidirecional: pelo menos 1 faixa por sentido
    if rclass in {"service", "track", "living_street"} and eff_width < 5.5:
        per_dir = 1
    else:
        per_dir = max(1, min(4, int(round((eff_width * 0.5) / target_lane_w))))
    total = per_dir * 2
    lane_w = round(eff_width / total, 2)
    return per_dir, per_dir, lane_w


def fetch_city_data(
    city_id: str,
    city_cfg: dict[str, Any],
    origin_lat: float,
    origin_lon: float,
    cache_root: Path,
) -> tuple[BaseGeometry, list[dict[str, Any]], list[dict[str, Any]]]:
    """Retorna (boundary_xz, road_records_xz, building_records_xz) em metros locais."""
    proj = LocalProjection.from_origin(origin_lat, origin_lon)
    cache_dir = cache_root / city_id
    cache_dir.mkdir(parents=True, exist_ok=True)

    if "radius_m" in city_cfg:
        lat, lon = city_cfg["center"]
        boundary_xz = _circle_boundary_geom(lat, lon, float(city_cfg["radius_m"]), proj)
    elif "ibge_code" in city_cfg:
        boundary_xz = _ibge_boundary_geom(str(city_cfg["ibge_code"]), cache_dir, proj)
    else:
        raise ValueError(f"Configuracao de cidade invalida para {city_id}: {city_cfg}")

    bbox = _wgs84_bbox_from_local(boundary_xz.bounds, origin_lat, origin_lon, margin_m=180.0)
    seg_path = cache_dir / "segments.parquet"
    bld_path = cache_dir / "buildings.parquet"
    _download_overture_parquet("segment", bbox, seg_path)
    _download_overture_parquet("building", bbox, bld_path)

    seg_table = _read_parquet_safe(seg_path, _DESIRED_SEGMENT_COLUMNS)

    road_records: list[dict[str, Any]] = []
    for row in seg_table:
        if row.get("subtype") != "road":
            continue
        geom_wkb = row.get("geometry")
        if not geom_wkb:
            continue
        geom_ll = shapely_wkb.loads(geom_wkb)
        geom_xz = proj.geom_to_xz(geom_ll)
        if geom_xz.is_empty:
            continue

        rclass = str(row.get("class") or "unclassified")
        width_val = _extract_width_m(row.get("width_rules"))
        surface_val = _extract_rule_value(row.get("road_surface"))
        connectors = normalize_connectors(row.get("connectors"))
        subclass, subclass_rules = normalize_subclass(row.get("subclass"), row.get("subclass_rules"))
        flags_info = normalize_road_flags(
            row.get("road_flags"),
            row.get("level_rules"),
            rclass,
            subclass,
            subclass_rules,
        )
        speed_entries, speed_kmh, speed_fwd_kmh, speed_bwd_kmh = normalize_speed_limits(row.get("speed_limits"))
        access_info = normalize_access_restrictions(row.get("access_restrictions"))
        prohibited = normalize_prohibited_transitions(row.get("prohibited_transitions"))

        lanes_fwd, lanes_bwd, lane_width_m = estimate_lanes(
            rclass=rclass,
            width_m=width_val,
            is_oneway=access_info["is_oneway"],
            oneway_direction=access_info["oneway_direction"],
            is_link=flags_info["is_link"],
        )

        road_records.append(
            {
                "id": str(row["id"]),
                "class": rclass,
                "name": _extract_primary_name(row.get("names")),
                "is_tunnel": flags_info["is_tunnel"],
                "is_bridge": flags_info["is_bridge"],
                "is_link": flags_info["is_link"],
                "is_roundabout": flags_info["is_roundabout"],
                "road_flags": flags_info["flags"],
                "road_flag_rules": flags_info["flag_rules"],
                "subclass": subclass,
                "subclass_rules": subclass_rules,
                "width": width_val,
                "surface": str(surface_val) if surface_val is not None else None,
                "connectors": connectors,
                "speed_limits": speed_entries,
                "speed_limit_kmh": speed_kmh,
                "speed_limit_forward_kmh": speed_fwd_kmh,
                "speed_limit_backward_kmh": speed_bwd_kmh,
                "access_restrictions": access_info["rules"],
                "is_oneway": access_info["is_oneway"],
                "oneway_direction": access_info["oneway_direction"],
                "allows_motor_vehicle": access_info["allows_motor_vehicle"],
                "is_private": access_info["is_private"],
                "prohibited_transitions": prohibited,
                "lanes_forward": lanes_fwd,
                "lanes_backward": lanes_bwd,
                "lanes_total": lanes_fwd + lanes_bwd,
                "lane_width_m": lane_width_m,
                "geom": geom_xz,
            }
        )

    bld_table = _read_parquet_safe(bld_path, _DESIRED_BUILDING_COLUMNS)

    building_records: list[dict[str, Any]] = []
    for row in bld_table:
        if row.get("is_underground") is True:
            continue
        geom_wkb = row.get("geometry")
        if not geom_wkb:
            continue
        geom_ll = shapely_wkb.loads(geom_wkb)
        geom_xz = proj.geom_to_xz(geom_ll)
        if geom_xz.is_empty:
            continue
        height = row.get("height")
        num_floors = row.get("num_floors")
        bclass = row.get("class")
        bsubtype = row.get("subtype")
        building_records.append(
            {
                "id": str(row["id"]),
                "class": str(bclass) if bclass else None,
                "subtype": str(bsubtype) if bsubtype else None,
                "height": float(height) if height is not None else None,
                "num_floors": int(num_floors) if num_floors is not None else None,
                "geom": geom_xz,
            }
        )

    return boundary_xz, road_records, building_records
