"""Codec binario IFC2/IFC3 (SoA + grafo viario + Zstd + Base64) para tiles de cidade no Roblox Studio."""

from __future__ import annotations

import base64
from compression import zstd
from dataclasses import dataclass, field
import math
import struct
from typing import Iterable
import zlib

STUDS_PER_METER = 1.0 / 0.28

MAGIC_V2 = b"IFC2"
MAGIC_V3 = b"IFC3"
MAGIC = MAGIC_V2

HEADER_FMT = "<4shhffI"
HEADER_SIZE = struct.calcsize(HEADER_FMT)  # 20 bytes

GRAPH_HEADER_FMT = "<8H"
GRAPH_HEADER_SIZE = struct.calcsize(GRAPH_HEADER_FMT)  # 16 bytes

INVALID_INDEX = 0xFFFF

# Tipos de BasePart (alinhados ao CampusBuilder.luau)
PART_BLOCK = 1
PART_CYLINDER = 2
PART_WEDGE = 5

# Materiais (alinhados ao CampusBuilder.luau)
MAT_SMOOTH_PLASTIC = 1
MAT_CONCRETE = 2
MAT_GRASS = 3
MAT_ASPHALT = 4
MAT_SLATE = 5
MAT_METAL = 6
MAT_GLASS = 7
MAT_WOOD = 8
MAT_NEON = 9
MAT_BRICK = 10

# Categorias de pasta dentro do Model do tile
CAT_GROUND = 1
CAT_ROADS = 2
CAT_SIDEWALKS = 3
CAT_BUILDINGS = 4

FLAG_COLLIDE = 1 << 0
FLAG_SHADOW = 1 << 1
FLAG_CAN_QUERY = 1 << 2
FLAG_DETAIL = 1 << 3  # detalhe decorativo (rodape/janelas); descartavel pelo orcamento de Parts

# Controle de intersecao (TileRoadNode.control_type)
NODE_CONTROL_UNCONTROLLED = 0
NODE_CONTROL_PRIORITY = 1
NODE_CONTROL_SIGNALIZED = 2
NODE_CONTROL_ROUNDABOUT = 3
NODE_CONTROL_TILE_BORDER = 4

CONTROL_TYPE_TO_ID: dict[str, int] = {
    "uncontrolled": NODE_CONTROL_UNCONTROLLED,
    "priority": NODE_CONTROL_PRIORITY,
    "signalized": NODE_CONTROL_SIGNALIZED,
    "roundabout": NODE_CONTROL_ROUNDABOUT,
    "tile_border": NODE_CONTROL_TILE_BORDER,
}
ID_TO_CONTROL_TYPE: dict[int, str] = {v: k for k, v in CONTROL_TYPE_TO_ID.items()}

# Classes viarias (TileRoadEdge.rclass)
RCLASS_UNKNOWN = 0
RCLASS_MOTORWAY = 1
RCLASS_TRUNK = 2
RCLASS_PRIMARY = 3
RCLASS_SECONDARY = 4
RCLASS_TERTIARY = 5
RCLASS_RESIDENTIAL = 6
RCLASS_LIVING_STREET = 7
RCLASS_UNCLASSIFIED = 8
RCLASS_SERVICE = 9
RCLASS_TRACK = 10

RCLASS_TO_ID: dict[str, int] = {
    "unknown": RCLASS_UNKNOWN,
    "motorway": RCLASS_MOTORWAY,
    "motorway_link": RCLASS_MOTORWAY,
    "trunk": RCLASS_TRUNK,
    "trunk_link": RCLASS_TRUNK,
    "primary": RCLASS_PRIMARY,
    "primary_link": RCLASS_PRIMARY,
    "secondary": RCLASS_SECONDARY,
    "secondary_link": RCLASS_SECONDARY,
    "tertiary": RCLASS_TERTIARY,
    "tertiary_link": RCLASS_TERTIARY,
    "residential": RCLASS_RESIDENTIAL,
    "living_street": RCLASS_LIVING_STREET,
    "unclassified": RCLASS_UNCLASSIFIED,
    "service": RCLASS_SERVICE,
    "track": RCLASS_TRACK,
}
ID_TO_RCLASS: dict[int, str] = {
    RCLASS_UNKNOWN: "unknown",
    RCLASS_MOTORWAY: "motorway",
    RCLASS_TRUNK: "trunk",
    RCLASS_PRIMARY: "primary",
    RCLASS_SECONDARY: "secondary",
    RCLASS_TERTIARY: "tertiary",
    RCLASS_RESIDENTIAL: "residential",
    RCLASS_LIVING_STREET: "living_street",
    RCLASS_UNCLASSIFIED: "unclassified",
    RCLASS_SERVICE: "service",
    RCLASS_TRACK: "track",
}

