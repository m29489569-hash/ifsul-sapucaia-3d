"""Geracao simplificada de fachadas de edificios a partir dos footprints do Overture Maps."""

from __future__ import annotations

from dataclasses import dataclass
import hashlib
import math
from typing import Any

import shapely
from shapely import affinity
from shapely.geometry import LineString, Point, Polygon, box as shp_box
from shapely.geometry.base import BaseGeometry
from shapely.ops import unary_union
from shapely.strtree import STRtree

from .codec import (
    CAT_BUILDINGS,
    CAT_GROUND,
    CAT_ROADS,
    CAT_SIDEWALKS,
    FLAG_CAN_QUERY,
    FLAG_COLLIDE,
    FLAG_DETAIL,
    FLAG_SHADOW,
    MAT_BRICK,
    MAT_CONCRETE,
    MAT_GLASS,
    MAT_GRASS,
    MAT_METAL,
    MAT_SLATE,
    MAT_SMOOTH_PLASTIC,
    MAT_WOOD,
    PART_BLOCK,
    PART_CYLINDER,
    PART_WEDGE,
    STUDS_PER_METER,
    TilePart,
)

# Paleta sobria realista do Rio Grande do Sul (fachadas)
WALL_PALETTE_RESIDENTIAL = [
    (234, 228, 216),  # creme claro
    (242, 240, 234),  # branco sujo
    (220, 206, 186),  # areia
    (214, 186, 162),  # pessego/terracota suave
    (208, 214, 218),  # cinza azulado claro
    (226, 214, 180),  # ocre claro
    (198, 174, 154),  # reboco terroso
    (240, 222, 150),  # amarelo suave
    (196, 218, 190),  # verde menta
    (232, 196, 180),  # salmao
    (176, 200, 222),  # azul claro
    (222, 170, 150),  # tijolo claro
]

WALL_PALETTE_COMMERCIAL = [
    (228, 230, 232),
    (205, 210, 215),
    (222, 216, 204),
    (184, 192, 200),
]

WALL_PALETTE_INDUSTRIAL = [
    (195, 198, 202),
    (176, 182, 188),
    (212, 208, 200),
]

ROOF_PALETTE_TILE = [
    (168, 88, 62),   # telha barro
    (144, 76, 56),   # telha escura
    (118, 120, 122), # fibrocimento
]

WALL_PALETTE_BRICK = [
    (172, 98, 74),   # tijolo ceramico classico
    (154, 86, 66),   # tijolo queimado
    (188, 118, 88),  # tijolo macico claro
    (164, 108, 86),  # tijolo envelhecido
]

DOOR_PALETTE_WOOD = [
    (112, 72, 44),   # imbuia / mogno
    (138, 92, 56),   # cedro
    (88, 56, 36),    # ipe tabaco
]

GLASS_PALETTE_COMMERCIAL = [
    (46, 68, 88),    # vidro temperado azul-ardosia
    (54, 74, 82),    # vidro esverdeado comercial
    (48, 58, 72),    # vidro cinza-azulado
    (62, 68, 76),    # vidro fume neutro
]

TREE_CANOPY_PALETTE = [
    (46, 104, 42),   # verde mata escuro
    (62, 122, 48),   # verde copa medio
    (78, 132, 54),   # verde folha oliva
]

HOUSE_WINDOW_RGB = (42, 62, 82)


@dataclass(slots=True)
class OrientedBox:
    cx: float
    cz: float
    width_u: float   # dimensao ao longo de u (eixo maior)
    depth_v: float   # dimensao ao longo de v (eixo menor)
    yaw_u: float     # angulo de u para colocar +X ao longo de u e +Z ao longo de v


def _stable_hash(bid: str) -> int:
    return int.from_bytes(hashlib.blake2b(bid.encode("utf-8"), digest_size=8).digest(), "little")


def _obb_params(poly: Polygon) -> OrientedBox:
    rect = poly.minimum_rotated_rectangle
    coords = list(rect.exterior.coords)[:4]
    edges = []
    for i in range(4):
        p0, p1 = coords[i], coords[(i + 1) % 4]
        dx = p1[0] - p0[0]
        dz = p1[1] - p0[1]
        edges.append((math.hypot(dx, dz), dx, dz))
    # Pega duas arestas adjacentes (0 e 1)
    l0, dx0, dz0 = edges[0]
    l1, dx1, dz1 = edges[1]
    if l0 >= l1:
        u_len, ux, uz = l0, dx0, dz0
        v_len = l1
    else:
        u_len, ux, uz = l1, dx1, dz1
        v_len = l0

    cx = float(rect.centroid.x)
    cz = float(rect.centroid.y)
    # Em Roblox, CFrame.Angles(0, yaw, 0) leva +X=(1,0,0) para (cos(yaw), 0, -sin(yaw))
    # Logo cos(yaw) = ux/u_len, -sin(yaw) = uz/u_len -> yaw = atan2(-uz, ux)
    yaw = math.atan2(-uz, ux) if u_len > 1e-6 else 0.0
    return OrientedBox(cx=cx, cz=cz, width_u=u_len, depth_v=v_len, yaw_u=yaw)


