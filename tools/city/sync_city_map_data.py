"""Gera src/shared/CityMapData.luau com geometria vetorial 2D, limites IBGE, vias e marcos das 3 cidades."""

from __future__ import annotations

import json
import math
from pathlib import Path
import unicodedata
from typing import Any

import pyarrow.parquet as pq
from shapely import wkb as shapely_wkb
from shapely.geometry import LineString, MultiLineString, Point, Polygon, shape
from shapely.ops import linemerge, unary_union

from .project import CalibrationResult, LocalProjection, normalize_street_name

REPO_ROOT = Path(__file__).resolve().parents[2]
CITIES_CFG_PATH = Path(__file__).resolve().parent / "cities.json"
CAMPUS_JSON_PATH = REPO_ROOT / "data" / "campus.json"
OUT_LUAU_PATH = REPO_ROOT / "src" / "shared" / "CityMapData.luau"

CITY_SPECS = [
    {
        "id": "sapucaia",
        "name": "Sapucaia do Sul",
        "shortName": "Sapucaia",
        "color": (47, 158, 65),
        "borderColor": (84, 224, 108),
        "landColor": (20, 42, 32),
        "urbanColor": (31, 66, 49),
    },
    {
        "id": "sao_leopoldo",
        "name": "São Leopoldo",
        "shortName": "São Leopoldo",
        "color": (56, 152, 236),
        "borderColor": (96, 186, 255),
        "landColor": (20, 34, 50),
        "urbanColor": (31, 54, 80),
    },
    {
        "id": "portao",
        "name": "Portão",
        "shortName": "Portão",
        "color": (235, 170, 48),
        "borderColor": (255, 202, 92),
        "landColor": (42, 34, 20),
        "urbanColor": (66, 53, 30),
    },
]

CITY_NAME_BY_ID = {spec["id"]: spec["name"] for spec in CITY_SPECS}

LANDMARK_RULES: dict[str, list[tuple[str, str, str]]] = {
    "sapucaia": [
        ("lm_sap_br116", "Rodovia BR-116", "Rodovia Federal — Eixo Sapucaia"),
        ("lm_sap_ers118", "Rodovia Mário Quintana", "ERS-118 — Leste de Sapucaia"),
        ("lm_sap_av_sapucaia", "Avenida Sapucaia", "Centro — Avenida Sapucaia"),
        ("lm_sap_joao_pereira", "Avenida João Pereira de Vargas", "Corredor Central — Camboim / Centro"),
        ("lm_sap_rubem_berta", "Avenida Rubem Berta", "Bairro Vargas / Pasqualini"),
        ("lm_sap_maua", "Avenida Mauá", "Ligação Sapucaia ↔ São Leopoldo"),
        ("lm_sap_americo", "Avenida Américo Vespúcio", "Bairro Capão da Cruz / Fortuna"),
        ("lm_sap_copacabana", "Avenida Copacabana", "Piratini — Acesso ao IFSul"),
    ],
    "sao_leopoldo": [
        ("lm_sl_br116", "Rodovia BR-116", "Rodovia Federal — Eixo São Leopoldo"),
        ("lm_sl_rs240", "Rodovia Maria Emília de Paula", "RS-240 — Scharlau / Ligação Portão"),
        ("lm_sl_maua", "Avenida Mauá", "Centro / Rio Branco — São Leopoldo"),
        ("lm_sl_feitoria", "Avenida Feitoria", "Bairro Feitoria — Leste"),
        ("lm_sl_joao_correa", "Avenida João Corrêa", "Centro / Vicentina"),
        ("lm_sl_unisinos", "Avenida Unisinos", "Cristo Rei / Acesso Unisinos"),
        ("lm_sl_imperatriz", "Avenida Imperatriz Dona Leopoldina", "Pinheiro / São João Batista"),
        ("lm_sl_salgado_filho", "Avenida Senador Salgado Filho", "Scharlau / Campina"),
    ],
    "portao": [
        ("lm_por_rs240", "Rodovia Maria Emília de Paula", "RS-240 — Eixo Portão"),
        ("lm_por_julio", "Rua Júlio de Castilhos", "Centro de Portão"),
        ("lm_por_portao", "Rua Portão", "Ligação Estação Portão / RS-240"),
        ("lm_por_brasil", "Avenida Brasil", "Centro — Avenida Brasil"),
        ("lm_por_campo_grande", "Rua Campo Grande", "Bairro Campo Grande / Norte"),
        ("lm_por_boa_vista", "Rua Boa Vista", "Bairro Boa Vista"),
        ("lm_por_sanga_funda", "Estrada Sanga Funda", "Oeste / Zona Rural de Portão"),
        ("lm_por_correa", "Estrada dos Corrêa", "Norte de Portão"),
    ],
}