# Flags de aresta (TileRoadEdge, 1 byte)
EDGE_FLAG_ONEWAY = 1 << 0
EDGE_FLAG_ONEWAY_BACKWARD = 1 << 1
EDGE_FLAG_ALLOWS_PARKING = 1 << 2
EDGE_FLAG_BRIDGE = 1 << 3
EDGE_FLAG_ROUNDABOUT = 1 << 4
EDGE_FLAG_LINK = 1 << 5
EDGE_FLAG_UNPAVED = 1 << 6
EDGE_FLAG_HAS_SIDEWALK = 1 << 7

# Flags de conversao (TileTurnRestriction, 1 byte)
TURN_FLAG_PROHIBITED = 1 << 0
TURN_FLAG_FROM_BACKWARD = 1 << 1
TURN_FLAG_TO_BACKWARD = 1 << 2
TURN_FLAG_MOTOR_ONLY = 1 << 3

# Flags de faixa/linha de retencao (TileCrosswalk, 1 byte)
CW_FLAG_STOP_LINE = 1 << 0
CW_FLAG_ZEBRA = 1 << 1

# Flags de vaga estacionada (TileParkedSlot, 1 byte)
PARK_FLAG_SIDE_LEFT = 1 << 0
PARK_FLAG_PARALLEL = 1 << 1

# Flags de semaforo (TileTrafficLight, 1 byte)
TL_FLAG_CANTILEVER = 1 << 0


@dataclass(slots=True)
class TilePart:
    part_type: int
    material: int
    category: int
    flags: int
    r: int
    g: int
    b: int
    px_studs: float
    py_studs: float
    pz_studs: float
    sx_studs: float
    sy_studs: float
    sz_studs: float
    yaw_rad: float = 0.0


@dataclass(slots=True)
class TileRoadNode:
    id: int
    x_studs: float
    z_studs: float
    control_type: int = NODE_CONTROL_UNCONTROLLED
    connected_edges: list[int] = field(default_factory=list)
    crosswalk_indices: list[int] = field(default_factory=list)
    stop_line_indices: list[int] = field(default_factory=list)
    prohibited_transitions: list[int] = field(default_factory=list)


@dataclass(slots=True)
class TileRoadEdge:
    id: int
    from_node: int
    to_node: int
    points_studs: list[tuple[float, float]]
    rclass: int = RCLASS_UNCLASSIFIED
    is_oneway: bool = False
    oneway_backward: bool = False
    lanes_forward: int = 1
    lanes_backward: int = 1
    lane_width_m: float = 3.5
    speed_limit_kmh: int = 0
    traffic_density: int = 0
    allows_parking: bool = False
    is_bridge: bool = False
    is_roundabout: bool = False
    is_link: bool = False
    is_unpaved: bool = False
    has_sidewalk: bool = True


@dataclass(slots=True)
class TileTurnRestriction:
    via_node: int
    from_edge: int
    to_edge: int
    is_prohibited: bool = True
    from_backward: bool = False
    to_backward: bool = False
    motor_vehicle_only: bool = True


@dataclass(slots=True)
class TileCrosswalk:
    x_studs: float
    z_studs: float
    yaw_rad: float
    width_m: float
    node_index: int = INVALID_INDEX
    edge_index: int = INVALID_INDEX
    has_stop_line: bool = True
    has_zebra: bool = True


@dataclass(slots=True)
class TileParkedSlot:
    x_studs: float
    z_studs: float
    yaw_rad: float
    edge_index: int = INVALID_INDEX
    side_left: bool = False
    is_parallel: bool = True


@dataclass(slots=True)
class TileTrafficLight:
    x_studs: float
    z_studs: float
    yaw_rad: float
    is_cantilever: bool = False
    node_index: int = INVALID_INDEX
    edge_index: int = INVALID_INDEX


@dataclass(slots=True)
class TileRoadGraph:
    nodes: list[TileRoadNode] = field(default_factory=list)
    edges: list[TileRoadEdge] = field(default_factory=list)
    turn_restrictions: list[TileTurnRestriction] = field(default_factory=list)
    crosswalks: list[TileCrosswalk] = field(default_factory=list)
    parked_slots: list[TileParkedSlot] = field(default_factory=list)
    traffic_lights: list[TileTrafficLight] = field(default_factory=list)


def stable_id_from_str(text: str) -> int:
    """Gera um ID deterministico u32 a partir de uma string (ex.: Overture ID)."""
    return zlib.crc32(text.encode("utf-8")) & 0xFFFFFFFF


def border_node_id(x_studs: float, z_studs: float) -> int:
    """Gera um ID deterministico u32 compartilhado para nos na borda entre tiles."""
    qx = int(round(x_studs * 20.0))
    qz = int(round(z_studs * 20.0))
    return zlib.crc32(f"border:{qx}:{qz}".encode("ascii")) & 0xFFFFFFFF