def obb_world_polygon(box: OrientedBox, margin_m: float = 0.0) -> Polygon:
    """Retorna o poligono 2D exato (em metros) da OBB no sistema do Roblox (+Z=Sul)."""
    hx = max(0.5, box.width_u * 0.5 + margin_m)
    hz = max(0.5, box.depth_v * 0.5 + margin_m)
    p = shp_box(-hx, -hz, hx, hz)
    p = affinity.rotate(p, -math.degrees(box.yaw_u), origin=(0.0, 0.0))
    return affinity.translate(p, xoff=box.cx, yoff=box.cz)


def _tile_part_footprint_m(part: TilePart, extra_margin_m: float = 0.0) -> Polygon:
    px = part.px_studs / STUDS_PER_METER
    pz = part.pz_studs / STUDS_PER_METER
    if part.part_type == PART_CYLINDER:
        r = max(part.sx_studs, part.sz_studs) * 0.5 / STUDS_PER_METER + extra_margin_m
        return Point(px, pz).buffer(max(0.2, r), resolution=8)
    hx = max(0.2, part.sx_studs * 0.5 / STUDS_PER_METER + extra_margin_m)
    hz = max(0.2, part.sz_studs * 0.5 / STUDS_PER_METER + extra_margin_m)
    p = shp_box(-hx, -hz, hx, hz)
    p = affinity.rotate(p, -math.degrees(part.yaw_rad), origin=(0.0, 0.0))
    return affinity.translate(p, xoff=px, yoff=pz)


def _decompose_footprint(poly: Polygon, min_area_m2: float = 14.0, depth: int = 0) -> list[OrientedBox]:
    obb_geom = poly.minimum_rotated_rectangle
    if obb_geom.area <= 0.1:
        return []
    fill_ratio = poly.area / obb_geom.area
    if fill_ratio >= 0.84 or depth >= 3:
        box = _obb_params(poly)
        if box.width_u >= 2.2 and box.depth_v >= 2.2:
            return [box]
        return []

    # Divide pelo centro ao longo do eixo menor (cortando o eixo maior ao meio); se nao dividir, tenta o outro eixo
    box = _obb_params(poly)
    ux = math.cos(box.yaw_u)
    uz = -math.sin(box.yaw_u)
    vx = -uz
    vz = ux
    span = max(box.width_u, box.depth_v) + 2.0

    pieces: list[Polygon] = []
    for axis_x, axis_z in ((vx, vz), (ux, uz)):
        cut_line = LineString([
            (box.cx - axis_x * span, box.cz - axis_z * span),
            (box.cx + axis_x * span, box.cz + axis_z * span),
        ])
        rem = poly.difference(cut_line.buffer(0.05))
        cand = [rem] if rem.geom_type == "Polygon" else [g for g in getattr(rem, "geoms", []) if g.geom_type == "Polygon"]
        cand = [g for g in cand if g.area >= min_area_m2]
        if len(cand) >= 2:
            pieces = cand
            break

    if not pieces:
        if fill_ratio >= 0.65 and box.width_u >= 2.2 and box.depth_v >= 2.2:
            return [box]
        return []

    out: list[OrientedBox] = []
    for p in pieces:
        out.extend(_decompose_footprint(p, min_area_m2=min_area_m2, depth=depth + 1))
    return out[:4]


# Folga entre predios vizinhos: cabe o beiral, a platibanda e o rodape dos dois lados
NEIGHBOR_GAP_M = 0.26
SAME_BUILDING_GAP_M = 0.02


def _separate_boxes(pending: list[tuple[dict[str, Any], float, list[OrientedBox]]], stats: dict[str, int]) -> None:
    """Recorta (ou descarta) caixas que atravessam outra maior. Altera as listas de `pending` no lugar."""
    owners: list[int] = []
    boxes: list[OrientedBox] = []
    for owner, (_, _, group) in enumerate(pending):
        for b in group:
            owners.append(owner)
            boxes.append(b)
    if not boxes:
        return

    polys = [obb_world_polygon(b) for b in boxes]
    grown = [obb_world_polygon(b, margin_m=NEIGHBOR_GAP_M) for b in boxes]
    left, right = STRtree(polys).query(grown, predicate="intersects")
    neighbors: dict[int, set[int]] = {}
    for i, j in zip(left.tolist(), right.tolist()):
        if i != j:
            neighbors.setdefault(i, set()).add(j)
            neighbors.setdefault(j, set()).add(i)

    placed: set[int] = set()
    dropped: set[int] = set()
    order = sorted(neighbors, key=lambda i: (-boxes[i].width_u * boxes[i].depth_v, i))
    for i in order:
        original_area = boxes[i].width_u * boxes[i].depth_v
        for j in sorted(neighbors[i] & placed):
            b = boxes[i]
            gap = SAME_BUILDING_GAP_M if owners[i] == owners[j] else NEIGHBOR_GAP_M
            hit = obb_world_polygon(boxes[j], margin_m=gap).intersection(obb_world_polygon(b))
            if hit.is_empty or hit.area < 1e-3:
                continue
            ux, uz = math.cos(b.yaw_u), -math.sin(b.yaw_u)
            vx, vz = math.sin(b.yaw_u), math.cos(b.yaw_u)
            pts = shapely.get_coordinates(hit)
            us = [(x - b.cx) * ux + (z - b.cz) * uz for x, z in pts]
            vs = [(x - b.cx) * vx + (z - b.cz) * vz for x, z in pts]
            hu, hv = b.width_u * 0.5, b.depth_v * 0.5
            # As quatro formas de recuar uma face ate sair do vizinho; fica a que preserva mais area
            options = [
                (-hu, min(us), -hv, hv),
                (max(us), hu, -hv, hv),
                (-hu, hu, -hv, min(vs)),
                (-hu, hu, max(vs), hv),
            ]
            u0, u1, v0, v1 = max(options, key=lambda o: max(0.0, o[1] - o[0]) * max(0.0, o[3] - o[2]))
            width, depth = u1 - u0, v1 - v0
            if width < 2.2 or depth < 2.2 or width * depth < original_area * 0.35:
                dropped.add(i)
                break
            cu, cv = (u0 + u1) * 0.5, (v0 + v1) * 0.5
            boxes[i] = OrientedBox(
                cx=b.cx + ux * cu + vx * cv,
                cz=b.cz + uz * cu + vz * cv,
                width_u=width,
                depth_v=depth,
                yaw_u=b.yaw_u,
            )
            stats["trimmed_overlaps"] += 1
        if i not in dropped:
            placed.add(i)
    stats["dropped_overlaps"] += len(dropped)

    cursor = 0
    for _, _, group in pending:
        count = len(group)
        group[:] = [boxes[i] for i in range(cursor, cursor + count) if i not in dropped]
        cursor += count


