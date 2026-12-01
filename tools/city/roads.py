"""Conflacao de ruas do Overture Maps com as 9 ruas-ancora, grafo viario topologico (IFC3) e geometria viaria."""

from __future__ import annotations

from dataclasses import dataclass, field
import math
from typing import Any
import zlib

import shapely
from shapely.geometry import LineString, MultiLineString, Point, Polygon
from shapely.geometry.base import BaseGeometry
from shapely.ops import nearest_points, unary_union
from shapely.strtree import STRtree

from .codec import (
    CAT_GROUND,
    CAT_ROADS,
    CAT_SIDEWALKS,
    FLAG_CAN_QUERY,
    FLAG_COLLIDE,
    FLAG_DETAIL,
    FLAG_SHADOW,
    INVALID_INDEX,
    MAT_ASPHALT,
    MAT_CONCRETE,
    MAT_GRASS,
    MAT_METAL,
    MAT_NEON,
    MAT_SLATE,
    MAT_SMOOTH_PLASTIC,
    MAT_WOOD,
    NODE_CONTROL_PRIORITY,
    NODE_CONTROL_ROUNDABOUT,
    NODE_CONTROL_SIGNALIZED,
    NODE_CONTROL_TILE_BORDER,
    NODE_CONTROL_UNCONTROLLED,
    PART_BLOCK,
    PART_CYLINDER,
    STUDS_PER_METER,
    TileCrosswalk,
    TileParkedSlot,
    TilePart,
    TileRoadEdge,
    TileRoadGraph,
    TileRoadNode,
    TileTrafficLight,
    TileTurnRestriction,
    border_node_id,
    rclass_to_id,
    stable_id_from_str,
)
from .fetch import estimate_lanes
from .project import normalize_street_name

EXCLUDED_ROAD_CLASSES = {
    "footway",
    "path",
    "steps",
    "cycleway",
    "bridleway",
    "pedestrian",
    "corridor",
    "via_ferrata",
}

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
    "unknown": 7.0,
}

# Padrao brasileiro (CTB / DNIT) quando Overture nao informa speed_limits
BRAZIL_SPEED_LIMITS_KMH: dict[str, int] = {
    "motorway": 100,
    "trunk": 80,
    "primary": 60,
    "secondary": 50,
    "tertiary": 40,
    "residential": 30,
    "living_street": 20,
    "unclassified": 40,
    "service": 20,
    "track": 20,
    "unknown": 30,
}

TRAFFIC_DENSITY_BY_RCLASS: dict[str, int] = {
    "motorway": 240,
    "trunk": 215,
    "primary": 190,
    "secondary": 140,
    "tertiary": 115,
    "unclassified": 80,
    "residential": 55,
    "living_street": 30,
    "service": 18,
    "track": 10,
    "unknown": 40,
}

RCLASS_PRIORITY_RANK: dict[str, int] = {
    "motorway": 9,
    "trunk": 8,
    "primary": 7,
    "secondary": 6,
    "tertiary": 5,
    "unclassified": 4,
    "residential": 3,
    "living_street": 2,
    "service": 1,
    "track": 1,
    "unknown": 2,
}

UNPAVED_SURFACES = {"unpaved", "dirt", "gravel", "earth", "sand", "ground", "grass", "mud"}
CENTERLINE_CLASSES = {"motorway", "trunk", "primary", "secondary", "tertiary"}
NO_SIDEWALK_CLASSES = {"service", "track", "motorway", "trunk"}
NO_PARKING_CLASSES = {"motorway", "trunk", "service", "track"}
CROSSWALK_CLASSES = {"primary", "secondary", "tertiary", "residential"}
SIGNAL_ELIGIBLE_CLASSES = {"trunk", "primary", "secondary", "tertiary"}
STREET_TREE_CLASSES = {"primary", "secondary", "tertiary", "residential"}
STREET_TREE_PALETTE = (
    (74, 124, 58),
    (84, 134, 64),
    (66, 114, 52),
    (92, 138, 70),
)

MIN_MICRO_SEG_M = 1.5
CAR_HALF_WIDTH_M = 0.95
CAR_LANE_CLEARANCE_M = 0.15
MAX_PARKED_SLOTS_PER_TILE = 16
MAX_TRAFFIC_LIGHTS_PER_TILE = 12


@dataclass(slots=True)
class RoadSegment:
    p0: tuple[float, float]
    p1: tuple[float, float]
    width_m: float
    rclass: str
    is_unpaved: bool
    has_sidewalk: bool
    has_centerline: bool


@dataclass(slots=True)
class GraphNode:
    id: int
    x_m: float
    z_m: float
    is_border: bool = False
    control_type: int = NODE_CONTROL_UNCONTROLLED
    connector_ids: set[str] = field(default_factory=set)
    incident_edges: list[int] = field(default_factory=list)


@dataclass(slots=True)
class GraphEdge:
    id: int
    source_id: str
    from_node: int
    to_node: int
    points_m: list[tuple[float, float]]
    rclass: str
    rclass_id: int
    width_m: float
    is_oneway: bool
    oneway_backward: bool
    lanes_forward: int
    lanes_backward: int
    lane_width_m: float
    speed_limit_kmh: int
    traffic_density: int
    allows_parking: bool
    is_bridge: bool
    is_roundabout: bool
    is_link: bool
    is_unpaved: bool
    has_sidewalk: bool
    has_centerline: bool
    is_anchor: bool = False


@dataclass(slots=True)
class GraphTurnRestriction:
    via_node: int
    from_edge: int
    to_edge: int
    is_prohibited: bool = True
    from_backward: bool = False
    to_backward: bool = False
    motor_vehicle_only: bool = True


@dataclass(slots=True)
class GraphCrosswalk:
    x_m: float
    z_m: float
    yaw_rad: float
    width_m: float
    node_idx: int
    edge_idx: int
    has_stop_line: bool = True
    has_zebra: bool = True


@dataclass(slots=True)
class GraphParkedSlot:
    x_m: float
    z_m: float
    yaw_rad: float
    edge_idx: int
    side_left: bool = False
    is_parallel: bool = True


@dataclass(slots=True)
class GraphTrafficLight:
    x_m: float
    z_m: float
    yaw_rad: float
    is_cantilever: bool
    node_idx: int
    edge_idx: int


@dataclass(slots=True)
class GlobalRoadGraph:
    nodes: list[GraphNode] = field(default_factory=list)
    edges: list[GraphEdge] = field(default_factory=list)
    turn_restrictions: list[GraphTurnRestriction] = field(default_factory=list)
    crosswalks: list[GraphCrosswalk] = field(default_factory=list)
    parked_slots: list[GraphParkedSlot] = field(default_factory=list)
    traffic_lights: list[GraphTrafficLight] = field(default_factory=list)


@dataclass(slots=True)
class _LineCandidate:
    geom: LineString
    source_id: str
    rclass: str
    width_m: float
    is_oneway: bool
    oneway_backward: bool
    lanes_forward: int
    lanes_backward: int
    lane_width_m: float
    speed_limit_kmh: int
    traffic_density: int
    allows_parking: bool
    is_bridge: bool
    is_roundabout: bool
    is_link: bool
    is_unpaved: bool
    has_sidewalk: bool
    has_centerline: bool
    is_anchor: bool
    connectors: list[tuple[str, float, float]] = field(default_factory=list)


@dataclass(slots=True)
class RoadNetworkOutput:
    parts: list[TilePart]
    road_clearance_geoms: list[BaseGeometry]
    road_lines: list[LineString]
    stats: dict[str, int]
    segments: list[RoadSegment] = field(default_factory=list)
    protected_campus: BaseGeometry = field(default_factory=Polygon)
    all_carriage_items: list[BaseGeometry] = field(default_factory=list)
    global_graph: GlobalRoadGraph = field(default_factory=GlobalRoadGraph)
    tile_graphs: dict[tuple[int, int], TileRoadGraph] = field(default_factory=dict)


def _extract_linestrings(geom: BaseGeometry) -> list[LineString]:
    if geom.is_empty:
        return []
    if geom.geom_type == "LineString":
        return [geom] if geom.length > 0.4 else []
    if geom.geom_type in {"MultiLineString", "GeometryCollection"}:
        out: list[LineString] = []
        for g in geom.geoms:
            out.extend(_extract_linestrings(g))
        return out
    return []


def _angle_diff_deg(dx1: float, dz1: float, dx2: float, dz2: float) -> float:
    n1 = math.hypot(dx1, dz1)
    n2 = math.hypot(dx2, dz2)
    if n1 < 1e-6 or n2 < 1e-6:
        return 90.0
    dot = abs((dx1 * dx2 + dz1 * dz2) / (n1 * n2))
    dot = max(-1.0, min(1.0, dot))
    return math.degrees(math.acos(dot))


def _match_anchor_index(line: LineString, anchors: list[tuple[LineString, float, str]]) -> int | None:
    """Detecta qual rua-ancora um trecho Overture duplica paralelamente (ou None)."""
    if line.length < 1.0 or not anchors:
        return None
    sample_count = max(3, min(15, int(line.length / 8.0) + 1))
    inside = 0
    parallel = 0
    vote_counts: dict[int, int] = {}
    for i in range(sample_count):
        frac = i / (sample_count - 1)
        pt = line.interpolate(frac, normalized=True)
        d0 = max(0.0, frac * line.length - 1.0)
        d1 = min(line.length, frac * line.length + 1.0)
        q0 = line.interpolate(d0)
        q1 = line.interpolate(d1)
        ldx, ldz = q1.x - q0.x, q1.y - q0.y

        for idx, (anc, w, _) in enumerate(anchors):
            if anc.distance(pt) <= (w * 0.5 + 5.0):
                inside += 1
                ad = anc.project(pt)
                a0 = anc.interpolate(max(0.0, ad - 1.0))
                a1 = anc.interpolate(min(anc.length, ad + 1.0))
                if _angle_diff_deg(ldx, ldz, a1.x - a0.x, a1.y - a0.y) < 25.0:
                    parallel += 1
                    vote_counts[idx] = vote_counts.get(idx, 0) + 1
                break
    if (inside / sample_count) >= 0.60 and (parallel / sample_count) >= 0.50 and vote_counts:
        return max(vote_counts.items(), key=lambda kv: kv[1])[0]
    return None


def _is_parallel_duplicate(line: LineString, anchors: list[tuple[LineString, float, str]]) -> bool:
    """Detecta trechos Overture que duplicam paralelamente uma rua-ancora existente."""
    return _match_anchor_index(line, anchors) is not None


def _split_long_segment(p0: tuple[float, float], p1: tuple[float, float], max_len_m: float = 110.0) -> list[tuple[tuple[float, float], tuple[float, float]]]:
    dx = p1[0] - p0[0]
    dz = p1[1] - p0[1]
    length = math.hypot(dx, dz)
    if length <= max_len_m:
        return [(p0, p1)]
    n = int(math.ceil(length / max_len_m))
    pts = [(p0[0] + dx * (i / n), p0[1] + dz * (i / n)) for i in range(n + 1)]
    return [(pts[i], pts[i + 1]) for i in range(n)]