def rclass_to_id(rclass: str | int | None) -> int:
    if isinstance(rclass, int):
        return rclass if 0 <= rclass <= RCLASS_TRACK else RCLASS_UNKNOWN
    if not rclass:
        return RCLASS_UNKNOWN
    return RCLASS_TO_ID.get(str(rclass).lower(), RCLASS_UNKNOWN)


def control_type_to_id(control_type: str | int | None) -> int:
    if isinstance(control_type, int):
        return control_type if 0 <= control_type <= NODE_CONTROL_TILE_BORDER else NODE_CONTROL_UNCONTROLLED
    if not control_type:
        return NODE_CONTROL_UNCONTROLLED
    return CONTROL_TYPE_TO_ID.get(str(control_type).lower(), NODE_CONTROL_UNCONTROLLED)


def _clamp_i16(v: float) -> int:
    iv = int(round(v))
    if iv < -32768:
        return -32768
    if iv > 32767:
        return 32767
    return iv


def _clamp_u16(v: float, lo: int = 0) -> int:
    iv = int(round(v))
    if iv < lo:
        return lo
    if iv > 65535:
        return 65535
    return iv


def _clamp_u8(v: int) -> int:
    if v < 0:
        return 0
    if v > 255:
        return 255
    return int(v)


def _clamp_u32(v: int) -> int:
    if v < 0:
        return 0
    if v > 0xFFFFFFFF:
        return 0xFFFFFFFF
    return int(v)


def _quantize_yaw(yaw_rad: float) -> int:
    yaw_norm = (yaw_rad % math.tau) / math.tau
    return int(round(yaw_norm * 65536.0)) & 0xFFFF