ROAD_CLASS_WEIGHT = {
    "motorway": 5,
    "trunk": 4,
    "primary": 3,
    "secondary": 2,
    "tertiary": 1,
    "residential": 0,
}


def ascii_search(text: str) -> str:
    s = unicodedata.normalize("NFKD", text or "")
    s = "".join(ch for ch in s if not unicodedata.combining(ch))
    return " ".join(s.lower().split())


def lua_str(text: str) -> str:
    return json.dumps(text, ensure_ascii=False)


def _extract_linestrings(geom: Any) -> list[LineString]:
    if geom is None or geom.is_empty:
        return []
    if geom.geom_type == "LineString":
        return [geom] if geom.length > 0.5 else []
    if hasattr(geom, "geoms"):
        out: list[LineString] = []
        for g in geom.geoms:
            out.extend(_extract_linestrings(g))
        return out
    return []


def _extract_polygons(geom: Any) -> list[Polygon]:
    if geom is None or geom.is_empty:
        return []
    if geom.geom_type == "Polygon":
        return [geom]
    if hasattr(geom, "geoms"):
        out: list[Polygon] = []
        for g in geom.geoms:
            out.extend(_extract_polygons(g))
        return out
    return []


def _ring_to_segs(coords: list[tuple[float, float]]) -> list[int]:
    segs: list[int] = []
    if len(coords) < 2:
        return segs
    for i in range(len(coords) - 1):
        x1, z1 = int(round(coords[i][0])), int(round(coords[i][1]))
        x2, z2 = int(round(coords[i + 1][0])), int(round(coords[i + 1][1]))
        if x1 != x2 or z1 != z2:
            segs.extend((x1, z1, x2, z2))
    return segs


def _lines_to_segs(geoms: list[Any], tol_m: float, min_len_m: float) -> list[int]:
    if not geoms:
        return []
    merged = linemerge(unary_union(geoms))
    segs: list[int] = []
    for ln in _extract_linestrings(merged):
        if ln.length < min_len_m:
            continue
        simp = ln.simplify(tol_m, preserve_topology=False)
        coords = list(simp.coords)
        for i in range(len(coords) - 1):
            x1, z1 = int(round(coords[i][0])), int(round(coords[i][1]))
            x2, z2 = int(round(coords[i + 1][0])), int(round(coords[i + 1][1]))
            if x1 != x2 or z1 != z2:
                segs.extend((x1, z1, x2, z2))
    return segs


def _format_int_array(nums: list[int], indent: str = "\t", per_line: int = 20) -> list[str]:
    if not nums:
        return [f"{indent}{{}}"]
    lines = [f"{indent}{{"]
    for i in range(0, len(nums), per_line):
        chunk = ", ".join(str(v) for v in nums[i : i + per_line])
        lines.append(f"{indent}\t{chunk},")
    lines.append(f"{indent}}}")
    return lines