def _segment_center_yaw(p0: tuple[float, float], p1: tuple[float, float]) -> tuple[float, float, float, float]:
    """Retorna (cx, cz, length, yaw_rad) com +Z local ao longo de (p0->p1)."""
    dx = p1[0] - p0[0]
    dz = p1[1] - p0[1]
    length = math.hypot(dx, dz)
    cx = (p0[0] + p1[0]) * 0.5
    cz = (p0[1] + p1[1]) * 0.5
    # Em Roblox, CFrame.Angles(0, yaw, 0) leva +Z local (0,0,1) para (sin(yaw), 0, cos(yaw))
    yaw = math.atan2(dx, dz)
    return cx, cz, length, yaw


def _snap_key(pt: tuple[float, float], cell_m: float = 0.6) -> tuple[int, int]:
    return (int(round(pt[0] / cell_m)), int(round(pt[1] / cell_m)))


class _SpatialHash2D:
    """Grade espacial 2D O(1) para verificacao de raio minimo entre pontos."""

    __slots__ = ("cell_m", "cells")

    def __init__(self, cell_m: float) -> None:
        self.cell_m = cell_m
        self.cells: dict[tuple[int, int], list[tuple[float, float]]] = {}

    def _key(self, x: float, z: float) -> tuple[int, int]:
        return (int(math.floor(x / self.cell_m)), int(math.floor(z / self.cell_m)))

    def has_within(self, x: float, z: float, radius_m: float) -> bool:
        r2 = radius_m * radius_m
        cx, cz = self._key(x, z)
        span = int(math.ceil(radius_m / self.cell_m))
        for dx in range(-span, span + 1):
            for dz in range(-span, span + 1):
                for px, pz in self.cells.get((cx + dx, cz + dz), ()):
                    if (x - px) ** 2 + (z - pz) ** 2 < r2:
                        return True
        return False

    def add(self, x: float, z: float) -> None:
        self.cells.setdefault(self._key(x, z), []).append((x, z))


def _resolve_speed_limit_kmh(rec: dict[str, Any], rclass: str, is_link: bool) -> int:
    raw_spd = rec.get("speed_limit_kmh")
    if isinstance(raw_spd, (int, float)) and raw_spd > 0:
        return max(10, min(255, int(round(float(raw_spd)))))
    base = BRAZIL_SPEED_LIMITS_KMH.get(rclass, 30)
    if is_link:
        return max(20, min(60, int(round(base * 0.7))))
    return base


def _resolve_traffic_density(rec: dict[str, Any], rclass: str, is_link: bool) -> int:
    base = TRAFFIC_DENSITY_BY_RCLASS.get(rclass, 40)
    if is_link:
        base = int(round(base * 0.75))
    if rec.get("is_private") or (rec.get("allows_motor_vehicle") is False and rclass in {"service", "track", "residential", "living_street"}):
        base = min(base, 20)
    return max(0, min(255, base))


def _resolve_lanes_and_parking(
    rec: dict[str, Any],
    rclass: str,
    width_m: float,
    is_oneway: bool,
    oneway_dir: str | None,
    is_link: bool,
    is_bridge: bool,
    is_roundabout: bool,
    is_unpaved: bool,
) -> tuple[int, int, float, bool]:
    """Calcula (lanes_fwd, lanes_bwd, lane_width_m, allows_parking) sem colisao entre faixas e vagas."""
    lf = rec.get("lanes_forward")
    lb = rec.get("lanes_backward")
    lw = rec.get("lane_width_m")
    if not (isinstance(lf, int) and isinstance(lb, int) and isinstance(lw, (int, float)) and lw > 0):
        lf, lb, lw = estimate_lanes(rclass, width_m, is_oneway, oneway_dir, is_link)
    else:
        lf, lb, lw = int(lf), int(lb), float(lw)

    # Em ruas locais/coletoras urbanas de mao unica estreitas (<=7.5m), 1 faixa central + estacionamento lateral
    if (
        is_oneway
        and not is_link
        and not is_bridge
        and not is_roundabout
        and not is_unpaved
        and rclass in {"residential", "living_street", "unclassified"}
        and 5.8 <= width_m <= 7.6
    ):
        if oneway_dir == "backward":
            lf, lb, lw = 0, 1, 3.5
        else:
            lf, lb, lw = 1, 0, 3.5

    # Em avenidas urbanas primarias de >=8.8m (sem ponte/link/rotatoria), faixas de 3.0m deixam acostamento p/ vaga
    if (
        not is_unpaved
        and not is_bridge
        and not is_link
        and not is_roundabout
        and rclass == "primary"
        and width_m >= 8.8
    ):
        if is_oneway and (lf + lb) <= 2:
            lw = min(lw, 2.95)
        elif not is_oneway and lf == 1 and lb == 1:
            lw = min(lw, 3.0)

    if is_oneway:
        if oneway_dir == "backward":
            lf = 0
            lb = max(1, lb)
        else:
            lf = max(1, lf)
            lb = 0
    else:
        lf = max(1, lf)
        lb = max(1, lb)

    allows_parking = False
    if (
        not is_unpaved
        and not is_bridge
        and not is_link
        and not is_roundabout
        and rclass not in NO_PARKING_CLASSES
        and not rec.get("is_private")
    ):
        half_w = width_m * 0.5
        park_center = half_w - CAR_HALF_WIDTH_M
        park_inner = park_center - CAR_HALF_WIDTH_M
        total_lanes = lf + lb
        if is_oneway:
            outer_lane_center = 0.5 * (total_lanes - 1) * lw
        else:
            outer_lane_center = (max(lf, lb) - 0.5) * lw
        if park_inner >= outer_lane_center + CAR_HALF_WIDTH_M + CAR_LANE_CLEARANCE_M - 1e-6:
            allows_parking = True

    return lf, lb, round(float(lw), 2), allows_parking


def _smooth_and_clean_polyline(
    pts: list[tuple[float, float]],
    allow_smooth: bool = True,
    min_seg_m: float = MIN_MICRO_SEG_M,
) -> list[tuple[float, float]]:
    """Remove micro-segmentos interiores (<1.5m) e suaviza dobras bruscas preservando nos extremos."""
    if len(pts) <= 2:
        return list(pts)

    # 1) Remove vertices internos que geram micro-segmentos < min_seg_m
    cleaned: list[tuple[float, float]] = [pts[0]]
    end_pt = pts[-1]
    for p in pts[1:-1]:
        if math.hypot(p[0] - cleaned[-1][0], p[1] - cleaned[-1][1]) < min_seg_m:
            continue
        if math.hypot(end_pt[0] - p[0], end_pt[1] - p[1]) < min_seg_m:
            continue
        cleaned.append(p)
    cleaned.append(end_pt)

    if not allow_smooth or len(cleaned) <= 2:
        return cleaned

    # 2) Chanfro suave em curvas fechadas (20 deg .. 85 deg) para evitar degraus de asfalto/calcada
    smoothed: list[tuple[float, float]] = [cleaned[0]]
    for i in range(1, len(cleaned) - 1):
        prev_p = smoothed[-1]
        cur_p = cleaned[i]
        next_p = cleaned[i + 1]
        v1x, v1z = cur_p[0] - prev_p[0], cur_p[1] - prev_p[1]
        v2x, v2z = next_p[0] - cur_p[0], next_p[1] - cur_p[1]
        l1 = math.hypot(v1x, v1z)
        l2 = math.hypot(v2x, v2z)
        if l1 < 5.0 or l2 < 5.0:
            smoothed.append(cur_p)
            continue
        dot = max(-1.0, min(1.0, (v1x * v2x + v1z * v2z) / (l1 * l2)))
        defl_deg = math.degrees(math.acos(dot))
        if 20.0 <= defl_deg <= 85.0:
            cut = min(3.2, l1 * 0.25, l2 * 0.25)
            q_in = (cur_p[0] - (v1x / l1) * cut, cur_p[1] - (v1z / l1) * cut)
            q_out = (cur_p[0] + (v2x / l2) * cut, cur_p[1] + (v2z / l2) * cut)
            if math.hypot(q_out[0] - q_in[0], q_out[1] - q_in[1]) >= min_seg_m:
                smoothed.append(q_in)
                smoothed.append(q_out)
                continue
        smoothed.append(cur_p)
    smoothed.append(cleaned[-1])
    return smoothed


def _polyline_length(pts: list[tuple[float, float]]) -> float:
    total = 0.0
    for i in range(len(pts) - 1):
        total += math.hypot(pts[i + 1][0] - pts[i][0], pts[i + 1][1] - pts[i][1])
    return total


def _collapse_micro_edges(nodes: list[GraphNode], edges: list[GraphEdge], min_len_m: float = MIN_MICRO_SEG_M) -> None:
    """Funde pares de nos interiores ligados por arestas degeneradas (<1.5m) preservando nos de borda."""
    if not edges:
        return
    parent = list(range(len(nodes)))

    def find(u: int) -> int:
        while parent[u] != u:
            parent[u] = parent[parent[u]]
            u = parent[u]
        return u

    for e in edges:
        if e.from_node == e.to_node:
            continue
        if _polyline_length(e.points_m) >= min_len_m:
            continue
        u = find(e.from_node)
        v = find(e.to_node)
        if u == v:
            continue
        nu, nv = nodes[u], nodes[v]
        if nu.is_border and nv.is_border:
            continue
        if nv.is_border and not nu.is_border:
            u, v = v, u
            nu, nv = nodes[u], nodes[v]
        # Mantem u (fixo se for borda; senao media)
        if not nu.is_border:
            nu.x_m = 0.5 * (nu.x_m + nv.x_m)
            nu.z_m = 0.5 * (nu.z_m + nv.z_m)
        nu.connector_ids.update(nv.connector_ids)
        parent[v] = u

    for e in edges:
        e.from_node = find(e.from_node)
        e.to_node = find(e.to_node)
        if e.points_m:
            na = nodes[e.from_node]
            nb = nodes[e.to_node]
            e.points_m[0] = (na.x_m, na.z_m)
            e.points_m[-1] = (nb.x_m, nb.z_m)

    # Remove auto-lacos degenerados gerados pelo colapso
    kept: list[GraphEdge] = []
    for e in edges:
        if e.from_node == e.to_node and _polyline_length(e.points_m) < min_len_m * 2.0:
            continue
        kept.append(e)
    edges[:] = kept

    for nd in nodes:
        nd.incident_edges.clear()
    for ei, e in enumerate(edges):
        nodes[e.from_node].incident_edges.append(ei)
        if e.to_node != e.from_node:
            nodes[e.to_node].incident_edges.append(ei)


def _node_max_width(node: GraphNode, edges: list[GraphEdge]) -> float:
    return max((edges[ei].width_m for ei in node.incident_edges), default=7.0)


def _edge_can_enter_node(edge: GraphEdge, node_idx: int) -> bool:
    if not edge.is_oneway:
        return edge.to_node == node_idx or edge.from_node == node_idx
    if edge.oneway_backward:
        return edge.from_node == node_idx
    return edge.to_node == node_idx


def _edge_can_exit_node(edge: GraphEdge, node_idx: int) -> bool:
    if not edge.is_oneway:
        return edge.from_node == node_idx or edge.to_node == node_idx
    if edge.oneway_backward:
        return edge.to_node == node_idx
    return edge.from_node == node_idx