def _pack_graph_section(
    buf: bytearray,
    ox: float,
    oz: float,
    graph: TileRoadGraph,
) -> None:
    nodes = graph.nodes
    edges = graph.edges
    turns = graph.turn_restrictions
    crosswalks = graph.crosswalks
    parked = graph.parked_slots
    lights = graph.traffic_lights

    n_nodes = len(nodes)
    n_edges = len(edges)
    if n_nodes > 65535 or n_edges > 65535:
        raise ValueError(f"Excesso de nos/arestas no tile: nodes={n_nodes}, edges={n_edges}")

    # Prepara tabela plana node_edge_indices
    use_auto_adj = n_nodes > 0 and n_edges > 0 and all(len(nd.connected_edges) == 0 for nd in nodes)
    auto_adj: list[list[int]] = [[] for _ in range(n_nodes)] if use_auto_adj else []
    if use_auto_adj:
        for ei, e in enumerate(edges):
            if 0 <= e.from_node < n_nodes:
                auto_adj[e.from_node].append(ei)
            if 0 <= e.to_node < n_nodes and e.to_node != e.from_node:
                auto_adj[e.to_node].append(ei)

    node_edge_indices: list[int] = []
    node_edge_starts: list[int] = []
    node_edge_counts: list[int] = []
    for ni, nd in enumerate(nodes):
        src = auto_adj[ni] if use_auto_adj else [ei for ei in nd.connected_edges if 0 <= ei < n_edges]
        start = len(node_edge_indices)
        cnt = min(255, len(src))
        node_edge_starts.append(start)
        node_edge_counts.append(cnt)
        node_edge_indices.extend(src[:cnt])

    # Prepara tabela plana edge_points
    edge_pt_xs: list[int] = []
    edge_pt_zs: list[int] = []
    edge_pt_starts: list[int] = []
    edge_pt_counts: list[int] = []
    for e in edges:
        start = len(edge_pt_xs)
        pts = e.points_studs
        cnt = min(65535, len(pts))
        edge_pt_starts.append(start)
        edge_pt_counts.append(cnt)
        for px, pz in pts[:cnt]:
            edge_pt_xs.append(_clamp_i16((px - ox) * 20.0))
            edge_pt_zs.append(_clamp_i16((pz - oz) * 20.0))

    n_node_edges = len(node_edge_indices)
    n_edge_pts = len(edge_pt_xs)
    n_turns = len(turns)
    n_cws = len(crosswalks)
    n_parked = len(parked)
    n_lights = len(lights)

    buf.extend(
        struct.pack(
            GRAPH_HEADER_FMT,
            n_nodes,
            n_edges,
            n_node_edges,
            n_edge_pts,
            n_turns,
            n_cws,
            n_parked,
            n_lights,
        )
    )

    # 2A. Nodes (SoA)
    if n_nodes > 0:
        buf.extend(struct.pack(f"<{n_nodes}I", *(_clamp_u32(nd.id) for nd in nodes)))
        buf.extend(struct.pack(f"<{n_nodes}h", *(_clamp_i16((nd.x_studs - ox) * 20.0) for nd in nodes)))
        buf.extend(struct.pack(f"<{n_nodes}h", *(_clamp_i16((nd.z_studs - oz) * 20.0) for nd in nodes)))
        buf.extend(bytes(_clamp_u8(nd.control_type) for nd in nodes))
        buf.extend(struct.pack(f"<{n_nodes}H", *(_clamp_u16(s, 0) for s in node_edge_starts)))
        buf.extend(bytes(_clamp_u8(c) for c in node_edge_counts))

    # 2B. Node -> Edge adjacency indices
    if n_node_edges > 0:
        buf.extend(struct.pack(f"<{n_node_edges}H", *(_clamp_u16(ei, 0) for ei in node_edge_indices)))

    # 2C. Edges (SoA)
    if n_edges > 0:
        edge_flags = bytearray(n_edges)
        for i, e in enumerate(edges):
            fl = 0
            if e.is_oneway:
                fl |= EDGE_FLAG_ONEWAY
            if e.oneway_backward:
                fl |= EDGE_FLAG_ONEWAY_BACKWARD
            if e.allows_parking:
                fl |= EDGE_FLAG_ALLOWS_PARKING
            if e.is_bridge:
                fl |= EDGE_FLAG_BRIDGE
            if e.is_roundabout:
                fl |= EDGE_FLAG_ROUNDABOUT
            if e.is_link:
                fl |= EDGE_FLAG_LINK
            if e.is_unpaved:
                fl |= EDGE_FLAG_UNPAVED
            if e.has_sidewalk:
                fl |= EDGE_FLAG_HAS_SIDEWALK
            edge_flags[i] = fl

        buf.extend(struct.pack(f"<{n_edges}I", *(_clamp_u32(e.id) for e in edges)))
        buf.extend(struct.pack(f"<{n_edges}H", *(_clamp_u16(e.from_node, 0) for e in edges)))
        buf.extend(struct.pack(f"<{n_edges}H", *(_clamp_u16(e.to_node, 0) for e in edges)))
        buf.extend(struct.pack(f"<{n_edges}H", *(_clamp_u16(s, 0) for s in edge_pt_starts)))
        buf.extend(struct.pack(f"<{n_edges}H", *(_clamp_u16(c, 0) for c in edge_pt_counts)))
        buf.extend(bytes(_clamp_u8(e.rclass) for e in edges))
        buf.extend(edge_flags)
        buf.extend(bytes(_clamp_u8(e.lanes_forward) for e in edges))
        buf.extend(bytes(_clamp_u8(e.lanes_backward) for e in edges))
        buf.extend(struct.pack(f"<{n_edges}H", *(_clamp_u16(e.lane_width_m * 100.0, 0) for e in edges)))
        buf.extend(bytes(_clamp_u8(e.speed_limit_kmh) for e in edges))
        buf.extend(bytes(_clamp_u8(e.traffic_density) for e in edges))

    # 2D. Edge polyline control points (SoA)
    if n_edge_pts > 0:
        buf.extend(struct.pack(f"<{n_edge_pts}h", *edge_pt_xs))
        buf.extend(struct.pack(f"<{n_edge_pts}h", *edge_pt_zs))

    # 2E. Turn restrictions (SoA)
    if n_turns > 0:
        t_flags = bytearray(n_turns)
        for i, tr in enumerate(turns):
            fl = 0
            if tr.is_prohibited:
                fl |= TURN_FLAG_PROHIBITED
            if tr.from_backward:
                fl |= TURN_FLAG_FROM_BACKWARD
            if tr.to_backward:
                fl |= TURN_FLAG_TO_BACKWARD
            if tr.motor_vehicle_only:
                fl |= TURN_FLAG_MOTOR_ONLY
            t_flags[i] = fl

        buf.extend(struct.pack(f"<{n_turns}H", *(_clamp_u16(tr.via_node, 0) for tr in turns)))
        buf.extend(struct.pack(f"<{n_turns}H", *(_clamp_u16(tr.from_edge, 0) for tr in turns)))
        buf.extend(struct.pack(f"<{n_turns}H", *(_clamp_u16(tr.to_edge, 0) for tr in turns)))
        buf.extend(t_flags)

    # 2F. Crosswalks / stop lines (SoA)
    if n_cws > 0:
        cw_flags = bytearray(n_cws)
        for i, cw in enumerate(crosswalks):
            fl = 0
            if cw.has_stop_line:
                fl |= CW_FLAG_STOP_LINE
            if cw.has_zebra:
                fl |= CW_FLAG_ZEBRA
            cw_flags[i] = fl

        buf.extend(struct.pack(f"<{n_cws}h", *(_clamp_i16((cw.x_studs - ox) * 20.0) for cw in crosswalks)))
        buf.extend(struct.pack(f"<{n_cws}h", *(_clamp_i16((cw.z_studs - oz) * 20.0) for cw in crosswalks)))
        buf.extend(struct.pack(f"<{n_cws}H", *(_quantize_yaw(cw.yaw_rad) for cw in crosswalks)))
        buf.extend(struct.pack(f"<{n_cws}H", *(_clamp_u16(cw.width_m * 100.0, 0) for cw in crosswalks)))
        buf.extend(struct.pack(f"<{n_cws}H", *(_clamp_u16(cw.node_index, 0) for cw in crosswalks)))
        buf.extend(struct.pack(f"<{n_cws}H", *(_clamp_u16(cw.edge_index, 0) for cw in crosswalks)))
        buf.extend(cw_flags)

    # 2G. Parked car slots (SoA)
    if n_parked > 0:
        pk_flags = bytearray(n_parked)
        for i, pk in enumerate(parked):
            fl = 0
            if pk.side_left:
                fl |= PARK_FLAG_SIDE_LEFT
            if pk.is_parallel:
                fl |= PARK_FLAG_PARALLEL
            pk_flags[i] = fl

        buf.extend(struct.pack(f"<{n_parked}h", *(_clamp_i16((pk.x_studs - ox) * 20.0) for pk in parked)))
        buf.extend(struct.pack(f"<{n_parked}h", *(_clamp_i16((pk.z_studs - oz) * 20.0) for pk in parked)))
        buf.extend(struct.pack(f"<{n_parked}H", *(_quantize_yaw(pk.yaw_rad) for pk in parked)))
        buf.extend(struct.pack(f"<{n_parked}H", *(_clamp_u16(pk.edge_index, 0) for pk in parked)))
        buf.extend(pk_flags)

    # 2H. Traffic light spots (SoA)
    if n_lights > 0:
        tl_flags = bytearray(n_lights)
        for i, tl in enumerate(lights):
            tl_flags[i] = TL_FLAG_CANTILEVER if tl.is_cantilever else 0

        buf.extend(struct.pack(f"<{n_lights}h", *(_clamp_i16((tl.x_studs - ox) * 20.0) for tl in lights)))
        buf.extend(struct.pack(f"<{n_lights}h", *(_clamp_i16((tl.z_studs - oz) * 20.0) for tl in lights)))
        buf.extend(struct.pack(f"<{n_lights}H", *(_quantize_yaw(tl.yaw_rad) for tl in lights)))
        buf.extend(struct.pack(f"<{n_lights}H", *(_clamp_u16(tl.node_index, 0) for tl in lights)))
        buf.extend(struct.pack(f"<{n_lights}H", *(_clamp_u16(tl.edge_index, 0) for tl in lights)))
        buf.extend(tl_flags)