def _load_boundary_geom(city_id: str, proj: LocalProjection) -> Any:
    bfile = REPO_ROOT / "data" / "cache" / city_id / "boundary.geojson"
    gj = json.loads(bfile.read_text(encoding="utf-8"))
    if gj.get("type") == "FeatureCollection":
        geoms = [proj.geom_to_xz(shape(feat["geometry"])) for feat in gj.get("features", [])]
    elif gj.get("type") == "Feature":
        geoms = [proj.geom_to_xz(shape(gj["geometry"]))]
    else:
        geoms = [proj.geom_to_xz(shape(gj))]
    return unary_union(geoms)


def _midpoint_on_geom(geom: Any) -> tuple[int, int] | None:
    lines = _extract_linestrings(geom)
    if not lines:
        return None
    best = max(lines, key=lambda ln: ln.length)
    pt = best.interpolate(0.5, normalized=True)
    return int(round(pt.x)), int(round(pt.y))


def generate_city_map_data(out_path: Path = OUT_LUAU_PATH) -> dict[str, Any]:
    cfg = json.loads(CITIES_CFG_PATH.read_text(encoding="utf-8"))
    campus = json.loads(CAMPUS_JSON_PATH.read_text(encoding="utf-8"))
    origin_lat = float(cfg["origin"]["lat"])
    origin_lon = float(cfg["origin"]["lon"])
    tile_size_m = int(round(float(cfg["tile_size_m"])))
    proj = LocalProjection.from_origin(origin_lat, origin_lon)
    cal = cfg["calibrated_transform"]
    calib = CalibrationResult(
        dx_m=float(cal["dx_m"]),
        dz_m=float(cal["dz_m"]),
        dtheta_deg=float(cal["dtheta_deg"]),
        rms_residual_m=float(cal.get("rms_residual_m", 0.0)),
        matched_samples=0,
        matched_streets=[],
    )

    boundaries: dict[str, Any] = {}
    indexes: dict[str, dict[str, Any]] = {}
    for spec in CITY_SPECS:
        cid = spec["id"]
        boundaries[cid] = _load_boundary_geom(cid, proj)
        indexes[cid] = json.loads((REPO_ROOT / "data" / "city" / cid / "index.json").read_text(encoding="utf-8"))

    # Atribui cada tile (tx, tz) a uma unica cidade para o mapa (priorizando maior numero de parts)
    best_tile_owner: dict[tuple[int, int], tuple[int, str, int]] = {}
    for cid in [s["id"] for s in CITY_SPECS]:
        for t in indexes[cid]["tiles"]:
            key = (int(t["tx"]), int(t["tz"]))
            parts = int(t["parts"])
            tier = 1 if parts <= 15 else (2 if parts <= 400 else 3)
            prev = best_tile_owner.get(key)
            if prev is None or parts > prev[0]:
                best_tile_owner[key] = (parts, cid, tier)

    city_tile_runs: dict[str, list[int]] = {s["id"]: [] for s in CITY_SPECS}
    for cid in [s["id"] for s in CITY_SPECS]:
        by_tz: dict[int, list[tuple[int, int]]] = {}
        for (tx, tz), (_, owner, tier) in best_tile_owner.items():
            if owner == cid:
                by_tz.setdefault(tz, []).append((tx, tier))
        runs: list[int] = []
        for tz in sorted(by_tz.keys()):
            row = sorted(by_tz[tz], key=lambda item: item[0])
            run_start, run_tier = row[0]
            run_len = 1
            for tx, tier in row[1:]:
                if tx == run_start + run_len and tier == run_tier:
                    run_len += 1
                else:
                    runs.extend((run_start, tz, run_len, run_tier))
                    run_start, run_tier = tx, tier
                    run_len = 1
            runs.extend((run_start, tz, run_len, run_tier))
        city_tile_runs[cid] = runs

    # Coleta rodovias e ruas das 3 cidades (deduplicadas pela uniao de limites para o traçado vetorial)
    road_buckets: dict[str, list[Any]] = {
        "highways": [],
        "primary": [],
        "secondary": [],
        "tertiary": [],
        "residential": [],
    }
    named_by_city: dict[str, dict[str, dict[str, Any]]] = {s["id"]: {} for s in CITY_SPECS}

    for spec in CITY_SPECS:
        cid = spec["id"]
        bound = boundaries[cid]
        seg_table = pq.read_table(
            REPO_ROOT / "data" / "cache" / cid / "segments.parquet",
            columns=["subtype", "class", "names", "road_flags", "level_rules", "geometry"],
        ).to_pylist()

        for row in seg_table:
            if row.get("subtype") != "road":
                continue
            rclass = str(row.get("class") or "unclassified")
            if rclass not in ("motorway", "trunk", "primary", "secondary", "tertiary", "residential"):
                continue

            is_tunnel = False
            road_flags = row.get("road_flags")
            if isinstance(road_flags, list):
                for rf in road_flags:
                    vals = rf.get("values") if isinstance(rf, dict) else None
                    if vals and "is_tunnel" in vals:
                        is_tunnel = True
                        break
            level_rules = row.get("level_rules")
            if isinstance(level_rules, list):
                for lr in level_rules:
                    if isinstance(lr, dict) and isinstance(lr.get("value"), (int, float)) and lr["value"] < 0:
                        is_tunnel = True
                        break
            if is_tunnel:
                continue

            geom = calib.apply(proj.geom_to_xz(shapely_wkb.loads(row["geometry"])))
            clipped = geom.intersection(bound)
            if clipped.is_empty:
                continue

            if rclass in ("motorway", "trunk"):
                road_buckets["highways"].append(clipped)
            elif rclass == "primary":
                road_buckets["primary"].append(clipped)
            elif rclass == "secondary":
                road_buckets["secondary"].append(clipped)
            elif rclass == "tertiary":
                road_buckets["tertiary"].append(clipped)
            elif rclass == "residential":
                road_buckets["residential"].append(clipped)

            names_val = row.get("names")
            pname = names_val.get("primary") if isinstance(names_val, dict) else None
            if pname:
                pname_str = str(pname).strip()
                norm_key = normalize_street_name(pname_str) or ascii_search(pname_str)
                if norm_key:
                    entry = named_by_city[cid].get(norm_key)
                    if entry is None:
                        named_by_city[cid][norm_key] = {
                            "name": pname_str,
                            "class": rclass,
                            "length": float(clipped.length),
                            "geoms": [clipped],
                        }
                    else:
                        entry["length"] += float(clipped.length)
                        entry["geoms"].append(clipped)
                        if ROAD_CLASS_WEIGHT[rclass] > ROAD_CLASS_WEIGHT[entry["class"]]:
                            entry["class"] = rclass
                            entry["name"] = pname_str

    highways_segs = _lines_to_segs(road_buckets["highways"], tol_m=18.0, min_len_m=20.0)
    primary_segs = _lines_to_segs(road_buckets["primary"], tol_m=18.0, min_len_m=20.0)
    secondary_segs = _lines_to_segs(road_buckets["secondary"], tol_m=22.0, min_len_m=25.0)
    tertiary_segs = _lines_to_segs(road_buckets["tertiary"], tol_m=30.0, min_len_m=35.0)
    res_major_segs = _lines_to_segs(road_buckets["residential"], tol_m=28.0, min_len_m=280.0)
    tertiary_all_segs = tertiary_segs + res_major_segs

    # Marcos em destaque (Campus + Principais vias das 3 cidades)
    landmarks: list[dict[str, Any]] = [
        {
            "id": "campus_portaria",
            "city": "sapucaia",
            "title": "IFSul — Portaria Principal",
            "subtitle": "Câmpus Sapucaia do Sul (Spawn)",
            "x": -51,
            "z": 12,
            "featured": True,
            "search": ascii_search("ifsul portaria principal entrada spawn campus sapucaia"),
        },
        {
            "id": "campus_auditorio",
            "city": "sapucaia",
            "title": "IFSul — Setor 100 e Auditório",
            "subtitle": "Câmpus Sapucaia do Sul",
            "x": -33,
            "z": -5,
            "featured": True,
            "search": ascii_search("ifsul setor 100 auditorio administracao campus"),
        },
        {
            "id": "campus_biblioteca",
            "city": "sapucaia",
            "title": "IFSul — Biblioteca e Lago dos Patos",
            "subtitle": "Câmpus Sapucaia do Sul (Área Sul)",
            "x": -11,
            "z": 102,
            "featured": True,
            "search": ascii_search("ifsul biblioteca lago patos sul campus"),
        },
        {
            "id": "campus_esportes",
            "city": "sapucaia",
            "title": "IFSul — Complexo Esportivo",
            "subtitle": "Ginásio e Quadras (Área Norte)",
            "x": -41,
            "z": -88,
            "featured": True,
            "search": ascii_search("ifsul ginasio quadras esportes educacao fisica"),
        },
    ]

    city_centers: dict[str, tuple[int, int]] = {}
    for spec in CITY_SPECS:
        cid = spec["id"]
        city_name = spec["name"]
        by_norm = named_by_city[cid]
        for lm_id, target_name, subtitle in LANDMARK_RULES[cid]:
            nkey = normalize_street_name(target_name) or ascii_search(target_name)
            match = by_norm.get(nkey)
            if match is None:
                # Fallback por substring exata no nome normalizado
                for k, v in by_norm.items():
                    if nkey in k or ascii_search(target_name) in ascii_search(v["name"]):
                        match = v
                        break
            if match is None:
                continue
            pt = _midpoint_on_geom(unary_union(match["geoms"]))
            if pt is None:
                continue
            landmarks.append(
                {
                    "id": lm_id,
                    "city": cid,
                    "title": match["name"],
                    "subtitle": f"{city_name} • {subtitle}",
                    "x": pt[0],
                    "z": pt[1],
                    "featured": True,
                    "search": ascii_search(f"{match['name']} {subtitle} {city_name}"),
                }
            )
            if cid not in city_centers and ("av" in lm_id or "julio" in lm_id):
                city_centers[cid] = pt

        if cid not in city_centers:
            c_pt = boundaries[cid].centroid
            city_centers[cid] = (int(round(c_pt.x)), int(round(c_pt.y)))

    # Seleciona top 150 ruas nomeadas por cidade (total ~450 ruas pesquisaveis)
    streets: list[dict[str, Any]] = []
    kind_labels = {
        "motorway": "Rodovia",
        "trunk": "Rodovia",
        "primary": "Via Principal",
        "secondary": "Avenida",
        "tertiary": "Via Local",
        "residential": "Rua",
    }
    for spec in CITY_SPECS:
        cid = spec["id"]
        city_name = spec["name"]
        items = sorted(
            named_by_city[cid].values(),
            key=lambda item: (-ROAD_CLASS_WEIGHT[item["class"]], -item["length"]),
        )
        added = 0
        for item in items:
            if added >= 150:
                break
            pt = _midpoint_on_geom(unary_union(item["geoms"]))
            if pt is None:
                continue
            kind = kind_labels.get(item["class"], "Rua")
            streets.append(
                {
                    "city": cid,
                    "name": item["name"],
                    "kind": kind,
                    "x": pt[0],
                    "z": pt[1],
                    "search": ascii_search(f"{item['name']} {kind} {city_name}"),
                }
            )
            added += 1

    # Caixa quadrada global (Norte = -Z, Leste = +X)
    all_bounds = [boundaries[s["id"]].bounds for s in CITY_SPECS]
    min_xm = int(math.floor(min(b[0] for b in all_bounds))) - 100
    min_zm = int(math.floor(min(b[1] for b in all_bounds))) - 100
    max_xm = int(math.ceil(max(b[2] for b in all_bounds))) + 100
    max_zm = int(math.ceil(max(b[3] for b in all_bounds))) + 100
    span_x = max_xm - min_xm
    span_z = max_zm - min_zm
    span_m = int(math.ceil(max(span_x, span_z) * 1.04 / 100.0) * 100)
    mid_x = (min_xm + max_xm) * 0.5
    mid_z = (min_zm + max_zm) * 0.5
    origin_xm = int(round(mid_x - span_m * 0.5))
    origin_zm = int(round(mid_z - span_m * 0.5))

    campus_perim = [(float(p[0]), float(p[1])) for p in campus.get("perimeter", [])]
    if len(campus_perim) >= 3:
        campus_perim.append(campus_perim[0])
    campus_segs = _ring_to_segs(campus_perim)

    lines: list[str] = [
        "--!strict",
        "-- GERADO AUTOMATICAMENTE por tools/city/sync_city_map_data.py",
        "-- NÃO edite manualmente: execute `python -m tools.city.sync_city_map_data`.",
        "",
        "export type CityMapCityInfo = {",
        "\tid: string,",
        "\tname: string,",
        "\tshortName: string,",
        "\tcolor: Color3,",
        "\tborderColor: Color3,",
        "\tlandColor: Color3,",
        "\turbanColor: Color3,",
        "\tboundsM: { minX: number, minZ: number, maxX: number, maxZ: number },",
        "\tcenterM: { x: number, z: number },",
        "\tareaKm2: number,",
        "\ttilesCount: number,",
        "\ttileRuns: { number },",
        "\tboundarySegs: { number },",
        "}",
        "",
        "export type CityMapLandmark = {",
        "\tid: string,",
        "\tcity: string,",
        "\ttitle: string,",
        "\tsubtitle: string,",
        "\tx: number,",
        "\tz: number,",
        "\tfeatured: boolean,",
        "\tsearch: string,",
        "}",
        "",
        "export type CityMapStreet = {",
        "\tcity: string,",
        "\tname: string,",
        "\tkind: string,",
        "\tx: number,",
        "\tz: number,",
        "\tsearch: string,",
        "}",
        "",
        "local CityMapData = {}",
        "",
        "CityMapData.World = {",
        f"\toriginXM = {origin_xm},",
        f"\toriginZM = {origin_zm},",
        f"\tspanM = {span_m},",
        f"\tminXM = {min_xm},",
        f"\tmaxXM = {max_xm},",
        f"\tminZM = {min_zm},",
        f"\tmaxZM = {max_zm},",
        f"\ttileSizeM = {tile_size_m},",
        "}",
        "",
        "CityMapData.Campus = {",
        "\tcenterM = { x = -25, z = 8 },",
        "\tspawnM = { x = -51, z = 12 },",
        "\tperimeterSegs = {",
    ]
    lines.extend(_format_int_array(campus_segs, "\t\t", 16)[1:-1])
    lines.append("\t},")
    lines.append("}")
    lines.append("")

    lines.append("CityMapData.Cities = {")
    for spec in CITY_SPECS:
        cid = spec["id"]
        bgeom = boundaries[cid]
        bx0, bz0, bx1, bz1 = [int(round(v)) for v in bgeom.bounds]
        cx, cz = city_centers[cid]
        simp = bgeom.simplify(32.0, preserve_topology=True)
        bsegs: list[int] = []
        for poly in _extract_polygons(simp):
            bsegs.extend(_ring_to_segs(list(poly.exterior.coords)))
        idx_obj = indexes[cid]
        area_km2 = round(float(idx_obj["counts"]["area_km2"]), 1)
        tiles_count = int(idx_obj["total_tiles"])
        cr, cg, cb = spec["color"]
        br, bg, bb = spec["borderColor"]
        lr, lg, lb = spec["landColor"]
        ur, ug, ub = spec["urbanColor"]
        lines.extend([
            "\t{",
            f"\t\tid = {lua_str(cid)},",
            f"\t\tname = {lua_str(spec['name'])},",
            f"\t\tshortName = {lua_str(spec['shortName'])},",
            f"\t\tcolor = Color3.fromRGB({cr}, {cg}, {cb}),",
            f"\t\tborderColor = Color3.fromRGB({br}, {bg}, {bb}),",
            f"\t\tlandColor = Color3.fromRGB({lr}, {lg}, {lb}),",
            f"\t\turbanColor = Color3.fromRGB({ur}, {ug}, {ub}),",
            f"\t\tboundsM = {{ minX = {bx0}, minZ = {bz0}, maxX = {bx1}, maxZ = {bz1} }},",
            f"\t\tcenterM = {{ x = {cx}, z = {cz} }},",
            f"\t\tareaKm2 = {area_km2},",
            f"\t\ttilesCount = {tiles_count},",
            "\t\ttileRuns = {",
        ])
        if city_tile_runs[cid]:
            lines.extend(_format_int_array(city_tile_runs[cid], "\t\t", 20)[1:-1])
        lines.append("\t\t},")
        lines.append("\t\tboundarySegs = {")
        if bsegs:
            lines.extend(_format_int_array(bsegs, "\t\t", 20)[1:-1])
        lines.append("\t\t},")
        lines.append("\t},")
    lines.append("}")
    lines.append("")

    lines.append("CityMapData.Roads = {")
    for layer_name, segs in [
        ("highways", highways_segs),
        ("primary", primary_segs),
        ("secondary", secondary_segs),
        ("tertiary", tertiary_all_segs),
    ]:
        lines.append(f"\t{layer_name} = {{")
        if segs:
            lines.extend(_format_int_array(segs, "\t", 20)[1:-1])
        lines.append("\t},")
    lines.append("}")
    lines.append("")

    lines.append("CityMapData.Landmarks = {")
    for lm in landmarks:
        lines.append(
            f"\t{{ id = {lua_str(lm['id'])}, city = {lua_str(lm['city'])}, title = {lua_str(lm['title'])}, "
            f"subtitle = {lua_str(lm['subtitle'])}, x = {lm['x']}, z = {lm['z']}, featured = true, "
            f"search = {lua_str(lm['search'])} }},"
        )
    lines.append("}")
    lines.append("")

    lines.append("CityMapData.Streets = {")
    for st in streets:
        lines.append(
            f"\t{{ city = {lua_str(st['city'])}, name = {lua_str(st['name'])}, kind = {lua_str(st['kind'])}, "
            f"x = {st['x']}, z = {st['z']}, search = {lua_str(st['search'])} }},"
        )
    lines.append("}")
    lines.append("")
    lines.append("return CityMapData")
    lines.append("")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    text = "\n".join(lines)
    out_path.write_text(text, encoding="utf-8")

    return {
        "out_path": str(out_path),
        "bytes": len(text.encode("utf-8")),
        "highways_segs": len(highways_segs) // 4,
        "primary_segs": len(primary_segs) // 4,
        "secondary_segs": len(secondary_segs) // 4,
        "tertiary_segs": len(tertiary_all_segs) // 4,
        "landmarks": len(landmarks),
        "streets": len(streets),
    }


def main() -> None:
    stats = generate_city_map_data()
    print(
        f"CITY_MAP_SYNC_OK: {stats['out_path']} ({stats['bytes'] // 1024} KB) | "
        f"hw={stats['highways_segs']} pri={stats['primary_segs']} "
        f"sec={stats['secondary_segs']} ter={stats['tertiary_segs']} | "
        f"landmarks={stats['landmarks']} streets={stats['streets']}"
    )


if __name__ == "__main__":
    main()
