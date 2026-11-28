"""Gera src/shared/CityMapData.luau com basemap cartográfico 1024x1024 (IFM1+Zstd), vias vetoriais, limites IBGE e marcos das 3 cidades."""

from __future__ import annotations

import base64
from compression import zstd
import json
import math
from pathlib import Path
import struct
from typing import Any
import unicodedata

import numpy as np
from PIL import Image, ImageDraw, ImageFilter
import pyarrow.parquet as pq
from shapely import wkb as shapely_wkb
from shapely.geometry import LineString, Point, Polygon, shape
from shapely.ops import linemerge, polylabel, unary_union

from .project import CalibrationResult, LocalProjection, normalize_street_name

REPO_ROOT = Path(__file__).resolve().parents[2]
CITIES_CFG_PATH = Path(__file__).resolve().parent / "cities.json"
CAMPUS_JSON_PATH = REPO_ROOT / "data" / "campus.json"
OUT_LUAU_PATH = REPO_ROOT / "src" / "shared" / "CityMapData.luau"
BASEMAP_PNG_PATH = REPO_ROOT / "assets" / "ui" / "city_basemap.png"
BASEMAP_ROBLOX_ASSET_ID = "rbxassetid://101124588526000"

CITY_SPECS = [
    {
        "id": "sapucaia",
        "name": "Sapucaia do Sul",
        "shortName": "Sapucaia",
        "color": (46, 178, 78),
        "borderColor": (94, 234, 124),
        "landColor": (18, 36, 28),
        "urbanColor": (33, 68, 50),
        "rimColor": (44, 108, 70),
        "bldgTint": (62, 118, 86),
    },
    {
        "id": "sao_leopoldo",
        "name": "São Leopoldo",
        "shortName": "São Leopoldo",
        "color": (58, 158, 244),
        "borderColor": (106, 196, 255),
        "landColor": (17, 30, 46),
        "urbanColor": (31, 56, 86),
        "rimColor": (44, 88, 134),
        "bldgTint": (64, 104, 148),
    },
    {
        "id": "portao",
        "name": "Portão",
        "shortName": "Portão",
        "color": (238, 172, 52),
        "borderColor": (255, 206, 98),
        "landColor": (31, 26, 20),
        "urbanColor": (58, 47, 31),
        "rimColor": (92, 71, 38),
        "bldgTint": (112, 90, 56),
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
    "unclassified": 0,
    "living_street": 0,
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


def _compute_polygon_scanlines(geom: Any, step_m: int = 120) -> list[int]:
    """Exporta faixas horizontais suaves (zM, xStartM, xEndM) para fallback sem EditableImage."""
    if geom is None or geom.is_empty:
        return []
    min_x, min_z, max_x, max_z = geom.bounds
    z_start = int(math.ceil(min_z / step_m) * step_m)
    z_end = int(math.floor(max_z / step_m) * step_m)
    out: list[int] = []
    for z in range(z_start, z_end + 1, step_m):
        ray = LineString([(min_x - 50.0, float(z)), (max_x + 50.0, float(z))])
        inter = geom.intersection(ray)
        for seg in _extract_linestrings(inter):
            xs = [c[0] for c in seg.coords]
            x0, x1 = int(round(min(xs))), int(round(max(xs)))
            if x1 - x0 >= 25:
                out.extend((z, x0, x1))
    return out


def _choose_clean_label_pos(
    cid: str,
    bgeom: Any,
    avoid_pts: list[tuple[float, float]],
    highway_union: Any,
) -> tuple[int, int]:
    """Escolhe posição interna ampla longe de marcos, do câmpus e de rodovias."""
    polys = _extract_polygons(bgeom)
    largest = max(polys, key=lambda p: p.area)
    pole = polylabel(largest, tolerance=40.0)
    base_x, base_z = float(pole.x), float(pole.y)

    if cid == "sapucaia":
        # Posição ampla no centro-leste de Sapucaia, bem separada do Câmpus IFSul e da ERS-118
        return (4700, 2650)

    best_pt = (int(round(base_x)), int(round(base_z)))
    best_score = -1e9
    for dx in range(-1200, 1201, 200):
        for dz in range(-1200, 1201, 200):
            cand = Point(base_x + dx, base_z + dz)
            if not largest.contains(cand):
                continue
            border_clear = largest.exterior.distance(cand)
            if border_clear < 450.0:
                continue
            min_pin_d = min(
                (math.hypot(cand.x - ax, cand.y - az) for ax, az in avoid_pts),
                default=5000.0,
            )
            hw_d = highway_union.distance(cand) if not highway_union.is_empty else 2000.0
            drift = math.hypot(dx, dz) * 0.22
            score = min(border_clear, 1600.0) * 0.6 + min(min_pin_d, 1600.0) * 1.1 + min(hw_d, 900.0) * 0.7 - drift
            if score > best_score:
                best_score = score
                best_pt = (int(round(cand.x)), int(round(cand.y)))
    return best_pt


def _find_shield_anchors(
    named_by_city: dict[str, dict[str, dict[str, Any]]],
    avoid_pts: list[tuple[float, float]],
) -> list[dict[str, Any]]:
    candidates = [
        ("BR-116", "federal", "sao_leopoldo", "116", 0.32),
        ("BR-116", "federal", "sapucaia", "116", 0.72),
        ("RS-240", "state", "portao", "maria emilia", 0.48),
        ("ERS-118", "state", "sapucaia", "mario quintana", 0.55),
    ]
    shields: list[dict[str, Any]] = []
    used: list[tuple[float, float]] = list(avoid_pts)
    for code, kind, cid, substr, pref_frac in candidates:
        matched_geoms: list[Any] = []
        for k, entry in named_by_city[cid].items():
            if substr in k or substr in ascii_search(entry["name"]):
                matched_geoms.extend(entry["geoms"])
        if not matched_geoms:
            continue
        lines = _extract_linestrings(linemerge(unary_union(matched_geoms)))
        if not lines:
            continue
        longest = max(lines, key=lambda ln: ln.length)
        best_xy: tuple[int, int] | None = None
        best_d = -1.0
        for frac in (pref_frac, 0.25, 0.4, 0.6, 0.78):
            pt = longest.interpolate(frac, normalized=True)
            min_d = min((math.hypot(pt.x - ux, pt.y - uz) for ux, uz in used), default=9999.0)
            if min_d > best_d:
                best_d = min_d
                best_xy = (int(round(pt.x)), int(round(pt.y)))
        if best_xy is not None and best_d >= 450.0:
            shields.append({"code": code, "kind": kind, "x": best_xy[0], "z": best_xy[1]})
            used.append((float(best_xy[0]), float(best_xy[1])))
    return shields


def _render_basemap_ifm1_b64(
    origin_xm: int,
    origin_zm: int,
    span_m: int,
    boundaries: dict[str, Any],
    road_buckets: dict[str, list[Any]],
    water_geoms: list[Any],
    rail_geoms: list[Any],
    campus_data: dict[str, Any],
    proj: LocalProjection,
    calib: CalibrationResult,
    preview_png_path: Path | None = None,
) -> tuple[str, int]:
    """Renderiza basemap cartográfico 2048x2048 -> 1024x1024 supersampled e compacta em IFM1+Zstd+Base64."""
    hi = 2048
    lo = 1024
    scale = hi / float(span_m)

    def to_px(x_m: float, z_m: float) -> tuple[float, float]:
        return (x_m - origin_xm) * scale, (z_m - origin_zm) * scale

    # 1. Fundo oceânico / atlas escuro com vinheta suave e grade tática a cada 2 km / 10 km
    yy, xx = np.mgrid[0:hi, 0:hi].astype(np.float32)
    dist_norm = np.hypot((xx - hi * 0.5) / (hi * 0.65), (yy - hi * 0.5) / (hi * 0.65))
    vignette = np.clip(1.0 - 0.35 * (dist_norm ** 1.35), 0.58, 1.0)

    canvas_np = np.zeros((hi, hi, 3), dtype=np.uint8)
    canvas_np[:, :, 0] = np.clip(14.0 * vignette, 7, 22).astype(np.uint8)
    canvas_np[:, :, 1] = np.clip(22.0 * vignette, 11, 32).astype(np.uint8)
    canvas_np[:, :, 2] = np.clip(33.0 * vignette, 17, 46).astype(np.uint8)

    # Linhas de grade a cada 2 km (suaves) e 10 km (destacadas)
    min_grid_x = int(math.ceil(origin_xm / 2000.0) * 2000)
    for gx in range(min_grid_x, origin_xm + span_m + 1, 2000):
        px = int(round((gx - origin_xm) * scale))
        if 0 <= px < hi:
            major = (gx % 10000) == 0
            col = np.array([26, 39, 56] if major else [18, 28, 41], dtype=np.uint8)
            w = 2 if major else 1
            canvas_np[:, max(0, px - w) : min(hi, px + w)] = np.maximum(
                canvas_np[:, max(0, px - w) : min(hi, px + w)], col
            )

    min_grid_z = int(math.ceil(origin_zm / 2000.0) * 2000)
    for gz in range(min_grid_z, origin_zm + span_m + 1, 2000):
        py = int(round((gz - origin_zm) * scale))
        if 0 <= py < hi:
            major = (gz % 10000) == 0
            col = np.array([26, 39, 56] if major else [18, 28, 41], dtype=np.uint8)
            w = 2 if major else 1
            canvas_np[max(0, py - w) : min(hi, py + w), :] = np.maximum(
                canvas_np[max(0, py - w) : min(hi, py + w), :], col
            )

    # 2. Máscaras exatas dos 3 municípios (IBGE)
    city_masks: dict[str, Image.Image] = {}
    union_mask = Image.new("L", (hi, hi), 0)
    union_draw = ImageDraw.Draw(union_mask)

    for spec in CITY_SPECS:
        cid = spec["id"]
        m = Image.new("L", (hi, hi), 0)
        mdraw = ImageDraw.Draw(m)
        for poly in _extract_polygons(boundaries[cid]):
            ext_pts = [to_px(c[0], c[1]) for c in poly.exterior.coords]
            if len(ext_pts) >= 3:
                mdraw.polygon(ext_pts, fill=255)
                union_draw.polygon(ext_pts, fill=255)
            for hole in poly.interiors:
                h_pts = [to_px(c[0], c[1]) for c in hole.coords]
                if len(h_pts) >= 3:
                    mdraw.polygon(h_pts, fill=0)
                    union_draw.polygon(h_pts, fill=0)
        city_masks[cid] = m

    # Sombra externa / aura ao redor da região metropolitana
    outer_glow = union_mask.filter(ImageFilter.GaussianBlur(radius=34))
    glow_np = np.asarray(outer_glow, dtype=np.float32) / 255.0
    union_np = np.asarray(union_mask, dtype=np.uint8) > 0
    ext_factor = glow_np * (~union_np).astype(np.float32)
    for c_idx, target_val in enumerate((6.0, 10.0, 16.0)):
        ch = canvas_np[:, :, c_idx].astype(np.float32)
        canvas_np[:, :, c_idx] = np.clip(ch * (1.0 - 0.55 * ext_factor) + target_val * (0.55 * ext_factor), 0, 255).astype(np.uint8)

    # 3. Preenchimento territorial suave + brilho costeiro interno + densidade real de edificações
    rad = math.radians(calib.dtheta_deg)
    cos_t, sin_t = math.cos(rad), math.sin(rad)

    for spec in CITY_SPECS:
        cid = spec["id"]
        cmask = city_masks[cid]
        cmask_bool = np.asarray(cmask, dtype=np.uint8) > 127
        if not np.any(cmask_bool):
            continue

        # Brilho suave junto às divisas municipais (efeito atlas moderno)
        inv_mask = Image.fromarray((~cmask_bool).astype(np.uint8) * 255, mode="L")
        rim_blur = np.asarray(inv_mask.filter(ImageFilter.GaussianBlur(radius=28)), dtype=np.float32) / 255.0
        rim_weight = np.clip(rim_blur * 1.35, 0.0, 1.0)

        # Densidade real de edifícios via bbox vetorizado (Overture buildings.parquet)
        bldg_file = REPO_ROOT / "data" / "cache" / cid / "buildings.parquet"
        bldg_heat_blur = np.zeros((hi, hi), dtype=np.float32)
        bldg_stamp = np.zeros((hi, hi), dtype=np.float32)
        if bldg_file.exists():
            bt = pq.read_table(bldg_file, columns=["bbox"])
            bbox_col = bt["bbox"].combine_chunks()
            xmin = bbox_col.field("xmin").to_numpy(zero_copy_only=False)
            xmax = bbox_col.field("xmax").to_numpy(zero_copy_only=False)
            ymin = bbox_col.field("ymin").to_numpy(zero_copy_only=False)
            ymax = bbox_col.field("ymax").to_numpy(zero_copy_only=False)
            lon_c = (xmin + xmax) * 0.5
            lat_c = (ymin + ymax) * 0.5

            east, north = proj._transformer.transform(lon_c, lat_c)
            x0 = np.asarray(east, dtype=np.float32)
            z0 = -np.asarray(north, dtype=np.float32)
            xc = x0 * cos_t - z0 * sin_t + calib.dx_m
            zc = x0 * sin_t + z0 * cos_t + calib.dz_m

            px_arr = np.rint((xc - origin_xm) * scale).astype(np.int32)
            py_arr = np.rint((zc - origin_zm) * scale).astype(np.int32)
            valid = (px_arr >= 0) & (px_arr < hi) & (py_arr >= 0) & (py_arr < hi)
            px_v = px_arr[valid]
            py_v = py_arr[valid]

            raw_counts = np.zeros((hi, hi), dtype=np.float32)
            np.add.at(raw_counts, (py_v, px_v), 1.0)

            heat_u8 = np.clip(raw_counts * 26.0, 0.0, 255.0).astype(np.uint8)
            bldg_heat_blur = (
                np.asarray(Image.fromarray(heat_u8, mode="L").filter(ImageFilter.GaussianBlur(radius=16)), dtype=np.float32)
                / 255.0
            )
            bldg_stamp = np.clip(raw_counts * 0.42, 0.0, 1.0)

        land_rgb = np.array(spec["landColor"], dtype=np.float32)
        urban_rgb = np.array(spec["urbanColor"], dtype=np.float32)
        rim_rgb = np.array(spec["rimColor"], dtype=np.float32)
        bldg_rgb = np.array(spec["bldgTint"], dtype=np.float32)

        u_w = np.clip(bldg_heat_blur * 1.15, 0.0, 0.92)[:, :, None]
        r_w = (rim_weight * 0.52)[:, :, None]
        s_w = (bldg_stamp * 0.34)[:, :, None]

        city_rgb = land_rgb * (1.0 - u_w) + urban_rgb * u_w
        city_rgb = city_rgb * (1.0 - r_w) + rim_rgb * r_w
        city_rgb = city_rgb * (1.0 - s_w) + bldg_rgb * s_w
        city_u8 = np.clip(city_rgb, 0.0, 255.0).astype(np.uint8)

        canvas_np[cmask_bool] = city_u8[cmask_bool]

    # 4. Camadas vetoriais rasterizadas em alta resolução (hidrografia, ferrovia, ruas com casing)
    land_img = Image.fromarray(canvas_np, mode="RGB")
    overlay_img = land_img.copy()
    draw = ImageDraw.Draw(overlay_img)

    def draw_geoms(geoms: list[Any], color: tuple[int, int, int], width_px: int, tol_m: float = 8.0) -> None:
        if not geoms:
            return
        merged = linemerge(unary_union(geoms))
        for ln in _extract_linestrings(merged):
            simp = ln.simplify(tol_m, preserve_topology=False) if tol_m > 0 else ln
            pts = [to_px(c[0], c[1]) for c in simp.coords]
            if len(pts) >= 2:
                draw.line(pts, fill=color, width=width_px, joint="curve")

    # Hidrografia (Rio dos Sinos e arroios)
    if water_geoms:
        draw_geoms(water_geoms, (18, 66, 108), width_px=10, tol_m=10.0)
        draw_geoms(water_geoms, (42, 128, 192), width_px=6, tol_m=10.0)

    # Malha residencial e local completa (dá textura urbana autêntica às 3 cidades)
    draw_geoms(road_buckets["local_all"], (56, 75, 96), width_px=2, tol_m=12.0)

    # Vias terciárias (casing escuro + miolo claro)
    draw_geoms(road_buckets["tertiary"], (14, 21, 31), width_px=5, tol_m=10.0)
    draw_geoms(road_buckets["tertiary"], (88, 112, 138), width_px=2, tol_m=10.0)

    # Avenidas secundárias
    draw_geoms(road_buckets["secondary"], (13, 19, 28), width_px=7, tol_m=8.0)
    draw_geoms(road_buckets["secondary"], (148, 178, 210), width_px=3, tol_m=8.0)

    # Linha do Trensurb (ferrovia/metrô)
    if rail_geoms:
        draw_geoms(rail_geoms, (16, 28, 38), width_px=6, tol_m=10.0)
        merged_rail = linemerge(unary_union(rail_geoms))
        for ln in _extract_linestrings(merged_rail):
            total_l = ln.length
            step = 180.0
            d = 0.0
            while d + 85.0 <= total_l:
                p0 = ln.interpolate(d)
                p1 = ln.interpolate(d + 85.0)
                draw.line([to_px(p0.x, p0.y), to_px(p1.x, p1.y)], fill=(78, 210, 218), width=3)
                d += step

    # Vias primárias
    draw_geoms(road_buckets["primary"], (12, 17, 25), width_px=9, tol_m=7.0)
    draw_geoms(road_buckets["primary"], (242, 214, 126), width_px=4, tol_m=7.0)

    # Rodovias estaduais e federais (BR-116, RS-240, ERS-118) com tripla camada cartográfica
    draw_geoms(road_buckets["highways"], (11, 15, 22), width_px=13, tol_m=6.0)
    draw_geoms(road_buckets["highways"], (244, 146, 36), width_px=7, tol_m=6.0)
    draw_geoms(road_buckets["highways"], (255, 218, 134), width_px=2, tol_m=6.0)

    # Câmpus IFSul (terreno verde-institucional + edificações reais)
    campus_perim = [to_px(float(p[0]), float(p[1])) for p in campus_data.get("perimeter", [])]
    if len(campus_perim) >= 3:
        draw.polygon(campus_perim, fill=(32, 118, 54))
        for bld in campus_data.get("buildings", []):
            bpts = [to_px(float(p[0]), float(p[1])) for p in bld.get("polygon", [])]
            if len(bpts) >= 3:
                draw.polygon(bpts, fill=(232, 236, 228))
        draw.line(campus_perim + [campus_perim[0]], fill=(112, 250, 144), width=4, joint="curve")

    # Mascarar ruas/rios estritamente para dentro da união dos 3 municípios
    composed = Image.composite(overlay_img, land_img, union_mask)
    bdraw = ImageDraw.Draw(composed)

    # 5. Divisas municipais IBGE nítidas sobrepostas
    for spec in CITY_SPECS:
        cid = spec["id"]
        for poly in _extract_polygons(boundaries[cid]):
            pts = [to_px(c[0], c[1]) for c in poly.exterior.coords]
            if len(pts) >= 2:
                bdraw.line(pts, fill=(10, 15, 23), width=6, joint="curve")
    for spec in CITY_SPECS:
        cid = spec["id"]
        bcol = spec["borderColor"]
        for poly in _extract_polygons(boundaries[cid]):
            pts = [to_px(c[0], c[1]) for c in poly.exterior.coords]
            if len(pts) >= 2:
                bdraw.line(pts, fill=bcol, width=3, joint="curve")

    # 6. Supersampling 2048 -> 1024 (Lanczos) + quantização em paleta de 256 cores sem pontilhado ruidoso
    final_lo = composed.resize((lo, lo), resample=Image.Resampling.LANCZOS)
    if preview_png_path is not None:
        preview_png_path.parent.mkdir(parents=True, exist_ok=True)
        final_lo.save(preview_png_path, format="PNG")

    quant = final_lo.quantize(colors=256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)
    raw_pal = quant.getpalette() or []
    pal_bytes = bytearray(1024)
    for i in range(256):
        base = i * 3
        r = raw_pal[base] if base + 2 < len(raw_pal) else 0
        g = raw_pal[base + 1] if base + 2 < len(raw_pal) else 0
        b = raw_pal[base + 2] if base + 2 < len(raw_pal) else 0
        pal_bytes[i * 4 : i * 4 + 4] = bytes((r, g, b, 255))

    idx_bytes = quant.tobytes()
    assert len(idx_bytes) == lo * lo
    header = struct.pack("<4sHH", b"IFM1", lo, lo)
    raw_payload = header + bytes(pal_bytes) + idx_bytes
    comp = zstd.compress(raw_payload, level=19)
    b64 = base64.b64encode(comp).decode("ascii")
    return b64, len(comp)


def generate_city_map_data(
    out_path: Path = OUT_LUAU_PATH,
    preview_png_path: Path | None = None,
) -> dict[str, Any]:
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

    # Mantém tileRuns compacto para compatibilidade de schema + gera scanlines suaves de polígonos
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

    road_buckets: dict[str, list[Any]] = {
        "highways": [],
        "primary": [],
        "secondary": [],
        "tertiary": [],
        "residential": [],
        "local_all": [],
    }
    water_geoms: list[Any] = []
    rail_geoms: list[Any] = []
    named_by_city: dict[str, dict[str, dict[str, Any]]] = {s["id"]: {} for s in CITY_SPECS}

    for spec in CITY_SPECS:
        cid = spec["id"]
        bound = boundaries[cid]
        seg_table = pq.read_table(
            REPO_ROOT / "data" / "cache" / cid / "segments.parquet",
            columns=["subtype", "class", "names", "road_flags", "level_rules", "geometry"],
        ).to_pylist()

        for row in seg_table:
            subtype = row.get("subtype")
            if subtype == "water":
                wgeom = calib.apply(proj.geom_to_xz(shapely_wkb.loads(row["geometry"]))).intersection(bound)
                if not wgeom.is_empty:
                    water_geoms.append(wgeom)
                continue
            if subtype == "rail":
                rgeom = calib.apply(proj.geom_to_xz(shapely_wkb.loads(row["geometry"]))).intersection(bound)
                if not rgeom.is_empty:
                    rail_geoms.append(rgeom)
                continue
            if subtype != "road":
                continue

            rclass = str(row.get("class") or "unclassified")
            if rclass not in ("motorway", "trunk", "primary", "secondary", "tertiary", "residential", "unclassified", "living_street"):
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
            else:
                road_buckets["local_all"].append(clipped)
                if rclass == "residential":
                    road_buckets["residential"].append(clipped)

            if rclass in ("motorway", "trunk", "primary", "secondary", "tertiary", "residential"):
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
    secondary_segs = _lines_to_segs(road_buckets["secondary"], tol_m=24.0, min_len_m=30.0)
    tertiary_segs = _lines_to_segs(road_buckets["tertiary"], tol_m=34.0, min_len_m=55.0)
    res_major_segs = _lines_to_segs(road_buckets["residential"], tol_m=34.0, min_len_m=420.0)
    tertiary_all_segs = tertiary_segs + res_major_segs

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

    # Posições de rótulo limpas (sem colidir com marcos, câmpus ou rodovias)
    highway_union = unary_union(road_buckets["highways"]) if road_buckets["highways"] else LineString()
    avoid_pts: list[tuple[float, float]] = [(float(lm["x"]), float(lm["z"])) for lm in landmarks]
    avoid_pts.append((-25.0, 8.0))
    city_labels: dict[str, tuple[int, int]] = {}
    for spec in CITY_SPECS:
        cid = spec["id"]
        lbl_xy = _choose_clean_label_pos(cid, boundaries[cid], avoid_pts, highway_union)
        city_labels[cid] = lbl_xy
        avoid_pts.append((float(lbl_xy[0]), float(lbl_xy[1])))

    shields = _find_shield_anchors(named_by_city, avoid_pts)

    # Top 150 ruas nomeadas por cidade (~450 ruas pesquisáveis)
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

    # Caixa quadrada global (Norte = -Z, Leste = +X) com margem confortável
    all_bounds = [boundaries[s["id"]].bounds for s in CITY_SPECS]
    min_xm = int(math.floor(min(b[0] for b in all_bounds))) - 150
    min_zm = int(math.floor(min(b[1] for b in all_bounds))) - 150
    max_xm = int(math.ceil(max(b[2] for b in all_bounds))) + 150
    max_zm = int(math.ceil(max(b[3] for b in all_bounds))) + 150
    span_x = max_xm - min_xm
    span_z = max_zm - min_zm
    span_m = int(math.ceil(max(span_x, span_z) * 1.08 / 100.0) * 100)
    mid_x = (min_xm + max_xm) * 0.5
    mid_z = (min_zm + max_zm) * 0.5
    origin_xm = int(round(mid_x - span_m * 0.5))
    origin_zm = int(round(mid_z - span_m * 0.5))

    if preview_png_path is not None or not BASEMAP_PNG_PATH.exists():
        _render_basemap_ifm1_b64(
            origin_xm=origin_xm,
            origin_zm=origin_zm,
            span_m=span_m,
            boundaries=boundaries,
            road_buckets=road_buckets,
            water_geoms=water_geoms,
            rail_geoms=rail_geoms,
            campus_data=campus,
            proj=proj,
            calib=calib,
            preview_png_path=preview_png_path or BASEMAP_PNG_PATH,
        )

    campus_perim = [(float(p[0]), float(p[1])) for p in campus.get("perimeter", [])]
    if len(campus_perim) >= 3:
        campus_perim.append(campus_perim[0])
    campus_segs = _ring_to_segs(campus_perim)

    campus_bldg_segs: list[int] = []
    for bld in campus.get("buildings", []):
        ring = [(float(p[0]), float(p[1])) for p in bld.get("polygon", [])]
        if len(ring) >= 3:
            ring.append(ring[0])
            campus_bldg_segs.extend(_ring_to_segs(ring))
    for crt in campus.get("courts", []):
        ring = [(float(p[0]), float(p[1])) for p in crt.get("polygon", [])]
        if len(ring) >= 3:
            ring.append(ring[0])
            campus_bldg_segs.extend(_ring_to_segs(ring))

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
        "\tlabelM: { x: number, z: number },",
        "\tareaKm2: number,",
        "\ttilesCount: number,",
        "\ttileRuns: { number },",
        "\tscanlines: { number },",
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
        "export type CityMapShield = {",
        "\tcode: string,",
        "\tkind: string,",
        "\tx: number,",
        "\tz: number,",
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
        "CityMapData.Basemap = {",
        "\twidth = 1024,",
        "\theight = 1024,",
        f"\tassetId = {lua_str(BASEMAP_ROBLOX_ASSET_ID)},",
        "}",
        "",
        "CityMapData.Campus = {",
        "\tcenterM = { x = -25, z = 8 },",
        "\tspawnM = { x = -51, z = 12 },",
        "\tperimeterSegs = {",
    ]
    lines.extend(_format_int_array(campus_segs, "\t\t", 16)[1:-1])
    lines.append("\t},")
    lines.append("\tbuildingSegs = {")
    if campus_bldg_segs:
        lines.extend(_format_int_array(campus_bldg_segs, "\t\t", 20)[1:-1])
    lines.append("\t},")
    lines.append("}")
    lines.append("")

    lines.append("CityMapData.Cities = {")
    for spec in CITY_SPECS:
        cid = spec["id"]
        bgeom = boundaries[cid]
        bx0, bz0, bx1, bz1 = [int(round(v)) for v in bgeom.bounds]
        cx, cz = city_centers[cid]
        lx, lz = city_labels[cid]
        simp = bgeom.simplify(28.0, preserve_topology=True)
        bsegs: list[int] = []
        for poly in _extract_polygons(simp):
            bsegs.extend(_ring_to_segs(list(poly.exterior.coords)))
        scanlines = _compute_polygon_scanlines(simp, step_m=130)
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
            f"\t\tlabelM = {{ x = {lx}, z = {lz} }},",
            f"\t\tareaKm2 = {area_km2},",
            f"\t\ttilesCount = {tiles_count},",
            "\t\ttileRuns = {",
        ])
        if city_tile_runs[cid]:
            lines.extend(_format_int_array(city_tile_runs[cid], "\t\t", 20)[1:-1])
        lines.append("\t\t},")
        lines.append("\t\tscanlines = {")
        if scanlines:
            lines.extend(_format_int_array(scanlines, "\t\t", 21)[1:-1])
        lines.append("\t\t},")
        lines.append("\t\tboundarySegs = {")
        if bsegs:
            lines.extend(_format_int_array(bsegs, "\t\t", 20)[1:-1])
        lines.append("\t\t},")
        lines.append("\t},")
    lines.append("}")
    lines.append("")

    lines.append("CityMapData.Shields = {")
    for sh in shields:
        lines.append(
            f"\t{{ code = {lua_str(sh['code'])}, kind = {lua_str(sh['kind'])}, x = {sh['x']}, z = {sh['z']} }},"
        )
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
        "shields": len(shields),
    }


def main() -> None:
    import sys

    render_png = BASEMAP_PNG_PATH if ("--render-basemap" in sys.argv) else None
    stats = generate_city_map_data(preview_png_path=render_png)
    print(
        f"CITY_MAP_SYNC_OK: {stats['out_path']} ({stats['bytes'] // 1024} KB) | "
        f"hw={stats['highways_segs']} pri={stats['primary_segs']} "
        f"sec={stats['secondary_segs']} ter={stats['tertiary_segs']} | "
        f"landmarks={stats['landmarks']} streets={stats['streets']} shields={stats['shields']}"
    )


if __name__ == "__main__":
    main()