def _unpack_graph_section(
    raw: bytes,
    off: int,
    ox: float,
    oz: float,
) -> TileRoadGraph:
    if off + GRAPH_HEADER_SIZE > len(raw):
        return TileRoadGraph()

    (
        n_nodes,
        n_edges,
        n_node_edges,
        n_edge_pts,
        n_turns,
        n_cws,
        n_parked,
        n_lights,
    ) = struct.unpack_from(GRAPH_HEADER_FMT, raw, off)
    off += GRAPH_HEADER_SIZE

    # 2A. Nodes
    nodes: list[TileRoadNode] = []
    if n_nodes > 0:
        n_ids = struct.unpack_from(f"<{n_nodes}I", raw, off); off += 4 * n_nodes
        n_xs = struct.unpack_from(f"<{n_nodes}h", raw, off); off += 2 * n_nodes
        n_zs = struct.unpack_from(f"<{n_nodes}h", raw, off); off += 2 * n_nodes
        n_ctrls = raw[off : off + n_nodes]; off += n_nodes
        n_estarts = struct.unpack_from(f"<{n_nodes}H", raw, off); off += 2 * n_nodes
        n_ecnts = raw[off : off + n_nodes]; off += n_nodes
    else:
        n_ids = n_xs = n_zs = n_ctrls = n_estarts = n_ecnts = ()

    # 2B. Node -> Edge adjacency
    if n_node_edges > 0:
        node_edge_indices = struct.unpack_from(f"<{n_node_edges}H", raw, off)
        off += 2 * n_node_edges
    else:
        node_edge_indices = ()

    for i in range(n_nodes):
        s = n_estarts[i]
        c = n_ecnts[i]
        conn = list(node_edge_indices[s : s + c]) if c > 0 else []
        nodes.append(
            TileRoadNode(
                id=n_ids[i],
                x_studs=ox + n_xs[i] / 20.0,
                z_studs=oz + n_zs[i] / 20.0,
                control_type=n_ctrls[i],
                connected_edges=conn,
            )
        )

    # 2C. Edges
    edges: list[TileRoadEdge] = []
    if n_edges > 0:
        e_ids = struct.unpack_from(f"<{n_edges}I", raw, off); off += 4 * n_edges
        e_from = struct.unpack_from(f"<{n_edges}H", raw, off); off += 2 * n_edges
        e_to = struct.unpack_from(f"<{n_edges}H", raw, off); off += 2 * n_edges
        e_pstarts = struct.unpack_from(f"<{n_edges}H", raw, off); off += 2 * n_edges
        e_pcnts = struct.unpack_from(f"<{n_edges}H", raw, off); off += 2 * n_edges
        e_rclass = raw[off : off + n_edges]; off += n_edges
        e_flags = raw[off : off + n_edges]; off += n_edges
        e_lfwd = raw[off : off + n_edges]; off += n_edges
        e_lbwd = raw[off : off + n_edges]; off += n_edges
        e_lw = struct.unpack_from(f"<{n_edges}H", raw, off); off += 2 * n_edges
        e_spd = raw[off : off + n_edges]; off += n_edges
        e_dens = raw[off : off + n_edges]; off += n_edges
    else:
        e_ids = e_from = e_to = e_pstarts = e_pcnts = e_rclass = e_flags = e_lfwd = e_lbwd = e_lw = e_spd = e_dens = ()

    # 2D. Edge points
    if n_edge_pts > 0:
        pt_xs = struct.unpack_from(f"<{n_edge_pts}h", raw, off); off += 2 * n_edge_pts
        pt_zs = struct.unpack_from(f"<{n_edge_pts}h", raw, off); off += 2 * n_edge_pts
    else:
        pt_xs = pt_zs = ()

    for i in range(n_edges):
        ps = e_pstarts[i]
        pc = e_pcnts[i]
        pts = [(ox + pt_xs[k] / 20.0, oz + pt_zs[k] / 20.0) for k in range(ps, min(n_edge_pts, ps + pc))]
        fl = e_flags[i]
        edges.append(
            TileRoadEdge(
                id=e_ids[i],
                from_node=e_from[i],
                to_node=e_to[i],
                points_studs=pts,
                rclass=e_rclass[i],
                is_oneway=bool(fl & EDGE_FLAG_ONEWAY),
                oneway_backward=bool(fl & EDGE_FLAG_ONEWAY_BACKWARD),
                lanes_forward=e_lfwd[i],
                lanes_backward=e_lbwd[i],
                lane_width_m=e_lw[i] / 100.0,
                speed_limit_kmh=e_spd[i],
                traffic_density=e_dens[i],
                allows_parking=bool(fl & EDGE_FLAG_ALLOWS_PARKING),
                is_bridge=bool(fl & EDGE_FLAG_BRIDGE),
                is_roundabout=bool(fl & EDGE_FLAG_ROUNDABOUT),
                is_link=bool(fl & EDGE_FLAG_LINK),
                is_unpaved=bool(fl & EDGE_FLAG_UNPAVED),
                has_sidewalk=bool(fl & EDGE_FLAG_HAS_SIDEWALK),
            )
        )

    # 2E. Turn restrictions
    turns: list[TileTurnRestriction] = []
    if n_turns > 0:
        t_via = struct.unpack_from(f"<{n_turns}H", raw, off); off += 2 * n_turns
        t_from = struct.unpack_from(f"<{n_turns}H", raw, off); off += 2 * n_turns
        t_to = struct.unpack_from(f"<{n_turns}H", raw, off); off += 2 * n_turns
        t_fl = raw[off : off + n_turns]; off += n_turns
        for i in range(n_turns):
            fl = t_fl[i]
            tr = TileTurnRestriction(
                via_node=t_via[i],
                from_edge=t_from[i],
                to_edge=t_to[i],
                is_prohibited=bool(fl & TURN_FLAG_PROHIBITED),
                from_backward=bool(fl & TURN_FLAG_FROM_BACKWARD),
                to_backward=bool(fl & TURN_FLAG_TO_BACKWARD),
                motor_vehicle_only=bool(fl & TURN_FLAG_MOTOR_ONLY),
            )
            turns.append(tr)
            if tr.via_node < n_nodes:
                nodes[tr.via_node].prohibited_transitions.append(i)

    # 2F. Crosswalks / stop lines
    crosswalks: list[TileCrosswalk] = []
    if n_cws > 0:
        c_xs = struct.unpack_from(f"<{n_cws}h", raw, off); off += 2 * n_cws
        c_zs = struct.unpack_from(f"<{n_cws}h", raw, off); off += 2 * n_cws
        c_yaw = struct.unpack_from(f"<{n_cws}H", raw, off); off += 2 * n_cws
        c_w = struct.unpack_from(f"<{n_cws}H", raw, off); off += 2 * n_cws
        c_node = struct.unpack_from(f"<{n_cws}H", raw, off); off += 2 * n_cws
        c_edge = struct.unpack_from(f"<{n_cws}H", raw, off); off += 2 * n_cws
        c_fl = raw[off : off + n_cws]; off += n_cws
        for i in range(n_cws):
            fl = c_fl[i]
            cw = TileCrosswalk(
                x_studs=ox + c_xs[i] / 20.0,
                z_studs=oz + c_zs[i] / 20.0,
                yaw_rad=(c_yaw[i] / 65536.0) * math.tau,
                width_m=c_w[i] / 100.0,
                node_index=c_node[i],
                edge_index=c_edge[i],
                has_stop_line=bool(fl & CW_FLAG_STOP_LINE),
                has_zebra=bool(fl & CW_FLAG_ZEBRA),
            )
            crosswalks.append(cw)
            if cw.node_index < n_nodes:
                if cw.has_zebra:
                    nodes[cw.node_index].crosswalk_indices.append(i)
                if cw.has_stop_line:
                    nodes[cw.node_index].stop_line_indices.append(i)

    # 2G. Parked slots
    parked: list[TileParkedSlot] = []
    if n_parked > 0:
        p_xs = struct.unpack_from(f"<{n_parked}h", raw, off); off += 2 * n_parked
        p_zs = struct.unpack_from(f"<{n_parked}h", raw, off); off += 2 * n_parked
        p_yaw = struct.unpack_from(f"<{n_parked}H", raw, off); off += 2 * n_parked
        p_edge = struct.unpack_from(f"<{n_parked}H", raw, off); off += 2 * n_parked
        p_fl = raw[off : off + n_parked]; off += n_parked
        for i in range(n_parked):
            fl = p_fl[i]
            parked.append(
                TileParkedSlot(
                    x_studs=ox + p_xs[i] / 20.0,
                    z_studs=oz + p_zs[i] / 20.0,
                    yaw_rad=(p_yaw[i] / 65536.0) * math.tau,
                    edge_index=p_edge[i],
                    side_left=bool(fl & PARK_FLAG_SIDE_LEFT),
                    is_parallel=bool(fl & PARK_FLAG_PARALLEL),
                )
            )

    # 2H. Traffic lights
    lights: list[TileTrafficLight] = []
    if n_lights > 0:
        l_xs = struct.unpack_from(f"<{n_lights}h", raw, off); off += 2 * n_lights
        l_zs = struct.unpack_from(f"<{n_lights}h", raw, off); off += 2 * n_lights
        l_yaw = struct.unpack_from(f"<{n_lights}H", raw, off); off += 2 * n_lights
        l_node = struct.unpack_from(f"<{n_lights}H", raw, off); off += 2 * n_lights
        l_edge = struct.unpack_from(f"<{n_lights}H", raw, off); off += 2 * n_lights
        l_fl = raw[off : off + n_lights]; off += n_lights
        for i in range(n_lights):
            lights.append(
                TileTrafficLight(
                    x_studs=ox + l_xs[i] / 20.0,
                    z_studs=oz + l_zs[i] / 20.0,
                    yaw_rad=(l_yaw[i] / 65536.0) * math.tau,
                    is_cantilever=bool(l_fl[i] & TL_FLAG_CANTILEVER),
                    node_index=l_node[i],
                    edge_index=l_edge[i],
                )
            )

    return TileRoadGraph(
        nodes=nodes,
        edges=edges,
        turn_restrictions=turns,
        crosswalks=crosswalks,
        parked_slots=parked,
        traffic_lights=lights,
    )