def _estimate_height_and_kind(
    rec: dict[str, Any],
    area_m2: float,
    h_seed: int,
    height_override: float | None,
) -> tuple[float, str]:
    bclass = (rec.get("class") or "").lower()
    if height_override is not None:
        h = max(2.8, min(60.0, float(height_override)))
    elif rec.get("height") is not None and 2.5 <= rec["height"] <= 65.0:
        h = float(rec["height"])
    elif rec.get("num_floors") is not None and 1 <= rec["num_floors"] <= 20:
        h = float(rec["num_floors"]) * 3.05
    else:
        r = (h_seed % 1000) / 1000.0
        if bclass in {"industrial", "warehouse", "manufacture"} or area_m2 >= 500.0:
            h = 6.5 + r * 2.5
        elif area_m2 < 130.0:
            h = 6.0 if r > 0.80 else (3.1 + r * 0.7)
        elif area_m2 < 320.0:
            if r < 0.45:
                h = 3.4 + (r * 0.6)
            elif r < 0.85:
                h = 6.2 + (r * 0.8)
            else:
                h = 9.0 + r * 1.2
        else:
            h = 6.8 + r * 6.0

    if bclass in {"industrial", "warehouse", "manufacture"}:
        kind = "warehouse"
    elif bclass in {"commercial", "retail", "supermarket", "office", "apartments", "civic", "public", "school", "hospital"}:
        kind = "commercial_or_midrise"
    elif area_m2 >= 450.0 and h <= 10.5:
        kind = "warehouse"
    elif h > 7.8 or area_m2 >= 280.0:
        kind = "commercial_or_midrise"
    else:
        kind = "house"
    return h, kind