def _edge_approach_dir_into_node(edge: GraphEdge, node_idx: int) -> tuple[float, float, float] | None:
    """Retorna (ux, uz, end_seg_len) entrando em node_idx, ou None se degenerado."""
    pts = edge.points_m
    if len(pts) < 2:
        return None
    if edge.to_node == node_idx:
        p_prev, p_node = pts[-2], pts[-1]
    elif edge.from_node == node_idx:
        p_prev, p_node = pts[1], pts[0]
    else:
        return None
    dx = p_node[0] - p_prev[0]
    dz = p_node[1] - p_prev[1]
    seg_len = math.hypot(dx, dz)
    if seg_len < 1e-4:
        return None
    return dx / seg_len, dz / seg_len, seg_len


def _compute_node_control_type(node: GraphNode, edges: list[GraphEdge], has_signal: bool) -> int:
    if node.is_border:
        return NODE_CONTROL_TILE_BORDER
    if any(edges[ei].is_roundabout for ei in node.incident_edges):
        return NODE_CONTROL_ROUNDABOUT
    if has_signal:
        return NODE_CONTROL_SIGNALIZED
    if len(node.incident_edges) >= 3:
        ranks = {RCLASS_PRIORITY_RANK.get(edges[ei].rclass, 2) for ei in node.incident_edges}
        if len(ranks) >= 2:
            return NODE_CONTROL_PRIORITY
    return NODE_CONTROL_UNCONTROLLED


def _resolve_prohibited_turns(
    nodes: list[GraphNode],
    edges: list[GraphEdge],
    raw_prohibited: list[tuple[str, dict[str, Any]]],
) -> list[GraphTurnRestriction]:
    """Mapeia prohibited_transitions do Overture para indices topologicos (via_node, from_edge, to_edge)."""
    if not raw_prohibited:
        return []

    conn_to_nodes: dict[str, list[int]] = {}
    for ni, nd in enumerate(nodes):
        for cid in nd.connector_ids:
            conn_to_nodes.setdefault(cid, []).append(ni)

    seg_to_edges: dict[str, list[int]] = {}
    for ei, e in enumerate(edges):
        seg_to_edges.setdefault(e.source_id, []).append(ei)

    turns: list[GraphTurnRestriction] = []
    seen: set[tuple[int, int, int, bool, bool]] = set()

    for from_seg_id, pt in raw_prohibited:
        seq = pt.get("sequence") or []
        if len(seq) != 1:
            continue
        step = seq[0]
        via_cid = step.get("connector_id")
        to_seg_id = step.get("segment_id")
        if not via_cid or not to_seg_id:
            continue

        via_candidates = conn_to_nodes.get(via_cid)
        if not via_candidates:
            continue
        from_candidates = seg_to_edges.get(from_seg_id, [])
        to_candidates = seg_to_edges.get(to_seg_id, [])
        if not from_candidates or not to_candidates:
            continue

        when = pt.get("when") or {}
        when_heading = when.get("heading")
        final_heading = pt.get("final_heading")
        modes = when.get("mode") or []
        motor_only = (not modes) or any(m in {"motor_vehicle", "car", "motorcycle"} for m in modes)

        for via_ni in via_candidates:
            inc_set = set(nodes[via_ni].incident_edges)
            f_edges = [ei for ei in from_candidates if ei in inc_set]
            t_edges = [ei for ei in to_candidates if ei in inc_set]
            for fei in f_edges:
                fe = edges[fei]
                if when_heading == "forward":
                    from_bwd = False
                    if fe.to_node != via_ni:
                        continue
                elif when_heading == "backward":
                    from_bwd = True
                    if fe.from_node != via_ni:
                        continue
                else:
                    from_bwd = fe.from_node == via_ni

                for tei in t_edges:
                    te = edges[tei]
                    if final_heading == "forward":
                        to_bwd = False
                        if te.from_node != via_ni:
                            continue
                    elif final_heading == "backward":
                        to_bwd = True
                        if te.to_node != via_ni:
                            continue
                    else:
                        to_bwd = te.to_node == via_ni

                    key = (via_ni, fei, tei, from_bwd, to_bwd)
                    if key in seen:
                        continue
                    seen.add(key)
                    turns.append(
                        GraphTurnRestriction(
                            via_node=via_ni,
                            from_edge=fei,
                            to_edge=tei,
                            is_prohibited=True,
                            from_backward=from_bwd,
                            to_backward=to_bwd,
                            motor_vehicle_only=motor_only,
                        )
                    )
    return turns


def _clip_segment_to_grid(
    p0: tuple[float, float],
    p1: tuple[float, float],
    tile_size_m: float,
) -> list[tuple[tuple[float, float], tuple[float, float], tuple[int, int]]]:
    """Recorta segmento (p0->p1) exatamente nas linhas de grade tx*tile_size e tz*tile_size."""
    x0, z0 = p0
    x1, z1 = p1
    dx = x1 - x0
    dz = z1 - z0

    ts: list[float] = [0.0, 1.0]
    x_hits: dict[float, float] = {}
    z_hits: dict[float, float] = {}

    if abs(dx) > 1e-9:
        k_lo = int(math.floor(min(x0, x1) / tile_size_m))
        k_hi = int(math.ceil(max(x0, x1) / tile_size_m))
        for k in range(k_lo, k_hi + 1):
            gx = k * tile_size_m
            t = (gx - x0) / dx
            if 1e-9 < t < 1.0 - 1e-9:
                ts.append(t)
                x_hits[t] = gx

    if abs(dz) > 1e-9:
        m_lo = int(math.floor(min(z0, z1) / tile_size_m))
        m_hi = int(math.ceil(max(z0, z1) / tile_size_m))
        for m in range(m_lo, m_hi + 1):
            gz = m * tile_size_m
            t = (gz - z0) / dz
            if 1e-9 < t < 1.0 - 1e-9:
                ts.append(t)
                z_hits[t] = gz

    ts.sort()
    uniq_t: list[float] = []
    for t in ts:
        if not uniq_t or abs(t - uniq_t[-1]) > 1e-8:
            uniq_t.append(t)

    def eval_pt(t_val: float) -> tuple[float, float]:
        if t_val <= 1e-9:
            px, pz = x0, z0
        elif t_val >= 1.0 - 1e-9:
            px, pz = x1, z1
        else:
            px = x_hits.get(t_val, x0 + dx * t_val)
            pz = z_hits.get(t_val, z0 + dz * t_val)
        # Snap exato para multiplo de tile_size se estiver a <1e-5 m
        kx = round(px / tile_size_m) * tile_size_m
        if abs(px - kx) < 1e-5:
            px = kx
        kz = round(pz / tile_size_m) * tile_size_m
        if abs(pz - kz) < 1e-5:
            pz = kz
        return (px, pz)

    pieces: list[tuple[tuple[float, float], tuple[float, float], tuple[int, int]]] = []
    for i in range(len(uniq_t) - 1):
        a = eval_pt(uniq_t[i])
        b = eval_pt(uniq_t[i + 1])
        if math.hypot(b[0] - a[0], b[1] - a[1]) < 1e-5:
            continue
        mx = 0.5 * (a[0] + b[0])
        mz = 0.5 * (a[1] + b[1])
        tx = int(math.floor((mx + 1e-7) / tile_size_m)) if abs(mx - round(mx / tile_size_m) * tile_size_m) < 1e-6 else int(math.floor(mx / tile_size_m))
        tz = int(math.floor((mz + 1e-7) / tile_size_m)) if abs(mz - round(mz / tile_size_m) * tile_size_m) < 1e-6 else int(math.floor(mz / tile_size_m))
        pieces.append((a, b, (tx, tz)))
    return pieces


def _is_on_tile_grid(pt: tuple[float, float], tile_size_m: float, tol: float = 1e-4) -> bool:
    return (
        abs(pt[0] - round(pt[0] / tile_size_m) * tile_size_m) < tol
        or abs(pt[1] - round(pt[1] / tile_size_m) * tile_size_m) < tol
    )