def encode_tile_b64(
    tx: int,
    tz: int,
    origin_x_studs: float,
    origin_z_studs: float,
    parts: Iterable[TilePart],
    zstd_level: int = 19,
    road_graph: TileRoadGraph | None = None,
) -> tuple[str, int]:
    """Serializa TileParts (IFC2) e opcionalmente TileRoadGraph (IFC3) em Zstd + Base64."""
    items = list(parts)
    n = len(items)
    magic = MAGIC_V3 if road_graph is not None else MAGIC_V2

    buf = bytearray()
    buf.extend(struct.pack(HEADER_FMT, magic, tx, tz, origin_x_studs, origin_z_studs, n))

    if n > 0:
        t_arr = bytearray(n)
        m_arr = bytearray(n)
        c_arr = bytearray(n)
        f_arr = bytearray(n)
        r_arr = bytearray(n)
        g_arr = bytearray(n)
        b_arr = bytearray(n)

        px_arr = [0] * n
        py_arr = [0] * n
        pz_arr = [0] * n
        sx_arr = [0] * n
        sy_arr = [0] * n
        sz_arr = [0] * n
        yaw_arr = [0] * n

        two_pi = math.tau
        for i, p in enumerate(items):
            t_arr[i] = p.part_type & 0xFF
            m_arr[i] = p.material & 0xFF
            c_arr[i] = p.category & 0xFF
            f_arr[i] = p.flags & 0xFF
            r_arr[i] = _clamp_u8(p.r)
            g_arr[i] = _clamp_u8(p.g)
            b_arr[i] = _clamp_u8(p.b)

            px_arr[i] = _clamp_i16((p.px_studs - origin_x_studs) * 20.0)
            py_arr[i] = _clamp_i16(p.py_studs * 100.0)
            pz_arr[i] = _clamp_i16((p.pz_studs - origin_z_studs) * 20.0)

            sx_arr[i] = _clamp_u16(p.sx_studs * 20.0, 1)
            sy_arr[i] = _clamp_u16(p.sy_studs * 100.0, 1)
            sz_arr[i] = _clamp_u16(p.sz_studs * 20.0, 1)

            yaw_norm = (p.yaw_rad % two_pi) / two_pi
            yaw_arr[i] = int(round(yaw_norm * 65536.0)) & 0xFFFF

        buf.extend(t_arr)
        buf.extend(m_arr)
        buf.extend(c_arr)
        buf.extend(f_arr)
        buf.extend(r_arr)
        buf.extend(g_arr)
        buf.extend(b_arr)

        buf.extend(struct.pack(f"<{n}h", *px_arr))
        buf.extend(struct.pack(f"<{n}h", *py_arr))
        buf.extend(struct.pack(f"<{n}h", *pz_arr))
        buf.extend(struct.pack(f"<{n}H", *sx_arr))
        buf.extend(struct.pack(f"<{n}H", *sy_arr))
        buf.extend(struct.pack(f"<{n}H", *sz_arr))
        buf.extend(struct.pack(f"<{n}H", *yaw_arr))

    if road_graph is not None:
        _pack_graph_section(buf, origin_x_studs, origin_z_studs, road_graph)

    raw = bytes(buf)
    compressed = zstd.compress(raw, level=zstd_level)
    b64 = base64.b64encode(compressed).decode("ascii")
    return b64, len(raw)