def build_buildings(
    building_records: list[dict[str, Any]],
    boundary_xz: BaseGeometry,
    campus_poly: BaseGeometry,
    road_clearance_poly: BaseGeometry | list[BaseGeometry],
    overrides: dict[str, Any],
    extra_road_parts: list[TilePart] | None = None,
    anchor_streets: list[dict[str, Any]] | None = None,
) -> tuple[list[TilePart], list[Polygon], dict[str, int]]:
    """Converte footprints em fachadas simplificadas garantindo zero sobreposicao com ruas/calcadas."""
    exclude_ids = set(overrides.get("exclude_ids") or [])
    height_overrides = overrides.get("heights_m") or {}

    parts: list[TilePart] = []
    preview_polys: list[Polygon] = []
    stats = {
        "raw_buildings": len(building_records),
        "dropped_small": 0,
        "dropped_campus_or_road": 0,
        "post_filter_dropped": 0,
        "kept_buildings": 0,
        "building_parts": 0,
        "trimmed_overlaps": 0,
        "dropped_overlaps": 0,
    }
    # (registro, area do footprint, caixas) de cada predio aprovado, antes de separar os vizinhos
    pending: list[tuple[dict[str, Any], float, list[OrientedBox]]] = []

    campus_guard = campus_poly.buffer(2.5)
    shapely.prepare(boundary_xz)
    shapely.prepare(campus_guard)

    if isinstance(road_clearance_poly, list):
        clearance_list = [g for g in road_clearance_poly if not g.is_empty]
    elif road_clearance_poly is not None and not road_clearance_poly.is_empty:
        clearance_list = [road_clearance_poly.buffer(0.25)]
    else:
        clearance_list = []
    road_tree = STRtree(clearance_list) if clearance_list else None

    exact_road_polys: list[BaseGeometry] = []
    if extra_road_parts:
        for rp in extra_road_parts:
            if rp.category in (CAT_ROADS, CAT_SIDEWALKS) and rp.flags != 0:
                exact_road_polys.append(_tile_part_footprint_m(rp, extra_margin_m=0.08))
    if anchor_streets:
        for st in anchor_streets:
            pts = st.get("points") or []
            if len(pts) >= 2:
                exact_road_polys.append(
                    LineString(pts).buffer(float(st.get("width", 7.5)) * 0.5 + 2.2, cap_style="flat")
                )
    exact_road_tree = STRtree(exact_road_polys) if exact_road_polys else None

    def _box_conflicts(b: OrientedBox) -> bool:
        b_poly = obb_world_polygon(b, margin_m=0.35)
        if campus_guard.intersects(b_poly):
            return True
        if road_tree is not None and any(clearance_list[idx].intersects(b_poly) for idx in road_tree.query(b_poly)):
            return True
        if exact_road_tree is not None and any(exact_road_polys[idx].intersects(b_poly) for idx in exact_road_tree.query(b_poly)):
            return True
        return False

    for rec in building_records:
        bid = rec["id"]
        if bid in exclude_ids:
            continue
        geom = rec["geom"]
        if geom.geom_type == "MultiPolygon":
            geom = max(geom.geoms, key=lambda g: g.area, default=Polygon())
        if geom.geom_type != "Polygon" or not geom.is_valid:
            geom = geom.buffer(0)
            if geom.geom_type != "Polygon":
                continue

        if geom.area < 15.0:
            stats["dropped_small"] += 1
            continue
        if not boundary_xz.intersects(geom.centroid):
            continue
        if campus_guard.intersects(geom):
            stats["dropped_campus_or_road"] += 1
            continue

        # Se o footprint bruto encosta em rua/calcada, recorta apenas a porcao livre
        work_geoms: list[Polygon]
        if road_tree is not None:
            hit_idxs = road_tree.query(geom)
            hits = [clearance_list[idx] for idx in hit_idxs if clearance_list[idx].intersects(geom)]
            if hits:
                diff = geom.difference(unary_union(hits))
                cands = [diff] if diff.geom_type == "Polygon" else [g for g in getattr(diff, "geoms", []) if g.geom_type == "Polygon"]
                work_geoms = [g for g in cands if g.area >= 15.0 and not campus_guard.intersects(g)]
                if not work_geoms:
                    stats["dropped_campus_or_road"] += 1
                    continue
            else:
                work_geoms = [geom]
        else:
            work_geoms = [geom]

        raw_boxes: list[OrientedBox] = []
        for wg in work_geoms:
            raw_boxes.extend(_decompose_footprint(wg))

        valid_boxes: list[OrientedBox] = []
        for b in raw_boxes:
            if not _box_conflicts(b):
                valid_boxes.append(b)
            else:
                # Tenta recuar ate 15% mantendo dimensao minima >= 3.0 m
                shrunk = OrientedBox(
                    cx=b.cx,
                    cz=b.cz,
                    width_u=b.width_u * 0.85,
                    depth_v=b.depth_v * 0.85,
                    yaw_u=b.yaw_u,
                )
                if shrunk.width_u >= 3.0 and shrunk.depth_v >= 3.0 and not _box_conflicts(shrunk):
                    valid_boxes.append(shrunk)
                else:
                    stats["post_filter_dropped"] += 1

        if not valid_boxes:
            if not raw_boxes:
                stats["dropped_small"] += 1
            continue
        pending.append((rec, geom.area, valid_boxes))

    _separate_boxes(pending, stats)

    for rec, footprint_area, valid_boxes in pending:
        if not valid_boxes:
            continue
        bid = rec["id"]
        seed = _stable_hash(bid)
        h_ov = height_overrides.get(bid)
        height_m, kind = _estimate_height_and_kind(rec, footprint_area, seed, h_ov)

        mat_roll = (seed >> 4) % 20
        if kind == "warehouse":
            if mat_roll < 6:
                w_rgb = WALL_PALETTE_BRICK[seed % len(WALL_PALETTE_BRICK)]
                w_mat = MAT_BRICK
            else:
                w_rgb = WALL_PALETTE_INDUSTRIAL[seed % len(WALL_PALETTE_INDUSTRIAL)]
                w_mat = MAT_CONCRETE
        elif kind == "commercial_or_midrise":
            if height_m <= 12.5 and mat_roll < 3:
                w_rgb = WALL_PALETTE_BRICK[seed % len(WALL_PALETTE_BRICK)]
                w_mat = MAT_BRICK
            elif mat_roll < 11:
                w_rgb = WALL_PALETTE_COMMERCIAL[seed % len(WALL_PALETTE_COMMERCIAL)]
                w_mat = MAT_CONCRETE
            else:
                w_rgb = WALL_PALETTE_COMMERCIAL[seed % len(WALL_PALETTE_COMMERCIAL)]
                w_mat = MAT_SMOOTH_PLASTIC
        else:
            if mat_roll < 5:
                w_rgb = WALL_PALETTE_BRICK[seed % len(WALL_PALETTE_BRICK)]
                w_mat = MAT_BRICK
            elif mat_roll < 15:
                w_rgb = WALL_PALETTE_RESIDENTIAL[seed % len(WALL_PALETTE_RESIDENTIAL)]
                w_mat = MAT_CONCRETE
            else:
                w_rgb = WALL_PALETTE_RESIDENTIAL[seed % len(WALL_PALETTE_RESIDENTIAL)]
                w_mat = MAT_SMOOTH_PLASTIC

        roof_rgb = ROOF_PALETTE_TILE[(seed >> 8) % len(ROOF_PALETTE_TILE)]

        # Variacao sutil de tom por edificio (deterministica) para quebrar a repeticao da paleta
        jitter = ((seed >> 16) % 15) - 7
        w_rgb = tuple(max(0, min(255, c + jitter)) for c in w_rgb)
        if w_mat == MAT_BRICK:
            trim_rgb = (206, 200, 190)
        else:
            trim_rgb = tuple(max(38, c - 52) for c in w_rgb)

        kept_any_box = False
        for box in valid_boxes:
            sx = box.width_u * STUDS_PER_METER
            sz = box.depth_v * STUDS_PER_METER
            sy = height_m * STUDS_PER_METER
            cx_s = box.cx * STUDS_PER_METER
            cz_s = box.cz * STUDS_PER_METER

            ux = math.cos(box.yaw_u)
            uz = -math.sin(box.yaw_u)
            vx = math.sin(box.yaw_u)
            vz = math.cos(box.yaw_u)

            group_parts: list[TilePart] = [
                TilePart(
                    part_type=PART_BLOCK,
                    material=w_mat,
                    category=CAT_BUILDINGS,
                    flags=FLAG_COLLIDE | FLAG_SHADOW | FLAG_CAN_QUERY,
                    r=w_rgb[0],
                    g=w_rgb[1],
                    b=w_rgb[2],
                    px_studs=cx_s,
                    py_studs=sy * 0.5,
                    pz_studs=cz_s,
                    sx_studs=sx,
                    sy_studs=sy,
                    sz_studs=sz,
                    yaw_rad=box.yaw_u,
                )
            ]

            def _box_detail(
                u_m: float,
                cy_m: float,
                v_m: float,
                su_m: float,
                sy_m: float,
                sv_m: float,
                mat: int,
                rgb: tuple[int, int, int],
            ) -> TilePart:
                wx_m = box.cx + ux * u_m + vx * v_m
                wz_m = box.cz + uz * u_m + vz * v_m
                return TilePart(
                    part_type=PART_BLOCK,
                    material=mat,
                    category=CAT_BUILDINGS,
                    flags=FLAG_DETAIL,
                    r=rgb[0],
                    g=rgb[1],
                    b=rgb[2],
                    px_studs=wx_m * STUDS_PER_METER,
                    py_studs=cy_m * STUDS_PER_METER,
                    pz_studs=wz_m * STUDS_PER_METER,
                    sx_studs=su_m * STUDS_PER_METER,
                    sy_studs=sy_m * STUDS_PER_METER,
                    sz_studs=sv_m * STUDS_PER_METER,
                    yaw_rad=box.yaw_u,
                )

            # Rodape fino em todo edificio
            group_parts.append(
                _box_detail(0.0, 0.22, 0.0, box.width_u + 0.10, 0.44, box.depth_v + 0.10, MAT_CONCRETE, trim_rgb)
            )

            has_parapet_crown = False
            if kind == "house" and box.width_u >= 3.0:
                # Escolhe a fachada do eixo principal voltada para a rua mais proxima (ou deterministica)
                front_sign = 1.0 if ((seed >> 20) & 1) == 0 else -1.0
                if road_tree is not None:
                    probe_r = max(box.width_u, box.depth_v) * 0.5 + 28.0
                    near_idxs = road_tree.query(
                        shp_box(box.cx - probe_r, box.cz - probe_r, box.cx + probe_r, box.cz + probe_r)
                    )
                    if len(near_idxs) > 0:
                        p_pos = Point(box.cx + vx * (box.depth_v * 0.5 + 1.5), box.cz + vz * (box.depth_v * 0.5 + 1.5))
                        p_neg = Point(box.cx - vx * (box.depth_v * 0.5 + 1.5), box.cz - vz * (box.depth_v * 0.5 + 1.5))
                        d_pos = min(clearance_list[idx].distance(p_pos) for idx in near_idxs)
                        d_neg = min(clearance_list[idx].distance(p_neg) for idx in near_idxs)
                        front_sign = 1.0 if d_pos <= d_neg else -1.0

                face_v = front_sign * (box.depth_v * 0.5 + 0.045)
                door_rgb = DOOR_PALETTE_WOOD[(seed >> 12) % len(DOOR_PALETTE_WOOD)]
                door_h = min(2.10, height_m * 0.72)
                door_w = min(0.95, box.width_u * 0.26)

                if height_m >= 5.4 and box.width_u >= 5.0:
                    # Sobrado: 1 porta + 1 janela no terreo e 2 janelas no pavimento superior (3 janelas no total)
                    u_off = box.width_u * 0.24
                    door_left = ((seed >> 22) & 1) == 0
                    u_door = -u_off if door_left else u_off
                    u_win1 = u_off if door_left else -u_off
                    win_w = min(1.25, box.width_u * 0.26)
                    win_h = 1.05
                    group_parts.append(_box_detail(u_door, door_h * 0.5, face_v, door_w, door_h, 0.09, MAT_WOOD, door_rgb))
                    group_parts.append(_box_detail(u_win1, 1.52, face_v, win_w, win_h, 0.08, MAT_GLASS, HOUSE_WINDOW_RGB))
                    upper_cy = min(height_m - 0.85, 4.45)
                    group_parts.append(_box_detail(-u_off, upper_cy, face_v, win_w, win_h, 0.08, MAT_GLASS, HOUSE_WINDOW_RGB))
                    group_parts.append(_box_detail(u_off, upper_cy, face_v, win_w, win_h, 0.08, MAT_GLASS, HOUSE_WINDOW_RGB))
                else:
                    if box.width_u < 5.2:
                        n_win = 1
                    elif box.width_u < 8.8:
                        n_win = 2
                    else:
                        n_win = 3
                    n_slots = 1 + n_win
                    usable_u = max(2.2, box.width_u - 1.1)
                    slot_step = usable_u / n_slots
                    door_slot = (seed >> 22) % n_slots
                    win_w = min(1.30, max(0.75, slot_step * 0.55))
                    win_h = min(1.08, max(0.75, height_m * 0.32))
                    win_cy = min(height_m - win_h * 0.65, max(1.25, door_h - win_h * 0.5))
                    for s_idx in range(n_slots):
                        u_pos = -usable_u * 0.5 + (s_idx + 0.5) * slot_step
                        if s_idx == door_slot:
                            group_parts.append(
                                _box_detail(u_pos, door_h * 0.5, face_v, door_w, door_h, 0.09, MAT_WOOD, door_rgb)
                            )
                        else:
                            group_parts.append(
                                _box_detail(u_pos, win_cy, face_v, win_w, win_h, 0.08, MAT_GLASS, HOUSE_WINDOW_RGB)
                            )
            elif kind == "commercial_or_midrise" and min(box.width_u, box.depth_v) >= 3.5:
                glass_rgb = GLASS_PALETTE_COMMERCIAL[(seed >> 10) % len(GLASS_PALETTE_COMMERCIAL)]
                n_floors = max(1, min(8, int(round(height_m / 3.2))))
                floor_h = height_m / n_floors

                # Lajes de concreto finas (0.18 m) separando os pavimentos
                if n_floors >= 2:
                    for f in range(1, n_floors):
                        group_parts.append(
                            _box_detail(0.0, f * floor_h, 0.0, box.width_u + 0.16, 0.18, box.depth_v + 0.16, MAT_CONCRETE, trim_rgb)
                        )
                else:
                    slab_y = min(height_m - 0.35, max(2.4, height_m * 0.76))
                    group_parts.append(
                        _box_detail(0.0, slab_y, 0.0, box.width_u + 0.16, 0.18, box.depth_v + 0.16, MAT_CONCRETE, trim_rgb)
                    )

                # Janelas em MAT_GLASS (com pilares solidos nos cantos)
                for f in range(n_floors):
                    if n_floors >= 2:
                        win_h = min(1.45, floor_h * 0.46)
                        win_cy = f * floor_h + floor_h * 0.54
                    else:
                        slab_y = min(height_m - 0.35, max(2.4, height_m * 0.76))
                        win_h = min(1.50, slab_y * 0.56)
                        win_cy = slab_y * 0.50

                    if box.width_u >= 9.0:
                        corner_u = max(0.75, box.width_u * 0.08)
                        pillar_u = max(0.80, box.width_u * 0.10)
                        bay_w = max(1.4, (box.width_u - 2.0 * corner_u - pillar_u) * 0.5)
                        bay_off = (pillar_u + bay_w) * 0.5
                        group_parts.append(
                            _box_detail(-bay_off, win_cy, 0.0, bay_w, win_h, box.depth_v + 0.08, MAT_GLASS, glass_rgb)
                        )
                        group_parts.append(
                            _box_detail(bay_off, win_cy, 0.0, bay_w, win_h, box.depth_v + 0.08, MAT_GLASS, glass_rgb)
                        )
                    else:
                        bay_w = max(1.6, box.width_u - 1.3)
                        group_parts.append(
                            _box_detail(0.0, win_cy, 0.0, bay_w, win_h, box.depth_v + 0.08, MAT_GLASS, glass_rgb)
                        )

                    if box.depth_v >= 7.0:
                        bay_v = max(1.8, box.depth_v - max(1.6, box.depth_v * 0.24))
                        group_parts.append(
                            _box_detail(0.0, win_cy, 0.0, box.width_u + 0.08, win_h, bay_v, MAT_GLASS, glass_rgb)
                        )

                # Platibanda / moldura de topo em predios comerciais maiores
                if height_m >= 7.5 or (box.width_u * box.depth_v) >= 180.0:
                    has_parapet_crown = True
                    group_parts.append(
                        _box_detail(0.0, height_m + 0.16, 0.0, box.width_u + 0.24, 0.44, box.depth_v + 0.24, MAT_CONCRETE, trim_rgb)
                    )

            # Cobertura por tipologia
            if kind == "house":
                roof_h_m = min(1.5, max(0.7, box.depth_v * 0.22))
                roof_sy = roof_h_m * STUDS_PER_METER
                half_v_m = box.depth_v * 0.25 + 0.12
                for side in (-1.0, 1.0):
                    w_yaw = box.yaw_u if side < 0 else (box.yaw_u + math.pi)
                    wx_s = (box.cx + vx * half_v_m * side) * STUDS_PER_METER
                    wz_s = (box.cz + vz * half_v_m * side) * STUDS_PER_METER
                    group_parts.append(
                        TilePart(
                            part_type=PART_WEDGE,
                            material=MAT_SLATE,
                            category=CAT_BUILDINGS,
                            flags=0,
                            r=roof_rgb[0],
                            g=roof_rgb[1],
                            b=roof_rgb[2],
                            px_studs=wx_s,
                            py_studs=sy + roof_sy * 0.5,
                            pz_studs=wz_s,
                            sx_studs=sx + 0.8,
                            sy_studs=roof_sy,
                            sz_studs=(box.depth_v * 0.5 + 0.28) * STUDS_PER_METER,
                            yaw_rad=w_yaw,
                        )
                    )
            elif kind == "warehouse":
                cap_sy = 0.35 * STUDS_PER_METER
                group_parts.append(
                    TilePart(
                        part_type=PART_BLOCK,
                        material=MAT_METAL,
                        category=CAT_BUILDINGS,
                        flags=0,
                        r=148,
                        g=154,
                        b=160,
                        px_studs=cx_s,
                        py_studs=sy + cap_sy * 0.5,
                        pz_studs=cz_s,
                        sx_studs=sx + 1.0,
                        sy_studs=cap_sy,
                        sz_studs=sz + 1.0,
                        yaw_rad=box.yaw_u,
                    )
                )
            else:
                cap_sy = (0.42 if has_parapet_crown else 0.28) * STUDS_PER_METER
                cap_sx = max(1.0, (box.width_u - 0.60) * STUDS_PER_METER) if has_parapet_crown else (sx + 0.4)
                cap_sz = max(1.0, (box.depth_v - 0.60) * STUDS_PER_METER) if has_parapet_crown else (sz + 0.4)
                group_parts.append(
                    TilePart(
                        part_type=PART_BLOCK,
                        material=MAT_CONCRETE,
                        category=CAT_BUILDINGS,
                        flags=0,
                        r=76,
                        g=80,
                        b=86,
                        px_studs=cx_s,
                        py_studs=sy + cap_sy * 0.5,
                        pz_studs=cz_s,
                        sx_studs=cap_sx,
                        sy_studs=cap_sy,
                        sz_studs=cap_sz,
                        yaw_rad=box.yaw_u,
                    )
                )

            # Gate final: nenhuma part deste grupo (inclusive beirais) pode invadir pista/calcada
            if exact_road_tree is not None:
                conflict = False
                for gp in group_parts:
                    gpoly = _tile_part_footprint_m(gp, extra_margin_m=0.02)
                    if any(exact_road_polys[idx].intersects(gpoly) for idx in exact_road_tree.query(gpoly)):
                        conflict = True
                        break
                if conflict:
                    stats["post_filter_dropped"] += 1
                    continue

            parts.extend(group_parts)
            stats["building_parts"] += len(group_parts)
            preview_polys.append(obb_world_polygon(box))
            kept_any_box = True

        if kept_any_box:
            stats["kept_buildings"] += 1

    return parts, preview_polys, stats