def slice_road_graph_by_tile(
    road_out: RoadNetworkOutput,
    tile_size_m: float = 500.0,
) -> dict[tuple[int, int], TileRoadGraph]:
    """Recorta GlobalRoadGraph em TileRoadGraphs por tile de 500m com nos tile_border deterministicos."""
    g = road_out.global_graph
    if not g.edges and not g.nodes:
        road_out.tile_graphs = {}
        return {}

    tile_nodes: dict[tuple[int, int], list[TileRoadNode]] = {}
    tile_node_lookup: dict[tuple[int, int], dict[tuple[Any, ...], int]] = {}
    tile_edges: dict[tuple[int, int], list[TileRoadEdge]] = {}
    tile_turns: dict[tuple[int, int], list[TileTurnRestriction]] = {}
    tile_cws: dict[tuple[int, int], list[TileCrosswalk]] = {}
    tile_parked: dict[tuple[int, int], list[TileParkedSlot]] = {}
    tile_lights: dict[tuple[int, int], list[TileTrafficLight]] = {}

    # Mapas globais -> locais por tile para remapeamento de restricoes e mobiliario
    global_node_to_tile_node: dict[tuple[int, int], dict[int, int]] = {}
    global_edge_to_tile_edges: dict[tuple[int, int], dict[int, list[int]]] = {}

    def get_or_add_node(
        tkey: tuple[int, int],
        pt_m: tuple[float, float],
        global_ni: int | None,
    ) -> int:
        x_s = pt_m[0] * STUDS_PER_METER
        z_s = pt_m[1] * STUDS_PER_METER
        on_grid = _is_on_tile_grid(pt_m, tile_size_m)
        is_global_border = (global_ni is not None and g.nodes[global_ni].is_border)
        is_border = on_grid or is_global_border

        if is_border:
            qx = int(round(x_s * 20.0))
            qz = int(round(z_s * 20.0))
            nkey: tuple[Any, ...] = ("b", qx, qz)
        else:
            assert global_ni is not None
            nkey = ("g", global_ni)

        lkp = tile_node_lookup.setdefault(tkey, {})
        existing = lkp.get(nkey)
        if existing is not None:
            if global_ni is not None:
                global_node_to_tile_node.setdefault(tkey, {})[global_ni] = existing
            return existing

        nd_list = tile_nodes.setdefault(tkey, [])
        idx = len(nd_list)
        if is_border:
            nid = border_node_id(x_s, z_s)
            ctype = NODE_CONTROL_TILE_BORDER
        else:
            assert global_ni is not None
            nid = g.nodes[global_ni].id
            ctype = g.nodes[global_ni].control_type
        nd_list.append(TileRoadNode(id=nid, x_studs=x_s, z_studs=z_s, control_type=ctype))
        lkp[nkey] = idx
        if global_ni is not None:
            global_node_to_tile_node.setdefault(tkey, {})[global_ni] = idx
        return idx

    # 1) Recorta cada aresta pela grade de tiles
    for gei, ge in enumerate(g.edges):
        if len(ge.points_m) < 2:
            continue
        clipped_pieces: list[tuple[tuple[float, float], tuple[float, float], tuple[int, int]]] = []
        for i in range(len(ge.points_m) - 1):
            clipped_pieces.extend(_clip_segment_to_grid(ge.points_m[i], ge.points_m[i + 1], tile_size_m))
        if not clipped_pieces:
            continue

        # Agrupa trechos contiguos no mesmo tile
        runs: list[tuple[tuple[int, int], list[tuple[float, float]], int | None, int | None]] = []
        for p_idx, (pa, pb, tkey) in enumerate(clipped_pieces):
            is_first = (p_idx == 0)
            is_last = (p_idx == len(clipped_pieces) - 1)
            if runs and runs[-1][0] == tkey and math.hypot(runs[-1][1][-1][0] - pa[0], runs[-1][1][-1][1] - pa[1]) < 1e-4:
                runs[-1][1].append(pb)
                if is_last:
                    runs[-1] = (tkey, runs[-1][1], runs[-1][2], ge.to_node)
            else:
                runs.append((
                    tkey,
                    [pa, pb],
                    ge.from_node if is_first else None,
                    ge.to_node if is_last else None,
                ))

        for run_idx, (tkey, pts_m, g_from, g_to) in enumerate(runs):
            u_local = get_or_add_node(tkey, pts_m[0], g_from)
            v_local = get_or_add_node(tkey, pts_m[-1], g_to)
            elist = tile_edges.setdefault(tkey, [])
            e_local = len(elist)
            pts_studs = [(px * STUDS_PER_METER, pz * STUDS_PER_METER) for px, pz in pts_m]
            sub_id = ge.id if len(runs) == 1 else stable_id_from_str(f"{ge.id}:{run_idx}:{tkey[0]}_{tkey[1]}")
            elist.append(
                TileRoadEdge(
                    id=sub_id,
                    from_node=u_local,
                    to_node=v_local,
                    points_studs=pts_studs,
                    rclass=ge.rclass_id,
                    is_oneway=ge.is_oneway,
                    oneway_backward=ge.oneway_backward,
                    lanes_forward=ge.lanes_forward,
                    lanes_backward=ge.lanes_backward,
                    lane_width_m=ge.lane_width_m,
                    speed_limit_kmh=ge.speed_limit_kmh,
                    traffic_density=ge.traffic_density,
                    allows_parking=ge.allows_parking,
                    is_bridge=ge.is_bridge,
                    is_roundabout=ge.is_roundabout,
                    is_link=ge.is_link,
                    is_unpaved=ge.is_unpaved,
                    has_sidewalk=ge.has_sidewalk,
                )
            )
            global_edge_to_tile_edges.setdefault(tkey, {}).setdefault(gei, []).append(e_local)
            nd_u = tile_nodes[tkey][u_local]
            nd_v = tile_nodes[tkey][v_local]
            if e_local not in nd_u.connected_edges:
                nd_u.connected_edges.append(e_local)
            if e_local not in nd_v.connected_edges:
                nd_v.connected_edges.append(e_local)

    def pick_local_edge(tkey: tuple[int, int], global_ei: int, x_s: float, z_s: float, near_node: int | None = None) -> int:
        cands = global_edge_to_tile_edges.get(tkey, {}).get(global_ei)
        if not cands:
            return INVALID_INDEX
        if len(cands) == 1:
            return cands[0]
        elist = tile_edges[tkey]
        if near_node is not None and near_node != INVALID_INDEX:
            for cei in cands:
                ce = elist[cei]
                if ce.from_node == near_node or ce.to_node == near_node:
                    return cei
        best_ei = cands[0]
        best_d2 = float("inf")
        for cei in cands:
            for px, pz in elist[cei].points_studs:
                d2 = (px - x_s) ** 2 + (pz - z_s) ** 2
                if d2 < best_d2:
                    best_d2 = d2
                    best_ei = cei
        return best_ei

    # 2) Restricoes de conversao
    for tr in g.turn_restrictions:
        for tkey, nmap in global_node_to_tile_node.items():
            via_local = nmap.get(tr.via_node)
            if via_local is None:
                continue
            fe_local = pick_local_edge(tkey, tr.from_edge, 0.0, 0.0, near_node=via_local)
            te_local = pick_local_edge(tkey, tr.to_edge, 0.0, 0.0, near_node=via_local)
            if fe_local == INVALID_INDEX or te_local == INVALID_INDEX:
                continue
            tile_turns.setdefault(tkey, []).append(
                TileTurnRestriction(
                    via_node=via_local,
                    from_edge=fe_local,
                    to_edge=te_local,
                    is_prohibited=tr.is_prohibited,
                    from_backward=tr.from_backward,
                    to_backward=tr.to_backward,
                    motor_vehicle_only=tr.motor_vehicle_only,
                )
            )

    # 3) Faixas de pedestres
    for cw in g.crosswalks:
        tkey = (int(math.floor(cw.x_m / tile_size_m)), int(math.floor(cw.z_m / tile_size_m)))
        if tkey not in tile_edges:
            continue
        x_s, z_s = cw.x_m * STUDS_PER_METER, cw.z_m * STUDS_PER_METER
        n_local = global_node_to_tile_node.get(tkey, {}).get(cw.node_idx, INVALID_INDEX)
        e_local = pick_local_edge(tkey, cw.edge_idx, x_s, z_s, near_node=n_local)
        tile_cws.setdefault(tkey, []).append(
            TileCrosswalk(
                x_studs=x_s,
                z_studs=z_s,
                yaw_rad=cw.yaw_rad,
                width_m=cw.width_m,
                node_index=n_local,
                edge_index=e_local,
                has_stop_line=cw.has_stop_line,
                has_zebra=cw.has_zebra,
            )
        )

    # 4) Vagas estacionadas (respeita teto por tile)
    for pk in g.parked_slots:
        tkey = (int(math.floor(pk.x_m / tile_size_m)), int(math.floor(pk.z_m / tile_size_m)))
        if tkey not in tile_edges:
            continue
        plist = tile_parked.setdefault(tkey, [])
        if len(plist) >= MAX_PARKED_SLOTS_PER_TILE:
            continue
        x_s, z_s = pk.x_m * STUDS_PER_METER, pk.z_m * STUDS_PER_METER
        e_local = pick_local_edge(tkey, pk.edge_idx, x_s, z_s)
        plist.append(
            TileParkedSlot(
                x_studs=x_s,
                z_studs=z_s,
                yaw_rad=pk.yaw_rad,
                edge_index=e_local,
                side_left=pk.side_left,
                is_parallel=pk.is_parallel,
            )
        )

    # 5) Semaforos (respeita teto por tile)
    for tl in g.traffic_lights:
        tkey = (int(math.floor(tl.x_m / tile_size_m)), int(math.floor(tl.z_m / tile_size_m)))
        if tkey not in tile_edges:
            continue
        llist = tile_lights.setdefault(tkey, [])
        if len(llist) >= MAX_TRAFFIC_LIGHTS_PER_TILE:
            continue
        x_s, z_s = tl.x_m * STUDS_PER_METER, tl.z_m * STUDS_PER_METER
        n_local = global_node_to_tile_node.get(tkey, {}).get(tl.node_idx, INVALID_INDEX)
        e_local = pick_local_edge(tkey, tl.edge_idx, x_s, z_s, near_node=n_local)
        llist.append(
            TileTrafficLight(
                x_studs=x_s,
                z_studs=z_s,
                yaw_rad=tl.yaw_rad,
                is_cantilever=tl.is_cantilever,
                node_index=n_local,
                edge_index=e_local,
            )
        )

    all_tkeys = sorted(set(tile_nodes.keys()) | set(tile_edges.keys()))
    out: dict[tuple[int, int], TileRoadGraph] = {}
    for tkey in all_tkeys:
        out[tkey] = TileRoadGraph(
            nodes=tile_nodes.get(tkey, []),
            edges=tile_edges.get(tkey, []),
            turn_restrictions=tile_turns.get(tkey, []),
            crosswalks=tile_cws.get(tkey, []),
            parked_slots=tile_parked.get(tkey, []),
            traffic_lights=tile_lights.get(tkey, []),
        )
    road_out.tile_graphs = out
    return out


