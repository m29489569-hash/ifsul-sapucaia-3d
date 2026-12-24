"""Posiciona as estacoes de data/stations.json em calcadas livres e gera src/shared/StationData.luau.

Uso: python -m tools.city.place_stations
Le os tiles prontos (data/city/*/tiles), entao rode de novo sempre que uma cidade for regerada.
"""

from __future__ import annotations

import json
import math
from pathlib import Path

from shapely import STRtree
from shapely.geometry import Point, Polygon

from tools.city.codec import CAT_BUILDINGS, CAT_GROUND, CAT_ROADS, decode_tile_with_graph_b64

ROOT = Path(__file__).resolve().parents[2]
S = 1 / 0.28
TILE_M = 500.0
LENGTH = 40.0  # studs ao longo da rua
DEPTH = 16.0  # studs para dentro da calcada
SEARCH_M = 420.0
GRID_CITIES = ("sapucaia", "sao_leopoldo", "portao")


def rect(cx: float, cz: float, sx: float, sz: float, yaw: float) -> Polygon:
    """Retangulo no plano XZ com a mesma convencao de CFrame.Angles(0, yaw, 0)."""
    rx, rz = math.cos(yaw), -math.sin(yaw)
    fx, fz = math.sin(yaw), math.cos(yaw)
    pts = []
    for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        pts.append((cx + a * sx / 2 * rx + b * sz / 2 * fx, cz + a * sx / 2 * rz + b * sz / 2 * fz))
    return Polygon(pts)


def load_around(xm: float, zm: float):
    solids: list[Polygon] = []
    roads: list[Polygon] = []
    grounds: list[Polygon] = []
    edges = []
    tx0, tz0 = math.floor(xm / TILE_M), math.floor(zm / TILE_M)
    for city in GRID_CITIES:
        for tx in range(tx0 - 1, tx0 + 2):
            for tz in range(tz0 - 1, tz0 + 2):
                path = ROOT / "data" / "city" / city / "tiles" / f"{tx}_{tz}.b64"
                if not path.exists():
                    continue
                _, parts, graph = decode_tile_with_graph_b64(path.read_text(encoding="ascii"))
                for p in parts:
                    if p.category == CAT_BUILDINGS and p.sy_studs > 1.5:
                        solids.append(rect(p.px_studs, p.pz_studs, p.sx_studs, p.sz_studs, p.yaw_rad))
                    elif p.category == CAT_ROADS and p.sy_studs < 2 and p.sx_studs > 8 and p.sz_studs > 8:
                        roads.append(rect(p.px_studs, p.pz_studs, p.sx_studs, p.sz_studs, p.yaw_rad))
                    elif p.category == CAT_GROUND and p.sx_studs >= 40 and p.sz_studs >= 40:
                        grounds.append(rect(p.px_studs, p.pz_studs, p.sx_studs, p.sz_studs, p.yaw_rad))
                if graph:
                    edges.extend(e for e in graph.edges if not e.is_bridge and not e.is_unpaved)
    return solids, roads, grounds, edges


def place(xm: float, zm: float) -> tuple[float, float, float, float, float] | None:
    solids, roads, grounds, edges = load_around(xm, zm)
    solid_tree, road_tree, ground_tree = STRtree(solids), STRtree(roads), STRtree(grounds)
    ox, oz = xm * S, zm * S
    candidates = []
    for e in edges:
        half = (e.lanes_forward + e.lanes_backward) * e.lane_width_m * 0.5 * S
        for (ax, az), (bx, bz) in zip(e.points_studs, e.points_studs[1:]):
            length = math.hypot(bx - ax, bz - az)
            if length < 30:
                continue
            dx, dz = (bx - ax) / length, (bz - az) / length
            steps = max(1, int(length / 14))
            for k in range(steps + 1):
                t = k / steps
                px, pz = ax + (bx - ax) * t, az + (bz - az) * t
                d = math.hypot(px - ox, pz - oz)
                if d > SEARCH_M * S:
                    continue
                for side in (-1, 1):
                    nx, nz = -dz * side, dx * side
                    for gap in (3.0, 6.0, 10.0):
                        off = half + gap + DEPTH / 2
                        candidates.append((d + gap * 3, px + nx * off, pz + nz * off, -nx, -nz, px, pz))
    candidates.sort(key=lambda c: c[0])
    for _, cx, cz, fx, fz, rx, rz in candidates:
        # LookVector (-Z local) aponta para a rua
        yaw = math.atan2(-fx, -fz)
        foot = rect(cx, cz, LENGTH, DEPTH, yaw)
        clear = foot.buffer(4.0)
        if any(solids[i].intersects(clear) for i in solid_tree.query(clear)):
            continue
        near = foot.buffer(0.8)
        if any(roads[i].intersects(near) for i in road_tree.query(near)):
            continue
        if not any(grounds[i].contains(Point(cx, cz)) for i in ground_tree.query(Point(cx, cz))):
            continue
        return cx / S, cz / S, yaw, rx / S, rz / S
    return None


def main() -> None:
    spec = json.loads((ROOT / "data" / "stations.json").read_text(encoding="utf-8"))
    lines = [
        "--!strict",
        "-- GERADO AUTOMATICAMENTE por tools/city/place_stations.py a partir de data/stations.json",
        "-- NÃO edite manualmente: execute `python -m tools.city.place_stations`.",
        "",
        "export type Station = {",
        "\tid: string,",
        "\tcity: string,",
        "\tname: string,",
        "\tplace: string,",
        "\tcampus: boolean,",
        "\tx: number, -- metros",
        "\tz: number,",
        "\tyaw: number, -- a frente (LookVector) aponta para a rua",
        "}",
        "",
        "local stations: { Station } = {",
    ]
    for st in spec["stations"]:
        x, z, yaw = float(st["xM"]), float(st["zM"]), 0.0
        if not st.get("campus"):
            found = place(x, z)
            if not found:
                raise SystemExit(f"sem calcada livre perto de {st['id']}")
            print(f"{st['id']:16s} a {math.hypot(found[0] - x, found[1] - z):5.0f} m do lugar real")
            x, z, yaw = found[0], found[1], found[2]
        lines.append(
            f'\t{{ id = "{st["id"]}", city = "{st["city"]}", name = "{st["name"]}", place = "{st["place"]}", '
            f"campus = {str(bool(st.get('campus'))).lower()}, x = {x:.2f}, z = {z:.2f}, yaw = {yaw:.4f} }},"
        )
    lines += ["}", "", "return stations", ""]
    (ROOT / "src" / "shared" / "StationData.luau").write_text("\n".join(lines), encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