def _decode_tile_raw(b64_payload: str) -> tuple[bytes, tuple[int, int, float, float], list[TilePart], TileRoadGraph | None]:
    comp = base64.b64decode(b64_payload)
    raw = zstd.decompress(comp)
    magic, tx, tz, ox, oz, n = struct.unpack_from(HEADER_FMT, raw, 0)
    if magic not in (MAGIC_V2, MAGIC_V3):
        raise ValueError(f"Magic invalido: {magic!r}")

    off = HEADER_SIZE
    t_arr = raw[off : off + n]; off += n
    m_arr = raw[off : off + n]; off += n
    c_arr = raw[off : off + n]; off += n
    f_arr = raw[off : off + n]; off += n
    r_arr = raw[off : off + n]; off += n
    g_arr = raw[off : off + n]; off += n
    b_arr = raw[off : off + n]; off += n

    px_arr = struct.unpack_from(f"<{n}h", raw, off); off += 2 * n
    py_arr = struct.unpack_from(f"<{n}h", raw, off); off += 2 * n
    pz_arr = struct.unpack_from(f"<{n}h", raw, off); off += 2 * n
    sx_arr = struct.unpack_from(f"<{n}H", raw, off); off += 2 * n
    sy_arr = struct.unpack_from(f"<{n}H", raw, off); off += 2 * n
    sz_arr = struct.unpack_from(f"<{n}H", raw, off); off += 2 * n
    yaw_arr = struct.unpack_from(f"<{n}H", raw, off); off += 2 * n

    parts: list[TilePart] = []
    for i in range(n):
        parts.append(
            TilePart(
                part_type=t_arr[i],
                material=m_arr[i],
                category=c_arr[i],
                flags=f_arr[i],
                r=r_arr[i],
                g=g_arr[i],
                b=b_arr[i],
                px_studs=ox + px_arr[i] / 20.0,
                py_studs=py_arr[i] / 100.0,
                pz_studs=oz + pz_arr[i] / 20.0,
                sx_studs=sx_arr[i] / 20.0,
                sy_studs=sy_arr[i] / 100.0,
                sz_studs=sz_arr[i] / 20.0,
                yaw_rad=(yaw_arr[i] / 65536.0) * math.tau,
            )
        )

    graph: TileRoadGraph | None = None
    if magic == MAGIC_V3:
        graph = _unpack_graph_section(raw, off, ox, oz)

    return magic, (tx, tz, ox, oz), parts, graph


def decode_tile_b64(b64_payload: str) -> tuple[tuple[int, int, float, float], list[TilePart]]:
    """Decodifica um blob Base64+Zstd IFC2 ou IFC3 retornando (header, parts) para compatibilidade."""
    _, hdr, parts, _ = _decode_tile_raw(b64_payload)
    return hdr, parts


def decode_tile_with_graph_b64(
    b64_payload: str,
) -> tuple[tuple[int, int, float, float], list[TilePart], TileRoadGraph | None]:
    """Decodifica um blob Base64+Zstd IFC2 ou IFC3 retornando (header, parts, road_graph)."""
    _, hdr, parts, graph = _decode_tile_raw(b64_payload)
    return hdr, parts, graph