def build_roads(
    road_records: list[dict[str, Any]],
    boundary_xz: BaseGeometry,
    campus_data: dict[str, Any],
    tile_size_m: float = 500.0,
) -> RoadNetworkOutput:
    """Conflaciona ruas calibradas com o campus, constroi grafo viario topologico e gera Parts."""
    campus_poly = Polygon(campus_data["perimeter"]).buffer(1.2, join_style="mitre")

    anchors: list[tuple[LineString, float, str]] = []
    anchor_carriages = []
    anchor_corridors = []
    anchor_raw_meta: list[dict[str, Any]] = []
    for st in campus_data.get("streets", []):
        pts = st.get("points") or []
        if len(pts) < 2:
            continue
        ln = LineString(pts)
        w = float(st.get("width", 7.5))
        name = str(st.get("name") or "")
        key = normalize_street_name(name)
        anchors.append((ln, w, key))
        anchor_carriages.append(ln.buffer(w * 0.5 + 0.6, cap_style="flat", join_style="round"))
        anchor_corridors.append(ln.buffer(w * 0.5 + 2.8, cap_style="flat", join_style="round"))
        anchor_raw_meta.append(
            {
                "name": name,
                "key": key,
                "width": w,
                "matches": [],
            }
        )

    anchor_carriage_union = unary_union(anchor_carriages) if anchor_carriages else Polygon()
    anchor_corridor_union = unary_union(anchor_corridors) if anchor_corridors else Polygon()

    driveway_geoms = [
        LineString(d["points"]).buffer(float(d.get("width", 6.0)) * 0.5 + 0.5, cap_style="flat")
        for d in campus_data.get("driveways", [])
        if len(d.get("points", [])) >= 2
    ]
    parking_geoms = [
        Polygon(pk["polygon"]).buffer(0.5)
        for pk in campus_data.get("parking_lots", [])
        if len(pk.get("polygon", [])) >= 3
    ]
    extra_campus = [*driveway_geoms, *parking_geoms]
    protected_campus = unary_union([campus_poly, *extra_campus]) if extra_campus else campus_poly

    border_buf = boundary_xz.buffer(30.0)
    shapely.prepare(border_buf)
    shapely.prepare(boundary_xz)
    protected_campus_inner = protected_campus.buffer(-0.2)
    protected_campus_park = protected_campus.buffer(1.0)
    protected_campus_sig = protected_campus.buffer(1.5)
    shapely.prepare(protected_campus)
    shapely.prepare(protected_campus_inner)
    shapely.prepare(protected_campus_park)
    shapely.prepare(protected_campus_sig)
    city_border_guard = boundary_xz.boundary.buffer(0.05)
    shapely.prepare(city_border_guard)
    unclipped_road_clearances: list[BaseGeometry] = []

    stats = {
        "raw_roads": 0,
        "dropped_tunnel_or_foot": 0,
        "dropped_duplicate_anchor": 0,
        "snapped_to_anchor": 0,
        "segments": 0,
        "junction_nodes": 0,
        "sidewalk_parts": 0,
        "lane_stripes": 0,
        "crosswalk_bars": 0,
        "graph_nodes": 0,
        "graph_edges": 0,
        "graph_turn_restrictions": 0,
        "graph_crosswalks": 0,
        "graph_parked_slots": 0,
        "graph_traffic_lights": 0,
        "tile_border_nodes": 0,
    }

    # Passo 1: filtrar, recortar pelo limite/campus e conflacionar com ancoras
    line_candidates: list[_LineCandidate] = []
    raw_prohibited_all: list[tuple[str, dict[str, Any]]] = []
    connector_usage: dict[str, int] = {}

    for rec in road_records:
        for c in rec.get("connectors") or ():
            cid = c.get("connector_id")
            if cid:
                connector_usage[cid] = connector_usage.get(cid, 0) + 1

    for rec_idx, rec in enumerate(road_records):
        stats["raw_roads"] += 1
        rclass = str(rec.get("class") or "unclassified")
        if rec.get("is_tunnel") or rclass in EXCLUDED_ROAD_CLASSES:
            stats["dropped_tunnel_or_foot"] += 1
            continue

        geom = rec["geom"]
        w = rec.get("width")
        if w is None or w < 3.5 or w > 22.0:
            w = DEFAULT_WIDTHS_M.get(rclass, 7.0)
        else:
            w = float(w)

        surface = (rec.get("surface") or "").lower()
        is_unpaved = rclass == "track" or surface in UNPAVED_SURFACES
        is_bridge = bool(rec.get("is_bridge", False))
        is_link = bool(rec.get("is_link", False)) or rclass.endswith("_link")
        is_roundabout = bool(rec.get("is_roundabout", False)) or (rclass == "roundabout")
        is_oneway = bool(rec.get("is_oneway", False)) or is_roundabout
        oneway_dir = rec.get("oneway_direction")
        if is_roundabout and not oneway_dir:
            oneway_dir = "forward"
        oneway_backward = bool(is_oneway and oneway_dir == "backward")

        has_sidewalk = (not is_unpaved) and (not is_link) and (rclass not in NO_SIDEWALK_CLASSES)
        has_centerline = (not is_unpaved) and (rclass in CENTERLINE_CLASSES)

        lf, lb, lw, allows_parking = _resolve_lanes_and_parking(
            rec=rec,
            rclass=rclass,
            width_m=w,
            is_oneway=is_oneway,
            oneway_dir=oneway_dir,
            is_link=is_link,
            is_bridge=is_bridge,
            is_roundabout=is_roundabout,
            is_unpaved=is_unpaved,
        )
        speed_kmh = _resolve_speed_limit_kmh(rec, rclass, is_link)
        traffic_density = _resolve_traffic_density(rec, rclass, is_link)

        src_id = str(rec.get("id") or f"rec_{rec_idx}")
        for pt in rec.get("prohibited_transitions") or ():
            raw_prohibited_all.append((src_id, pt))

        if border_buf.intersects(geom):
            unclipped_road_clearances.append(
                geom.buffer(w * 0.5 + (2.4 if has_sidewalk else 0.7), cap_style="round", join_style="round")
            )

        clipped = geom.intersection(boundary_xz)
        if clipped.is_empty:
            continue
        clipped = clipped.difference(protected_campus)
        if clipped.is_empty:
            continue

        # Conectores no espaco local calibrado do registro original
        rec_conns: list[tuple[str, float, float]] = []
        if geom.geom_type == "LineString" and geom.length > 0.1:
            for c in rec.get("connectors") or ():
                cid = c.get("connector_id")
                at = c.get("at")
                if cid and isinstance(at, (int, float)):
                    cp = geom.interpolate(max(0.0, min(1.0, float(at))), normalized=True)
                    rec_conns.append((str(cid), float(cp.x), float(cp.y)))

        for ln in _extract_linestrings(clipped):
            matched_anc = _match_anchor_index(ln, anchors)
            if matched_anc is not None:
                stats["dropped_duplicate_anchor"] += 1
                anchor_raw_meta[matched_anc]["matches"].append((rec, ln, w, rclass, is_oneway, oneway_dir, speed_kmh))
                continue

            rem = ln.difference(anchor_carriage_union)
            for sub in _extract_linestrings(rem):
                coords = list(sub.coords)
                if len(coords) < 2:
                    continue
                for end_idx in (0, -1):
                    end_pt = Point(coords[end_idx])
                    # Nao desloca pontas ja assentadas na fronteira municipal
                    if city_border_guard.intersects(end_pt):
                        continue
                    best_anc = min(anchors, key=lambda a: a[0].distance(end_pt), default=None)
                    if best_anc is not None:
                        anc_ln, _, _ = best_anc
                        dist = anc_ln.distance(end_pt)
                        if 0.05 < dist <= 13.5:
                            target = nearest_points(end_pt, anc_ln)[1]
                            if not protected_campus_inner.contains(target):
                                coords[end_idx] = (float(target.x), float(target.y))
                                stats["snapped_to_anchor"] += 1
                clean_ln = LineString(coords).simplify(0.25, preserve_topology=True)
                if clean_ln.length >= 1.2:
                    line_candidates.append(
                        _LineCandidate(
                            geom=clean_ln,
                            source_id=src_id,
                            rclass=rclass,
                            width_m=w,
                            is_oneway=is_oneway,
                            oneway_backward=oneway_backward,
                            lanes_forward=lf,
                            lanes_backward=lb,
                            lane_width_m=lw,
                            speed_limit_kmh=speed_kmh,
                            traffic_density=traffic_density,
                            allows_parking=allows_parking,
                            is_bridge=is_bridge,
                            is_roundabout=is_roundabout,
                            is_link=is_link,
                            is_unpaved=is_unpaved,
                            has_sidewalk=has_sidewalk,
                            has_centerline=has_centerline,
                            is_anchor=False,
                            connectors=rec_conns,
                        )
                    )

    # Passo 1b: inclui as ruas-ancora do campus no grafo topologico (sem duplicar Parts visuais)
    for anc_idx, (anc_ln, anc_w, anc_key) in enumerate(anchors):
        clipped_anc = anc_ln.intersection(boundary_xz)
        if clipped_anc.is_empty:
            continue
        meta_matches = anchor_raw_meta[anc_idx]["matches"]
        if meta_matches:
            # Herda classe, mao unica e velocidade do Overture correspondente
            best_rec, best_ov_ln, _, rclass, is_oneway, oneway_dir, speed_kmh = max(
                meta_matches, key=lambda m: m[1].length
            )
            ov_coords = list(best_ov_ln.coords)
            ov_dx = ov_coords[-1][0] - ov_coords[0][0]
            ov_dz = ov_coords[-1][1] - ov_coords[0][1]
            anc_coords = list(anc_ln.coords)
            anc_dx = anc_coords[-1][0] - anc_coords[0][0]
            anc_dz = anc_coords[-1][1] - anc_coords[0][1]
            dot = ov_dx * anc_dx + ov_dz * anc_dz
            if is_oneway and oneway_dir == "backward":
                dot = -dot
            reverse_anc = is_oneway and (dot < 0)
            eff_oneway_dir = "forward" if is_oneway else None
        else:
            rclass = "tertiary" if ("copacabana" in anc_key or "rodrigues" in anc_key) else "residential"
            is_oneway = False
            reverse_anc = False
            eff_oneway_dir = None
            speed_kmh = BRAZIL_SPEED_LIMITS_KMH.get(rclass, 30)

        lf, lb, lw, _ = _resolve_lanes_and_parking(
            rec={},
            rclass=rclass,
            width_m=anc_w,
            is_oneway=is_oneway,
            oneway_dir=eff_oneway_dir,
            is_link=False,
            is_bridge=False,
            is_roundabout=False,
            is_unpaved=False,
        )
        traffic_density = TRAFFIC_DENSITY_BY_RCLASS.get(rclass, 55)
        for sub_anc in _extract_linestrings(clipped_anc):
            coords = list(sub_anc.coords)
            if reverse_anc:
                coords.reverse()
            line_candidates.append(
                _LineCandidate(
                    geom=LineString(coords),
                    source_id=f"anchor_{anc_idx}_{anc_key}",
                    rclass=rclass,
                    width_m=anc_w,
                    is_oneway=is_oneway,
                    oneway_backward=False,
                    lanes_forward=lf,
                    lanes_backward=lb,
                    lane_width_m=lw,
                    speed_limit_kmh=speed_kmh,
                    traffic_density=traffic_density,
                    allows_parking=False,  # campus anchor streets nao geram vagas externas
                    is_bridge=False,
                    is_roundabout=False,
                    is_link=False,
                    is_unpaved=False,
                    has_sidewalk=True,
                    has_centerline=(rclass in CENTERLINE_CLASSES),
                    is_anchor=True,
                    connectors=[],
                )
            )

    # Passo 2: noding topologico (intersecoes geometricas + conectores compartilhados do Overture)
    noded_lines: list[tuple[LineString, _LineCandidate, dict[tuple[int, int], set[str]], set[int]]] = []
    if line_candidates:
        geoms_list = [c.geom for c in line_candidates]
        tree = STRtree(geoms_list)

        for idx, cand in enumerate(line_candidates):
            ln = cand.geom
            split_pts: list[tuple[float, float, str | None, bool]] = [
                (float(c[0]), float(c[1]), None, False) for c in ln.coords
            ]

            # Conectores Overture compartilhados ao longo da linha
            for cid, cx, cz in cand.connectors:
                if connector_usage.get(cid, 0) >= 2:
                    pt_c = Point(cx, cz)
                    if ln.distance(pt_c) <= 0.75:
                        proj_pt = ln.interpolate(ln.project(pt_c))
                        split_pts.append((float(proj_pt.x), float(proj_pt.y), cid, True))

            # Intersecoes geometricas com demais vias (inclusive ancoras)
            for j in tree.query(ln):
                if j == idx:
                    continue
                inter = ln.intersection(geoms_list[j])
                if inter.is_empty:
                    continue
                if inter.geom_type == "Point":
                    split_pts.append((float(inter.x), float(inter.y), None, True))
                elif inter.geom_type == "MultiPoint":
                    for g in inter.geoms:
                        split_pts.append((float(g.x), float(g.y), None, True))
                elif inter.geom_type in {"LineString", "MultiLineString", "GeometryCollection"}:
                    for sub_g in _extract_linestrings(inter):
                        c0 = sub_g.coords[0]
                        c1 = sub_g.coords[-1]
                        split_pts.append((float(c0[0]), float(c0[1]), None, True))
                        split_pts.append((float(c1[0]), float(c1[1]), None, True))

            # Ordena ao longo de ln preservando exatamente pontas na fronteira municipal
            uniq_d: list[tuple[float, tuple[float, float], str | None, bool, bool]] = []
            for px, pz, cid, is_topo in split_pts:
                pt_obj = Point(px, pz)
                on_city_border = city_border_guard.intersects(pt_obj)
                d = ln.project(pt_obj)
                matched = False
                for k_idx, (ed, ep, ecid, etopo, eborder) in enumerate(uniq_d):
                    if abs(d - ed) < 0.4:
                        # Prefere manter ponto exato da fronteira municipal ou flag topologica/cid
                        new_pt = (px, pz) if (on_city_border and not eborder) else ep
                        uniq_d[k_idx] = (
                            ed,
                            new_pt,
                            ecid or cid,
                            etopo or is_topo,
                            eborder or on_city_border,
                        )
                        matched = True
                        break
                if not matched:
                    uniq_d.append((d, (px, pz), cid, is_topo, on_city_border))

            uniq_d.sort(key=lambda item: item[0])
            if len(uniq_d) < 2:
                continue

            pts_clean = [item[1] for item in uniq_d]
            pt_conns: dict[tuple[int, int], set[str]] = {}
            topo_indices: set[int] = {0, len(pts_clean) - 1}
            for k_idx, (_, pt_xy, cid, is_topo, is_b) in enumerate(uniq_d):
                if is_topo or is_b:
                    topo_indices.add(k_idx)
                if cid:
                    pt_conns.setdefault(_snap_key(pt_xy), set()).add(cid)

            noded_lines.append((LineString(pts_clean), cand, pt_conns, topo_indices))

    # Passo 2b: consolidar nos e posicoes exatas (fronteiras municipais nunca se movem)
    node_accum: dict[tuple[int, int], list[tuple[float, float, bool]]] = {}
    key_counts: dict[tuple[int, int], int] = {}
    key_connectors: dict[tuple[int, int], set[str]] = {}

    for ln, cand, pt_conns, topo_indices in noded_lines:
        coords = list(ln.coords)
        for ci, c in enumerate(coords):
            pt_xy = (float(c[0]), float(c[1]))
            k = _snap_key(pt_xy)
            on_b = city_border_guard.intersects(Point(pt_xy))
            node_accum.setdefault(k, []).append((pt_xy[0], pt_xy[1], on_b))
            if ci in (0, len(coords) - 1) or ci in topo_indices:
                key_counts[k] = key_counts.get(k, 0) + 1
        for k, cids in pt_conns.items():
            key_connectors.setdefault(k, set()).update(cids)

    snapped_pos: dict[tuple[int, int], tuple[float, float]] = {}
    is_border_key: dict[tuple[int, int], bool] = {}
    for k, pts in node_accum.items():
        b_pts = [(x, z) for x, z, b in pts if b]
        if b_pts:
            # Preserva coordenada exata na divisa municipal para costura entre cidades
            snapped_pos[k] = b_pts[0]
            is_border_key[k] = True
        else:
            snapped_pos[k] = (
                sum(x for x, _, _ in pts) / len(pts),
                sum(z for _, z, _ in pts) / len(pts),
            )
            is_border_key[k] = False

    # Passo 2c: extrai arestas topologicas entre nos (grau != 2 ou ponta ou divisa) e suaviza polilinhas
    graph_nodes: list[GraphNode] = []
    key_to_gnode: dict[tuple[int, int], int] = {}
    graph_edges: list[GraphEdge] = []

    def ensure_gnode(k: tuple[int, int]) -> int:
        existing = key_to_gnode.get(k)
        if existing is not None:
            return existing
        nx, nz = snapped_pos[k]
        is_b = is_border_key[k]
        if is_b:
            nid = border_node_id(nx * STUDS_PER_METER, nz * STUDS_PER_METER)
        else:
            nid = stable_id_from_str(f"node:{int(round(nx * 20.0))}:{int(round(nz * 20.0))}")
        ni = len(graph_nodes)
        graph_nodes.append(
            GraphNode(
                id=nid,
                x_m=nx,
                z_m=nz,
                is_border=is_b,
                control_type=NODE_CONTROL_TILE_BORDER if is_b else NODE_CONTROL_UNCONTROLLED,
                connector_ids=set(key_connectors.get(k, set())),
            )
        )
        key_to_gnode[k] = ni
        return ni

    kept_lines: list[LineString] = []
    carriage_polys: list[BaseGeometry] = []
    sidewalk_polys: list[BaseGeometry] = []
    kept_edges: list[RoadSegment] = []
    node_widths: dict[tuple[int, int], list[tuple[float, bool]]] = {}

    for line_idx, (ln, cand, _, topo_indices) in enumerate(noded_lines):
        raw_coords = [snapped_pos[_snap_key((c[0], c[1]))] for c in ln.coords]
        raw_keys = [_snap_key((c[0], c[1])) for c in ln.coords]
        if len(raw_coords) < 2:
            continue

        # Quebra nos pontos que sao nos topologicos (pontas, intersecoes >=2 linhas, fronteira)
        split_at = [0]
        for ci in range(1, len(raw_coords) - 1):
            k = raw_keys[ci]
            if k == raw_keys[split_at[-1]]:
                continue
            if key_counts.get(k, 0) >= 2 or is_border_key.get(k, False) or ci in topo_indices:
                split_at.append(ci)
        if split_at[-1] != len(raw_coords) - 1:
            split_at.append(len(raw_coords) - 1)

        all_smoothed_coords: list[tuple[float, float]] = []
        for si in range(len(split_at) - 1):
            a_i = split_at[si]
            b_i = split_at[si + 1]
            sub_pts = raw_coords[a_i : b_i + 1]
            sub_pts = _smooth_and_clean_polyline(
                sub_pts,
                allow_smooth=(not cand.is_bridge and not cand.is_anchor),
                min_seg_m=MIN_MICRO_SEG_M,
            )
            if len(sub_pts) < 2:
                continue
            if _polyline_length(sub_pts) < 0.4:
                continue

            u_ni = ensure_gnode(raw_keys[a_i])
            v_ni = ensure_gnode(raw_keys[b_i])
            if u_ni == v_ni and _polyline_length(sub_pts) < 3.0:
                continue

            gei = len(graph_edges)
            eid = stable_id_from_str(f"{cand.source_id}:{line_idx}:{si}")
            graph_edges.append(
                GraphEdge(
                    id=eid,
                    source_id=cand.source_id,
                    from_node=u_ni,
                    to_node=v_ni,
                    points_m=list(sub_pts),
                    rclass=cand.rclass,
                    rclass_id=rclass_to_id(cand.rclass),
                    width_m=cand.width_m,
                    is_oneway=cand.is_oneway,
                    oneway_backward=cand.oneway_backward,
                    lanes_forward=cand.lanes_forward,
                    lanes_backward=cand.lanes_backward,
                    lane_width_m=cand.lane_width_m,
                    speed_limit_kmh=cand.speed_limit_kmh,
                    traffic_density=cand.traffic_density,
                    allows_parking=cand.allows_parking,
                    is_bridge=cand.is_bridge,
                    is_roundabout=cand.is_roundabout,
                    is_link=cand.is_link,
                    is_unpaved=cand.is_unpaved,
                    has_sidewalk=cand.has_sidewalk,
                    has_centerline=cand.has_centerline,
                    is_anchor=cand.is_anchor,
                )
            )
            graph_nodes[u_ni].incident_edges.append(gei)
            if v_ni != u_ni:
                graph_nodes[v_ni].incident_edges.append(gei)

            if not all_smoothed_coords:
                all_smoothed_coords.extend(sub_pts)
            else:
                all_smoothed_coords.extend(sub_pts[1:])

        if not cand.is_anchor and len(all_smoothed_coords) >= 2:
            kept_lines.append(LineString(all_smoothed_coords))
            carriage_polys.append(
                LineString(all_smoothed_coords).buffer(cand.width_m * 0.5, cap_style="round", join_style="round")
            )
            if cand.has_sidewalk:
                sidewalk_polys.append(
                    LineString(all_smoothed_coords).buffer(cand.width_m * 0.5 + 2.0, cap_style="flat", join_style="round")
                )

    # Passo 2d: colapsa micro-arestas (<1.5m) entre nos interiores mantendo topologia intacta
    _collapse_micro_edges(graph_nodes, graph_edges, min_len_m=MIN_MICRO_SEG_M)

    # Atualiza node_widths e kept_edges (segmentos visuais divididos na grade de 500m e em <=110m)
    for ge in graph_edges:
        if ge.is_anchor:
            continue
        pts = ge.points_m
        for i in range(len(pts) - 1):
            for pa, pb, _ in _clip_segment_to_grid(pts[i], pts[i + 1], tile_size_m):
                if math.hypot(pb[0] - pa[0], pb[1] - pa[1]) < 0.8:
                    continue
                node_widths.setdefault(_snap_key(pa), []).append((ge.width_m, ge.is_unpaved))
                node_widths.setdefault(_snap_key(pb), []).append((ge.width_m, ge.is_unpaved))
                snapped_pos.setdefault(_snap_key(pa), pa)
                snapped_pos.setdefault(_snap_key(pb), pb)
                for seg_a, seg_b in _split_long_segment(pa, pb, max_len_m=110.0):
                    kept_edges.append(
                        RoadSegment(
                            p0=seg_a,
                            p1=seg_b,
                            width_m=ge.width_m,
                            rclass=ge.rclass,
                            is_unpaved=ge.is_unpaved,
                            has_sidewalk=ge.has_sidewalk,
                            has_centerline=ge.has_centerline,
                        )
                    )

    all_carriage_items = [*carriage_polys, *anchor_carriages, protected_campus]
    carriage_tree = STRtree(all_carriage_items) if all_carriage_items else None
    all_clearance_geoms = [
        g.buffer(0.25)
        for g in [*all_carriage_items, *sidewalk_polys, *anchor_corridors, *unclipped_road_clearances]
        if not g.is_empty
    ]

    parts: list[TilePart] = []

    # Passo 3: emitir Parts de pista, faixas e calcadas
    for seg in kept_edges:
        stats["segments"] += 1
        cx, cz, length, yaw = _segment_center_yaw(seg.p0, seg.p1)
        mat = MAT_SLATE if seg.is_unpaved else MAT_ASPHALT
        rgb = (138, 112, 84) if seg.is_unpaved else (63, 65, 68)
        py_studs = 0.075 if seg.is_unpaved else 0.08
        parts.append(
            TilePart(
                part_type=PART_BLOCK,
                material=mat,
                category=CAT_ROADS,
                flags=FLAG_COLLIDE | FLAG_SHADOW | FLAG_CAN_QUERY,
                r=rgb[0],
                g=rgb[1],
                b=rgb[2],
                px_studs=cx * STUDS_PER_METER,
                py_studs=py_studs,
                pz_studs=cz * STUDS_PER_METER,
                sx_studs=seg.width_m * STUDS_PER_METER,
                sy_studs=0.06,
                sz_studs=length * STUDS_PER_METER,
                yaw_rad=yaw,
            )
        )

        # Faixa tracejada central (padrao CONTRAN: 3m traco a cada 9m)
        if seg.has_centerline and length >= 10.0:
            dx = (seg.p1[0] - seg.p0[0]) / length
            dz = (seg.p1[1] - seg.p0[1]) / length
            dash_len = 3.0
            step = 9.0
            s = 3.0
            while s + dash_len <= length - 3.0:
                dcx = seg.p0[0] + dx * (s + dash_len * 0.5)
                dcz = seg.p0[1] + dz * (s + dash_len * 0.5)
                parts.append(
                    TilePart(
                        part_type=PART_BLOCK,
                        material=MAT_SMOOTH_PLASTIC,
                        category=CAT_ROADS,
                        flags=0,
                        r=245,
                        g=245,
                        b=240,
                        px_studs=dcx * STUDS_PER_METER,
                        py_studs=0.13,
                        pz_studs=dcz * STUDS_PER_METER,
                        sx_studs=0.55,
                        sy_studs=0.05,
                        sz_studs=dash_len * STUDS_PER_METER,
                        yaw_rad=yaw,
                    )
                )
                stats["lane_stripes"] += 1
                s += step

        # Calcadas laterais recortadas contra pistas e campus
        if seg.has_sidewalk and length >= 2.5:
            dx = (seg.p1[0] - seg.p0[0]) / length
            dz = (seg.p1[1] - seg.p0[1]) / length
            nx, nz = -dz, dx
            sw_width = 2.0
            offset = seg.width_m * 0.5 + sw_width * 0.5
            for side in (-1.0, 1.0):
                sp0 = (seg.p0[0] + nx * offset * side, seg.p0[1] + nz * offset * side)
                sp1 = (seg.p1[0] + nx * offset * side, seg.p1[1] + nz * offset * side)
                sw_line = LineString([sp0, sp1])
                if carriage_tree is not None:
                    nearby = [all_carriage_items[idx] for idx in carriage_tree.query(sw_line.buffer(1.1))]
                    if nearby:
                        sw_free = sw_line.difference(unary_union(nearby).buffer(0.95))
                    else:
                        sw_free = sw_line
                else:
                    sw_free = sw_line
                for sub_sw in _extract_linestrings(sw_free):
                    if sub_sw.length < 1.5:
                        continue
                    sc0 = (float(sub_sw.coords[0][0]), float(sub_sw.coords[0][1]))
                    sc1 = (float(sub_sw.coords[-1][0]), float(sub_sw.coords[-1][1]))
                    scx, scz, slen, syaw = _segment_center_yaw(sc0, sc1)
                    parts.append(
                        TilePart(
                            part_type=PART_BLOCK,
                            material=MAT_CONCRETE,
                            category=CAT_SIDEWALKS,
                            flags=FLAG_COLLIDE | FLAG_SHADOW | FLAG_CAN_QUERY,
                            r=155,
                            g=149,
                            b=140,
                            px_studs=scx * STUDS_PER_METER,
                            py_studs=0.11,
                            pz_studs=scz * STUDS_PER_METER,
                            sx_studs=sw_width * STUDS_PER_METER,
                            sy_studs=0.22,
                            sz_studs=slen * STUDS_PER_METER,
                            yaw_rad=syaw,
                        )
                    )
                    stats["sidewalk_parts"] += 1

    # Passo 4: discos de juncao nos cruzamentos, dobras e divisas (py=0.09 evita z-fighting)
    boundary_guard = boundary_xz.boundary.buffer(1.2)
    shapely.prepare(boundary_guard)
    for key, incident in node_widths.items():
        nx, nz = snapped_pos[key]
        pt_node = Point(nx, nz)
        on_grid = _is_on_tile_grid((nx, nz), tile_size_m, tol=1.2)
        if len(incident) < 2 and not (len(incident) == 1 and (boundary_guard.intersects(pt_node) or on_grid)):
            continue
        if protected_campus.contains(pt_node):
            continue
        max_w = max(w for w, _ in incident)
        all_unpaved = all(u for _, u in incident)
        stats["junction_nodes"] += 1
        parts.append(
            TilePart(
                part_type=PART_CYLINDER,
                material=MAT_SLATE if all_unpaved else MAT_ASPHALT,
                category=CAT_ROADS,
                flags=FLAG_COLLIDE | FLAG_SHADOW | FLAG_CAN_QUERY,
                r=138 if all_unpaved else 63,
                g=112 if all_unpaved else 65,
                b=84 if all_unpaved else 68,
                px_studs=nx * STUDS_PER_METER,
                py_studs=0.08 if all_unpaved else 0.09,
                pz_studs=nz * STUDS_PER_METER,
                sx_studs=max_w * 1.02 * STUDS_PER_METER,
                sy_studs=0.06,
                sz_studs=max_w * 1.02 * STUDS_PER_METER,
                yaw_rad=0.0,
            )
        )

    # Passo 5: faixas de pedestres + TileCrosswalk explicitos nos cruzamentos
    crosswalks: list[GraphCrosswalk] = []
    crosswalk_grid = _SpatialHash2D(10.0)
    for gei, ge in enumerate(graph_edges):
        if ge.is_unpaved or ge.is_bridge or ge.is_link or ge.is_roundabout or ge.rclass not in CROSSWALK_CLASSES:
            continue
        if len(ge.points_m) < 2:
            continue
        usable_w = max(2.4, ge.width_m - 1.4)
        n_bars = max(3, min(5, int(usable_w / 1.5) + 1))

        for ni, seg_a, seg_b in (
            (ge.from_node, ge.points_m[0], ge.points_m[1]),
            (ge.to_node, ge.points_m[-1], ge.points_m[-2]),
        ):
            nd = graph_nodes[ni]
            if nd.is_border or len(nd.incident_edges) < 3:
                continue
            if protected_campus.contains(Point(nd.x_m, nd.z_m)):
                continue
            dx = seg_b[0] - seg_a[0]
            dz = seg_b[1] - seg_a[1]
            seg_len = math.hypot(dx, dz)
            if seg_len < 16.0:
                continue
            ux, uz = dx / seg_len, dz / seg_len
            max_w = _node_max_width(nd, graph_edges)
            cw_dist = max_w * 0.51 + 1.5
            if cw_dist > seg_len * 0.42:
                continue
            cw_cx = seg_a[0] + ux * cw_dist
            cw_cz = seg_a[1] + uz * cw_dist
            if protected_campus.contains(Point(cw_cx, cw_cz)):
                continue
            if crosswalk_grid.has_within(cw_cx, cw_cz, 4.5):
                continue

            yaw = math.atan2(ux, uz)
            crosswalk_grid.add(cw_cx, cw_cz)
            crosswalks.append(
                GraphCrosswalk(
                    x_m=cw_cx,
                    z_m=cw_cz,
                    yaw_rad=yaw,
                    width_m=ge.width_m,
                    node_idx=ni,
                    edge_idx=gei,
                    has_stop_line=True,
                    has_zebra=True,
                )
            )
            if not ge.is_anchor:
                nx_v, nz_v = -uz, ux
                for bi in range(n_bars):
                    frac = (bi / (n_bars - 1)) - 0.5
                    lat = frac * usable_w
                    bx = cw_cx + nx_v * lat
                    bz = cw_cz + nz_v * lat
                    parts.append(
                        TilePart(
                            part_type=PART_BLOCK,
                            material=MAT_SMOOTH_PLASTIC,
                            category=CAT_ROADS,
                            flags=FLAG_DETAIL,
                            r=245,
                            g=245,
                            b=240,
                            px_studs=bx * STUDS_PER_METER,
                            py_studs=0.13,
                            pz_studs=bz * STUDS_PER_METER,
                            sx_studs=0.50 * STUDS_PER_METER,
                            sy_studs=0.05,
                            sz_studs=2.2 * STUDS_PER_METER,
                            yaw_rad=yaw,
                        )
                    )
                    stats["crosswalk_bars"] += 1

    # Passo 6: semaforos explicitos (TileTrafficLight) em cruzamentos principais
    traffic_lights: list[GraphTrafficLight] = []
    signal_grid = _SpatialHash2D(60.0)
    # Prioriza intersecoes arteriais antes de coletoras/locais
    node_order = sorted(
        range(len(graph_nodes)),
        key=lambda ni: (
            -max((RCLASS_PRIORITY_RANK.get(graph_edges[ei].rclass, 0) for ei in graph_nodes[ni].incident_edges), default=0),
            -len(graph_nodes[ni].incident_edges),
            graph_nodes[ni].id,
        ),
    )
    for ni in node_order:
        nd = graph_nodes[ni]
        if nd.is_border or len(nd.incident_edges) < 3:
            continue
        if any(graph_edges[ei].is_roundabout for ei in nd.incident_edges):
            continue
        if protected_campus_sig.contains(Point(nd.x_m, nd.z_m)):
            continue
        if signal_grid.has_within(nd.x_m, nd.z_m, 55.0):
            continue

        inc_classes = [graph_edges[ei].rclass for ei in nd.incident_edges if not graph_edges[ei].is_link]
        if not any(rc in SIGNAL_ELIGIBLE_CLASSES for rc in inc_classes):
            continue
        has_major = any(rc in {"primary", "trunk"} for rc in inc_classes)
        n_secondary = sum(1 for rc in inc_classes if rc == "secondary")
        if not has_major and n_secondary < 2:
            if (nd.id % 100) >= 15:
                continue

        max_w = _node_max_width(nd, graph_edges)
        node_lights: list[GraphTrafficLight] = []
        for ei in nd.incident_edges:
            ge = graph_edges[ei]
            if ge.is_unpaved or ge.is_bridge or ge.is_link or ge.is_anchor:
                continue
            if not _edge_can_enter_node(ge, ni):
                continue
            app = _edge_approach_dir_into_node(ge, ni)
            if app is None:
                continue
            into_x, into_z, seg_len = app
            back = max_w * 0.51 + 3.2
            if seg_len < back + 2.0:
                continue
            away_x, away_z = -into_x, -into_z
            right_x, right_z = -into_z, into_x
            lat = ge.width_m * 0.5 + 0.85
            px = nd.x_m + right_x * lat + away_x * back
            pz = nd.z_m + right_z * lat + away_z * back
            pt = Point(px, pz)
            if not boundary_xz.contains(pt) or protected_campus_sig.contains(pt):
                continue
            if carriage_tree is not None and len(carriage_tree.query(pt.buffer(0.65), predicate="intersects")) > 0:
                continue
            is_cant = ge.rclass in {"trunk", "primary", "secondary"} or ge.width_m >= 8.0
            node_lights.append(
                GraphTrafficLight(
                    x_m=px,
                    z_m=pz,
                    yaw_rad=math.atan2(into_x, into_z),
                    is_cantilever=is_cant,
                    node_idx=ni,
                    edge_idx=ei,
                )
            )
        if node_lights:
            traffic_lights.extend(node_lights)
            signal_grid.add(nd.x_m, nd.z_m)

    signalized_set = {tl.node_idx for tl in traffic_lights}
    for ni, nd in enumerate(graph_nodes):
        nd.control_type = _compute_node_control_type(nd, graph_edges, ni in signalized_set)

    # Passo 7: vagas de estacionamento paralelo (TileParkedSlot) fora das faixas de rolamento
    parked_slots: list[GraphParkedSlot] = []
    parked_grid = _SpatialHash2D(10.0)
    for gei, ge in enumerate(graph_edges):
        if not ge.allows_parking or ge.is_anchor:
            continue
        if len(ge.points_m) < 2:
            continue
        for si in range(len(ge.points_m) - 1):
            p0, p1 = ge.points_m[si], ge.points_m[si + 1]
            dx = p1[0] - p0[0]
            dz = p1[1] - p0[1]
            seg_len = math.hypot(dx, dz)
            if seg_len < 20.0:
                continue
            ux, uz = dx / seg_len, dz / seg_len
            rx, rz = -uz, ux
            n_start_w = _node_max_width(graph_nodes[ge.from_node], graph_edges) if si == 0 else ge.width_m
            n_end_w = _node_max_width(graph_nodes[ge.to_node], graph_edges) if si == len(ge.points_m) - 2 else ge.width_m
            m0 = max(8.5, n_start_w * 0.51 + 4.8)
            m1 = max(8.5, n_end_w * 0.51 + 4.8)
            if m0 + m1 + 1.0 > seg_len:
                continue

            lat = ge.width_m * 0.5 - CAR_HALF_WIDTH_M
            s = m0
            while s <= seg_len - m1:
                h = stable_id_from_str(f"pk:{ge.id}:{si}:{int(round(s))}")
                if (h % 100) < 62:
                    side_left = False
                    if ge.is_oneway and (ge.lanes_forward + ge.lanes_backward) == 1 and ge.width_m >= 6.8:
                        side_left = ((h >> 4) & 1) == 1
                    elif not ge.is_oneway:
                        side_left = ((h >> 4) & 1) == 1

                    side_sign = -1.0 if side_left else 1.0
                    px = p0[0] + ux * s + rx * lat * side_sign
                    pz = p0[1] + uz * s + rz * lat * side_sign
                    pt = Point(px, pz)
                    if (
                        boundary_xz.contains(pt)
                        and not protected_campus_park.contains(pt)
                        and not crosswalk_grid.has_within(px, pz, 8.0)
                        and not parked_grid.has_within(px, pz, 7.5)
                    ):
                        # Garante que nao invade cruzamento vizinho
                        near_other_node = False
                        for ni_chk in (ge.from_node, ge.to_node):
                            nd_chk = graph_nodes[ni_chk]
                            if math.hypot(px - nd_chk.x_m, pz - nd_chk.z_m) < _node_max_width(nd_chk, graph_edges) * 0.55 + 4.0:
                                near_other_node = True
                                break
                        if not near_other_node:
                            if ge.is_oneway:
                                fwd_x, fwd_z = (-ux, -uz) if ge.oneway_backward else (ux, uz)
                            else:
                                fwd_x, fwd_z = (-ux, -uz) if side_left else (ux, uz)
                            parked_slots.append(
                                GraphParkedSlot(
                                    x_m=px,
                                    z_m=pz,
                                    yaw_rad=math.atan2(fwd_x, fwd_z),
                                    edge_idx=gei,
                                    side_left=side_left,
                                    is_parallel=True,
                                )
                            )
                            parked_grid.add(px, pz)
                s += 14.0

    # Passo 8: restricoes de conversao (Overture prohibited_transitions)
    turn_restrictions = _resolve_prohibited_turns(graph_nodes, graph_edges, raw_prohibited_all)

    global_graph = GlobalRoadGraph(
        nodes=graph_nodes,
        edges=graph_edges,
        turn_restrictions=turn_restrictions,
        crosswalks=crosswalks,
        parked_slots=parked_slots,
        traffic_lights=traffic_lights,
    )

    out = RoadNetworkOutput(
        parts=parts,
        road_clearance_geoms=all_clearance_geoms,
        road_lines=kept_lines,
        stats=stats,
        segments=kept_edges,
        protected_campus=protected_campus,
        all_carriage_items=all_carriage_items,
        global_graph=global_graph,
    )
    slice_road_graph_by_tile(out, tile_size_m=tile_size_m)
    _update_graph_stats(out)
    return out