def build_trees(
    boundary_xz: BaseGeometry,
    campus_poly: BaseGeometry,
    road_clearance_poly: BaseGeometry | list[BaseGeometry],
    building_polys: list[Polygon],
    extra_road_parts: list[TilePart] | None = None,
    anchor_streets: list[dict[str, Any]] | None = None,
    tile_size_m: float = 500.0,
    grid_m: float = 31.0,
    max_trees_per_tile: int = 200,
    existing_tile_counts: dict[tuple[int, int], int] | None = None,
    max_tile_parts: int = 6000,
) -> tuple[list[TilePart], dict[str, int]]:
    """Distribui arvores simples de 2 Parts (tronco + copa) de forma deterministica em areas livres."""
    inner_boundary = boundary_xz.buffer(-5.0)
    if inner_boundary.is_empty:
        return [], {"trees": 0, "tree_parts": 0}
    shapely.prepare(inner_boundary)

    obstacles: list[BaseGeometry] = []
    if campus_poly is not None and not campus_poly.is_empty:
        obstacles.append(campus_poly.buffer(6.0))
    if isinstance(road_clearance_poly, list):
        obstacles.extend(g for g in road_clearance_poly if not g.is_empty)
    elif road_clearance_poly is not None and not road_clearance_poly.is_empty:
        obstacles.append(road_clearance_poly)
    if extra_road_parts:
        for rp in extra_road_parts:
            if rp.category in (CAT_ROADS, CAT_SIDEWALKS) and rp.flags != 0:
                obstacles.append(_tile_part_footprint_m(rp, extra_margin_m=0.8))
    if anchor_streets:
        for st in anchor_streets:
            pts = st.get("points") or []
            if len(pts) >= 2:
                obstacles.append(LineString(pts).buffer(float(st.get("width", 7.5)) * 0.5 + 3.0, cap_style="flat"))
    if building_polys:
        obstacles.extend(p for p in building_polys if not p.is_empty)

    obs_tree = STRtree(obstacles) if obstacles else None

    minx, minz, maxx, maxz = inner_boundary.bounds
    gx0 = int(math.floor(minx / grid_m))
    gx1 = int(math.floor(maxx / grid_m))
    gz0 = int(math.floor(minz / grid_m))
    gz1 = int(math.floor(maxz / grid_m))

    jitter_span = grid_m * 0.72
    raw_cands: list[tuple[int, float, float, float]] = []
    cand_points: list[Point] = []
    for gx in range(gx0, gx1 + 1):
        for gz in range(gz0, gz1 + 1):
            h = _stable_hash(f"tree:{gx}:{gz}")
            if (h % 100) < 24:
                continue
            jx = (((h >> 8) & 0xFFFF) / 65535.0 - 0.5) * jitter_span
            jz = (((h >> 24) & 0xFFFF) / 65535.0 - 0.5) * jitter_span
            x = (gx + 0.5) * grid_m + jx
            z = (gz + 0.5) * grid_m + jz
            t_scale = 0.80 + (((h >> 40) & 0xFF) / 255.0) * 0.52
            raw_cands.append((h, x, z, t_scale))
            cand_points.append(Point(x, z))

    if not raw_cands:
        return [], {"trees": 0, "tree_parts": 0}

    inside_mask = shapely.contains(inner_boundary, cand_points)
    in_cands: list[tuple[int, float, float, float]] = []
    in_boxes: list[Polygon] = []
    for idx, is_in in enumerate(inside_mask):
        if not is_in:
            continue
        h, x, z, t_scale = raw_cands[idx]
        clear_r = (3.8 * t_scale) * 0.5 + 1.5
        in_cands.append((h, x, z, t_scale))
        in_boxes.append(shp_box(x - clear_r, z - clear_r, x + clear_r, z + clear_r))

    if not in_cands:
        return [], {"trees": 0, "tree_parts": 0}

    blocked_idxs: set[int] = set()
    if obs_tree is not None:
        hit_pairs = obs_tree.query(in_boxes, predicate="intersects")
        if len(hit_pairs) == 2 and len(hit_pairs[0]) > 0:
            blocked_idxs = set(hit_pairs[0].tolist())

    by_tile: dict[tuple[int, int], list[tuple[int, float, float, float]]] = {}
    for idx, cand in enumerate(in_cands):
        if idx in blocked_idxs:
            continue
        _, x, z, _ = cand
        tkey = (int(math.floor(x / tile_size_m)), int(math.floor(z / tile_size_m)))
        by_tile.setdefault(tkey, []).append(cand)

    tree_parts: list[TilePart] = []
    kept_trees = 0
    for tkey, tcands in sorted(by_tile.items()):
        cap = max_trees_per_tile
        if existing_tile_counts is not None:
            used = existing_tile_counts.get(tkey, 0)
            cap = min(cap, max(0, (max_tile_parts - 200 - used) // 2))
        if cap <= 0:
            continue
        if len(tcands) > cap:
            tcands.sort(key=lambda item: item[0])
            tcands = tcands[:cap]

        for h, x, z, t_scale in tcands:
            px_s = x * STUDS_PER_METER
            pz_s = z * STUDS_PER_METER
            trunk_d_s = (0.48 * t_scale) * STUDS_PER_METER
            trunk_h_m = 2.55 * t_scale
            trunk_sy = trunk_h_m * STUDS_PER_METER

            canopy_w_s = (3.8 * t_scale) * STUDS_PER_METER
            canopy_h_m = 2.75 * t_scale
            canopy_sy = canopy_h_m * STUDS_PER_METER
            canopy_cy_s = (trunk_h_m + canopy_h_m * 0.35) * STUDS_PER_METER
            canopy_rgb = TREE_CANOPY_PALETTE[(h >> 3) % len(TREE_CANOPY_PALETTE)]
            canopy_type = PART_CYLINDER if ((h >> 5) & 1) == 0 else PART_BLOCK
            canopy_yaw = (((h >> 48) & 0xFFFF) / 65536.0) * math.tau if canopy_type == PART_BLOCK else 0.0

            tree_parts.append(
                TilePart(
                    part_type=PART_CYLINDER,
                    material=MAT_WOOD,
                    category=CAT_GROUND,
                    flags=FLAG_DETAIL,
                    r=104,
                    g=72,
                    b=46,
                    px_studs=px_s,
                    py_studs=trunk_sy * 0.5,
                    pz_studs=pz_s,
                    sx_studs=trunk_d_s,
                    sy_studs=trunk_sy,
                    sz_studs=trunk_d_s,
                    yaw_rad=0.0,
                )
            )
            tree_parts.append(
                TilePart(
                    part_type=canopy_type,
                    material=MAT_GRASS,
                    category=CAT_GROUND,
                    flags=FLAG_DETAIL | FLAG_SHADOW,
                    r=canopy_rgb[0],
                    g=canopy_rgb[1],
                    b=canopy_rgb[2],
                    px_studs=px_s,
                    py_studs=canopy_cy_s,
                    pz_studs=pz_s,
                    sx_studs=canopy_w_s,
                    sy_studs=canopy_sy,
                    sz_studs=canopy_w_s,
                    yaw_rad=canopy_yaw,
                )
            )
            kept_trees += 1

    return tree_parts, {"trees": kept_trees, "tree_parts": len(tree_parts)}