def _update_graph_stats(road_out: RoadNetworkOutput) -> None:
    g = road_out.global_graph
    road_out.stats["graph_nodes"] = len(g.nodes)
    road_out.stats["graph_edges"] = len(g.edges)
    road_out.stats["graph_turn_restrictions"] = len(g.turn_restrictions)
    road_out.stats["graph_crosswalks"] = len(g.crosswalks)
    road_out.stats["graph_parked_slots"] = len(g.parked_slots)
    road_out.stats["graph_traffic_lights"] = len(g.traffic_lights)
    road_out.stats["tile_border_nodes"] = sum(
        1
        for tg in road_out.tile_graphs.values()
        for nd in tg.nodes
        if nd.control_type == NODE_CONTROL_TILE_BORDER
    )


def build_street_furniture(
    road_out: RoadNetworkOutput,
    boundary_xz: BaseGeometry,
    building_polys: list[BaseGeometry],
    tile_size_m: float = 500.0,
) -> tuple[list[TilePart], dict[str, int]]:
    """Gera postes de iluminacao (CAT_ROADS) e arvores de calcada (CAT_GROUND) e valida grafo contra predios."""
    bld_list = [p for p in building_polys if not p.is_empty]
    bld_tree = STRtree(bld_list) if bld_list else None
    carriage_list = [g for g in road_out.all_carriage_items if not g.is_empty]
    carriage_tree = STRtree(carriage_list) if carriage_list else None
    clearance_list = [g for g in road_out.road_clearance_geoms if not g.is_empty]
    clearance_tree = STRtree(clearance_list) if clearance_list else None
    protected_campus = road_out.protected_campus
    shapely.prepare(boundary_xz)
    shapely.prepare(protected_campus)

    parts: list[TilePart] = []
    stats = {"streetlights": 0, "street_trees": 0}
    placed_pole_pts: list[tuple[float, float]] = []

    for seg in road_out.segments:
        if seg.is_unpaved or not seg.has_sidewalk:
            continue
        _, _, length, yaw = _segment_center_yaw(seg.p0, seg.p1)
        if length < 18.0:
            continue
        dx = (seg.p1[0] - seg.p0[0]) / length
        dz = (seg.p1[1] - seg.p0[1]) / length
        nx, nz = -dz, dx
        seg_hash = zlib.crc32(f"{seg.p0[0]:.1f},{seg.p0[1]:.1f},{seg.p1[0]:.1f},{seg.p1[1]:.1f}".encode("utf-8"))

        # 1) Postes de iluminacao a cada ~40 m na borda da calcada
        placed_pole_s: list[float] = []
        pole_step = 40.0
        margin = 12.0
        s_vals: list[float] = []
        s = margin
        while s <= length - margin:
            s_vals.append(s)
            s += pole_step
        if not s_vals and length >= 20.0:
            s_vals = [length * 0.5]

        base_side = 1.0 if (seg_hash & 1) == 0 else -1.0
        pole_offset = seg.width_m * 0.5 + 1.75
        pole_h_s = 5.2 * STUDS_PER_METER
        for p_idx, ps in enumerate(s_vals):
            side = base_side if (p_idx % 2 == 0) else -base_side
            for try_side in (side, -side):
                px = seg.p0[0] + dx * ps + nx * pole_offset * try_side
                pz = seg.p0[1] + dz * ps + nz * pole_offset * try_side
                pt = Point(px, pz)
                if not boundary_xz.contains(pt) or protected_campus.contains(pt):
                    continue
                if carriage_tree is not None and len(carriage_tree.query(pt.buffer(1.1), predicate="intersects")) > 0:
                    continue
                if bld_tree is not None and len(bld_tree.query(pt.buffer(0.6), predicate="intersects")) > 0:
                    continue
                placed_pole_s.append(ps)
                placed_pole_pts.append((px, pz))
                px_s = px * STUDS_PER_METER
                pz_s = pz * STUDS_PER_METER
                parts.append(
                    TilePart(
                        part_type=PART_CYLINDER,
                        material=MAT_METAL,
                        category=CAT_ROADS,
                        flags=FLAG_DETAIL | FLAG_SHADOW,
                        r=68,
                        g=72,
                        b=78,
                        px_studs=px_s,
                        py_studs=0.22 + pole_h_s * 0.5,
                        pz_studs=pz_s,
                        sx_studs=0.22 * STUDS_PER_METER,
                        sy_studs=pole_h_s,
                        sz_studs=0.22 * STUDS_PER_METER,
                        yaw_rad=0.0,
                    )
                )
                lx = px - nx * try_side * 0.45
                lz = pz - nz * try_side * 0.45
                parts.append(
                    TilePart(
                        part_type=PART_BLOCK,
                        material=MAT_NEON,
                        category=CAT_ROADS,
                        flags=FLAG_DETAIL,
                        r=255,
                        g=235,
                        b=190,
                        px_studs=lx * STUDS_PER_METER,
                        py_studs=0.22 + pole_h_s,
                        pz_studs=lz * STUDS_PER_METER,
                        sx_studs=0.95 * STUDS_PER_METER,
                        sy_studs=0.22 * STUDS_PER_METER,
                        sz_studs=0.42 * STUDS_PER_METER,
                        yaw_rad=yaw,
                    )
                )
                stats["streetlights"] += 1
                break

        # 2) Arvores compactas de calcada (~26 m, defasadas dos postes)
        if seg.rclass not in STREET_TREE_CLASSES:
            continue
        tree_step = 26.0
        tree_offset = seg.width_m * 0.5 + 3.5
        ts = 13.0
        t_idx = 0
        while ts <= length - 10.0:
            if any(abs(ts - ps) < 5.0 for ps in placed_pole_s):
                ts += tree_step
                t_idx += 1
                continue
            side = 1.0 if ((seg_hash + t_idx) & 1) == 0 else -1.0
            for try_side in (side, -side):
                tx = seg.p0[0] + dx * ts + nx * tree_offset * try_side
                tz = seg.p0[1] + dz * ts + nz * tree_offset * try_side
                pt = Point(tx, tz)
                if not boundary_xz.contains(pt) or protected_campus.contains(pt):
                    continue
                if clearance_tree is not None and len(clearance_tree.query(pt.buffer(0.75), predicate="intersects")) > 0:
                    continue
                if bld_tree is not None and len(bld_tree.query(pt.buffer(0.9), predicate="intersects")) > 0:
                    continue
                tx_s = tx * STUDS_PER_METER
                tz_s = tz * STUDS_PER_METER
                trunk_h_m = 2.1
                canopy_h_m = 2.2
                canopy_rgb = STREET_TREE_PALETTE[(seg_hash + t_idx) % len(STREET_TREE_PALETTE)]
                parts.append(
                    TilePart(
                        part_type=PART_CYLINDER,
                        material=MAT_WOOD,
                        category=CAT_GROUND,
                        flags=FLAG_DETAIL,
                        r=104,
                        g=72,
                        b=46,
                        px_studs=tx_s,
                        py_studs=(trunk_h_m * 0.5) * STUDS_PER_METER,
                        pz_studs=tz_s,
                        sx_studs=0.36 * STUDS_PER_METER,
                        sy_studs=trunk_h_m * STUDS_PER_METER,
                        sz_studs=0.36 * STUDS_PER_METER,
                        yaw_rad=0.0,
                    )
                )
                parts.append(
                    TilePart(
                        part_type=PART_CYLINDER,
                        material=MAT_GRASS,
                        category=CAT_GROUND,
                        flags=FLAG_DETAIL | FLAG_SHADOW,
                        r=canopy_rgb[0],
                        g=canopy_rgb[1],
                        b=canopy_rgb[2],
                        px_studs=tx_s,
                        py_studs=(trunk_h_m + canopy_h_m * 0.35) * STUDS_PER_METER,
                        pz_studs=tz_s,
                        sx_studs=2.6 * STUDS_PER_METER,
                        sy_studs=canopy_h_m * STUDS_PER_METER,
                        sz_studs=2.6 * STUDS_PER_METER,
                        yaw_rad=0.0,
                    )
                )
                stats["street_trees"] += 1
                break
            ts += tree_step
            t_idx += 1

    # Valida semaforos e vagas do grafo contra edificios e postes de iluminacao
    g = road_out.global_graph
    if g.nodes or g.edges:
        pole_tree = STRtree([Point(px, pz) for px, pz in placed_pole_pts]) if placed_pole_pts else None
        if g.traffic_lights:
            valid_lights: list[GraphTrafficLight] = []
            for tl in g.traffic_lights:
                pt = Point(tl.x_m, tl.z_m)
                if bld_tree is not None and len(bld_tree.query(pt.buffer(0.8), predicate="intersects")) > 0:
                    continue
                if pole_tree is not None and len(pole_tree.query(pt.buffer(2.0), predicate="intersects")) > 0:
                    continue
                valid_lights.append(tl)
            if len(valid_lights) != len(g.traffic_lights):
                g.traffic_lights = valid_lights
                sig_set = {tl.node_idx for tl in valid_lights}
                for ni, nd in enumerate(g.nodes):
                    nd.control_type = _compute_node_control_type(nd, g.edges, ni in sig_set)

        if g.parked_slots and bld_tree is not None:
            g.parked_slots = [
                pk
                for pk in g.parked_slots
                if len(bld_tree.query(Point(pk.x_m, pk.z_m).buffer(0.9), predicate="intersects")) == 0
            ]

        slice_road_graph_by_tile(road_out, tile_size_m=tile_size_m)
        _update_graph_stats(road_out)

    return parts, stats
