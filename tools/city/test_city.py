"""Testes unitarios offline do pipeline tools/city."""

from __future__ import annotations

import base64
import math

import pytest
from shapely.geometry import LineString, Polygon, box

from tools.city.buildings import build_buildings, build_trees
from tools.city.codec import (
    CAT_BUILDINGS,
    CAT_GROUND,
    CAT_ROADS,
    CAT_SIDEWALKS,
    FLAG_COLLIDE,
    FLAG_DETAIL,
    FLAG_SHADOW,
    MAT_ASPHALT,
    MAT_BRICK,
    MAT_CONCRETE,
    MAT_GLASS,
    MAT_GRASS,
    MAT_METAL,
    MAT_NEON,
    MAT_SMOOTH_PLASTIC,
    MAT_WOOD,
    PART_BLOCK,
    PART_CYLINDER,
    PART_WEDGE,
    STUDS_PER_METER,
    TilePart,
    decode_tile_b64,
    encode_tile_b64,
)
from tools.city.project import calibrate_to_campus
from tools.city.roads import build_roads, build_street_furniture


def test_codec_roundtrip_and_zstd_fcs():
    ox, oz = 250.0 * STUDS_PER_METER, -250.0 * STUDS_PER_METER
    sample = [
        TilePart(PART_BLOCK, MAT_ASPHALT, CAT_ROADS, FLAG_COLLIDE | FLAG_SHADOW, 63, 65, 68, ox + 12.5, 0.08, oz - 30.0, 28.0, 0.06, 120.0, 1.23),
        TilePart(PART_CYLINDER, MAT_ASPHALT, CAT_ROADS, FLAG_COLLIDE, 63, 65, 68, ox - 40.0, 0.09, oz + 18.5, 32.0, 0.06, 32.0, 0.0),
        TilePart(PART_WEDGE, MAT_CONCRETE, CAT_BUILDINGS, 0, 168, 88, 62, ox + 5.0, 14.2, oz + 9.0, 20.0, 4.5, 10.0, 4.712),
    ]
    b64, _ = encode_tile_b64(0, -1, ox, oz, sample)
    raw_zst = base64.b64decode(b64)
    # Magic Zstd 0xFD2FB528 little-endian + FHD com Frame_Content_Size presente (bit 5=Single_Segment ou bits 6..7 > 0)
    assert raw_zst[:4] == b"\x28\xb5\x2f\xfd"
    fhd = raw_zst[4]
    assert (fhd & 0x20) != 0 or (fhd >> 6) > 0

    hdr, decoded = decode_tile_b64(b64)
    assert hdr[0] == 0 and hdr[1] == -1
    assert len(decoded) == 3
    for a, b in zip(sample, decoded):
        assert a.part_type == b.part_type
        assert a.material == b.material
        assert a.category == b.category
        assert a.flags == b.flags
        assert (a.r, a.g, a.b) == (b.r, b.g, b.b)
        assert abs(a.px_studs - b.px_studs) < 0.06
        assert abs(a.py_studs - b.py_studs) < 0.02
        assert abs(a.pz_studs - b.pz_studs) < 0.06
        assert abs(a.yaw_rad - b.yaw_rad) < 0.002


def test_calibration_recovers_synthetic_offset():
    campus_streets = [
        {"name": "Avenida Copacabana", "points": [[-80.0, -100.0], [-80.0, 100.0]], "width": 7.5},
        {"name": "Rua Palestina", "points": [[40.0, -120.0], [60.0, 120.0]], "width": 8.0},
        {"name": "Rua João Rodrigues", "points": [[-100.0, 140.0], [100.0, 120.0]], "width": 9.0},
    ]
    # Simula Overture deslocado por (+3.2m, -2.4m)
    dx_err, dz_err = 3.2, -2.4
    ov_roads = [
        {"name": "Avenida Copacabana", "geom": LineString([(-80.0 + dx_err, -100.0 + dz_err), (-80.0 + dx_err, 100.0 + dz_err)])},
        {"name": "Rua Palestina", "geom": LineString([(40.0 + dx_err, -120.0 + dz_err), (60.0 + dx_err, 120.0 + dz_err)])},
        {"name": "Rua Joao Rodrigues", "geom": LineString([(-100.0 + dx_err, 140.0 + dz_err), (100.0 + dx_err, 120.0 + dz_err)])},
    ]
    cal = calibrate_to_campus(ov_roads, campus_streets)
    assert abs(cal.dx_m - (-dx_err)) < 0.15
    assert abs(cal.dz_m - (-dz_err)) < 0.15
    assert cal.rms_residual_m < 0.1


def test_roads_conflation_and_sidewalks_no_campus_overlap():
    campus_data = {
        "perimeter": [[-40.0, -40.0], [40.0, -40.0], [40.0, 40.0], [-40.0, 40.0]],
        "streets": [
            {"name": "Avenida Copacabana", "width": 8.0, "points": [[-60.0, -100.0], [-60.0, 100.0]]},
        ],
        "driveways": [],
    }
    boundary = box(-300, -300, 300, 300)
    roads = [
        # Cruzamento em X fora do campus + trecho cruzando o campus + trecho duplicado na ancora
        {"id": "r1", "class": "primary", "name": "Avenida Copacabana", "is_tunnel": False, "width": None, "surface": "asphalt", "geom": LineString([(-60.0, -100.0), (-60.0, 100.0)])},
        {"id": "r2", "class": "residential", "name": "Rua Lateral", "is_tunnel": False, "width": None, "surface": "asphalt", "geom": LineString([(-180.0, 0.0), (-60.0, 0.0)])},
        {"id": "r3", "class": "secondary", "name": "Cruzamento Leste A", "is_tunnel": False, "width": None, "surface": "asphalt", "geom": LineString([(100.0, -80.0), (100.0, 80.0)])},
        {"id": "r4", "class": "secondary", "name": "Cruzamento Leste B", "is_tunnel": False, "width": None, "surface": "asphalt", "geom": LineString([(60.0, 0.0), (160.0, 0.0)])},
        {"id": "r5", "class": "residential", "name": "Rua Invasora", "is_tunnel": False, "width": None, "surface": "asphalt", "geom": LineString([(-20.0, 0.0), (20.0, 0.0)])},
    ]
    out = build_roads(roads, boundary, campus_data)
    assert out.stats["dropped_duplicate_anchor"] >= 1
    assert out.stats["segments"] >= 3

    campus_poly = Polygon(campus_data["perimeter"])
    for p in out.parts:
        pt_m = (p.px_studs / STUDS_PER_METER, p.pz_studs / STUDS_PER_METER)
        from shapely.geometry import Point
        assert not campus_poly.contains(Point(pt_m))

    # Calcadas nao devem ficar dentro do miolo do cruzamento (100, 0)
    sw_near_cross = [
        p for p in out.parts
        if p.category == CAT_SIDEWALKS
        and math.hypot(p.px_studs / STUDS_PER_METER - 100.0, p.pz_studs / STUDS_PER_METER - 0.0) < 3.5
    ]
    assert len(sw_near_cross) == 0


def test_buildings_obb_and_l_shape():
    boundary = box(-300, -300, 300, 300)
    campus_poly = box(-40, -40, 40, 40)
    road_clear = Polygon()

    rect_house = box(60, 60, 72, 68)  # 12x8 = 96 m2 -> 1 body + 2 roof wedges
    l_shape = Polygon([(100, 100), (130, 100), (130, 112), (112, 112), (112, 130), (100, 130)])  # 576 m2 L-shape
    tiny_shed = box(50, 50, 52, 52)  # 4 m2 -> descartado

    recs = [
        {"id": "b1", "class": "residential", "subtype": "residential", "height": None, "num_floors": None, "geom": rect_house},
        {"id": "b2", "class": "commercial", "subtype": "commercial", "height": 9.0, "num_floors": None, "geom": l_shape},
        {"id": "b3", "class": "outbuilding", "subtype": None, "height": None, "num_floors": None, "geom": tiny_shed},
    ]
    parts, polys, stats = build_buildings(recs, boundary, campus_poly, road_clear, {})
    assert stats["kept_buildings"] == 2
    assert stats["dropped_small"] == 1
    assert len(polys) >= 2
    assert len(parts) >= 5

    # Casa tem 1 porta MAT_WOOD + 1..3 janelas MAT_GLASS (42,62,82), sem fita azul SmoothPlastic
    house_parts = [p for p in parts if p.px_studs / STUDS_PER_METER < 85.0]
    doors = [p for p in house_parts if p.material == MAT_WOOD and (p.flags & FLAG_DETAIL)]
    h_wins = [p for p in house_parts if p.material == MAT_GLASS and (p.r, p.g, p.b) == (42, 62, 82) and (p.flags & FLAG_DETAIL)]
    blue_bands = [p for p in house_parts if p.material == MAT_SMOOTH_PLASTIC and (p.r, p.g, p.b) == (52, 78, 104)]
    assert len(doors) == 1
    assert 1 <= len(h_wins) <= 3
    assert len(blue_bands) == 0

    # Comercial tem janelas MAT_GLASS + lajes finas de concreto com FLAG_DETAIL
    comm_parts = [p for p in parts if p.px_studs / STUDS_PER_METER >= 85.0]
    c_wins = [p for p in comm_parts if p.material == MAT_GLASS and (p.flags & FLAG_DETAIL)]
    c_slabs = [p for p in comm_parts if p.material == MAT_CONCRETE and (p.flags & FLAG_DETAIL) and abs(p.sy_studs / STUDS_PER_METER - 0.18) < 0.02]
    assert len(c_wins) >= 3
    assert len(c_slabs) >= 2


def test_trees_avoid_campus_roads_and_buildings():
    boundary = box(-250, -250, 250, 250)
    campus_poly = box(-50, -50, 50, 50)
    road_poly = box(-250, -8, 250, 8)
    bld_polys = [box(80, 80, 120, 120)]

    tparts, tstats = build_trees(
        boundary_xz=boundary,
        campus_poly=campus_poly,
        road_clearance_poly=[road_poly],
        building_polys=bld_polys,
        max_trees_per_tile=80,
    )
    assert tstats["trees"] > 10
    assert tstats["tree_parts"] == tstats["trees"] * 2
    for tp in tparts:
        assert tp.category == CAT_GROUND
        assert (tp.flags & FLAG_DETAIL) != 0
        assert tp.material in (MAT_WOOD, MAT_GRASS)
        x_m = tp.px_studs / STUDS_PER_METER
        z_m = tp.pz_studs / STUDS_PER_METER
        from shapely.geometry import Point
        pt = Point(x_m, z_m)
        assert not campus_poly.contains(pt)
        assert not road_poly.contains(pt)
        assert not bld_polys[0].contains(pt)


def test_brick_material_roundtrip():
    ox, oz = 0.0, 0.0
    p = TilePart(PART_BLOCK, MAT_BRICK, CAT_BUILDINGS, FLAG_COLLIDE, 172, 98, 74, 10.0, 5.0, 10.0, 12.0, 10.0, 12.0, 0.0)
    b64, _ = encode_tile_b64(0, 0, ox, oz, [p])
    _, dec = decode_tile_b64(b64)
    assert dec[0].material == MAT_BRICK


def test_u_shaped_and_oblique_buildings_never_overlap_road_or_sidewalk():
    from shapely import affinity

    campus_data = {
        "perimeter": [[-20.0, -20.0], [20.0, -20.0], [20.0, 20.0], [-20.0, 20.0]],
        "streets": [],
        "driveways": [],
    }
    boundary = box(-300, -300, 300, 300)
    roads = [
        {
            "id": "r_culdesac",
            "class": "residential",
            "name": "Rua Sem Saida",
            "is_tunnel": False,
            "width": None,
            "surface": "asphalt",
            "geom": LineString([(60.0, 0.0), (110.0, 0.0)]),
        },
        {
            "id": "r_diag",
            "class": "tertiary",
            "name": "Rua Obliqua",
            "is_tunnel": False,
            "width": None,
            "surface": "asphalt",
            "geom": LineString([(-140.0, 120.0), (-80.0, 60.0)]),
        },
    ]
    rout = build_roads(roads, boundary, campus_data)

    # Edificio em U de ~160 m2 abracando a ponta da rua sem saida (110, 0)
    u_poly = Polygon([
        (95, -12), (122, -12), (122, 12), (95, 12),
        (95, 6), (116, 6), (116, -6), (95, -6),
    ])
    # Casa obliqua de ~190 m2 colada na rua diagonal
    oblique_poly = affinity.rotate(box(-118, 86, -100, 96), -45, origin=(-109, 91))

    recs = [
        {"id": "u_bld", "class": "residential", "subtype": "residential", "height": None, "num_floors": None, "geom": u_poly},
        {"id": "ob_bld", "class": "residential", "subtype": "residential", "height": None, "num_floors": None, "geom": oblique_poly},
    ]
    bparts, _, _ = build_buildings(
        recs,
        boundary,
        Polygon(campus_data["perimeter"]),
        rout.road_clearance_geoms,
        {},
        extra_road_parts=rout.parts,
        anchor_streets=campus_data["streets"],
    )

    def to_poly(p):
        if p.part_type == PART_CYLINDER:
            from shapely.geometry import Point
            return Point(p.px_studs, p.pz_studs).buffer(max(p.sx_studs, p.sz_studs) * 0.5)
        b = box(-p.sx_studs * 0.5, -p.sz_studs * 0.5, p.sx_studs * 0.5, p.sz_studs * 0.5)
        return affinity.translate(affinity.rotate(b, -math.degrees(p.yaw_rad), origin=(0, 0)), xoff=p.px_studs, yoff=p.pz_studs)

    road_polys = [to_poly(p) for p in rout.parts if p.category in (CAT_ROADS, CAT_SIDEWALKS) and p.flags != 0]
    for bp in bparts:
        bpoly = to_poly(bp)
        assert not any(rp.intersects(bpoly) for rp in road_polys)


def test_sync_city_map_data_generates_valid_luau_module(tmp_path):
    from tools.city.sync_city_map_data import generate_city_map_data

    out_file = tmp_path / "CityMapData.luau"
    stats = generate_city_map_data(out_file)
    assert out_file.exists()
    content = out_file.read_text(encoding="utf-8")
    assert stats["bytes"] < 210_000
    assert stats["landmarks"] >= 20
    assert stats["streets"] >= 300
    assert stats["highways_segs"] >= 200
    assert 'id = "sapucaia"' in content
    assert 'id = "sao_leopoldo"' in content
    assert 'id = "portao"' in content
    assert "CityMapData.World" in content
    assert "CityMapData.Basemap" in content
    assert "rbxassetid://" in content
    assert "CityMapData.Roads" in content
    assert "return CityMapData" in content


def test_crosswalks_streetlights_and_street_trees_no_overlap():
    from shapely.geometry import Point
    from shapely.ops import unary_union
    from tools.city.build_city import _enforce_tile_budget

    campus_data = {
        "perimeter": [[-30.0, -30.0], [30.0, -30.0], [30.0, 30.0], [-30.0, 30.0]],
        "streets": [],
        "driveways": [],
    }
    boundary = box(-300, -300, 300, 300)
    roads = [
        {"id": "a1", "class": "secondary", "name": "Av Norte-Sul", "is_tunnel": False, "width": 8.0, "surface": "asphalt", "geom": LineString([(100.0, -120.0), (100.0, 120.0)])},
        {"id": "a2", "class": "residential", "name": "Rua Leste-Oeste", "is_tunnel": False, "width": 7.0, "surface": "asphalt", "geom": LineString([(40.0, 0.0), (160.0, 0.0)])},
        # Via nao pavimentada e segmento curto nao devem gerar faixas nem postes
        {"id": "a3", "class": "track", "name": "Estrada Terra", "is_tunnel": False, "width": 5.0, "surface": "dirt", "geom": LineString([(-150.0, -100.0), (-150.0, 100.0)])},
    ]
    rout = build_roads(roads, boundary, campus_data)
    xwalk_bars = [
        p for p in rout.parts
        if p.category == CAT_ROADS
        and p.material == MAT_SMOOTH_PLASTIC
        and (p.flags & FLAG_DETAIL)
        and (p.r, p.g, p.b) == (245, 245, 240)
    ]
    assert rout.stats["crosswalk_bars"] == len(xwalk_bars)
    assert len(xwalk_bars) >= 12

    # Predio colado na calcada leste de Av Norte-Sul para testar desvio de postes e arvores
    bld_polys = [box(106.0, 20.0, 125.0, 80.0)]
    fparts, fstats = build_street_furniture(rout, boundary, bld_polys)
    assert fstats["streetlights"] >= 4
    assert fstats["street_trees"] >= 4

    poles = [p for p in fparts if p.category == CAT_ROADS and p.material == MAT_METAL and p.part_type == PART_CYLINDER]
    lamps = [p for p in fparts if p.category == CAT_ROADS and p.material == MAT_NEON and p.part_type == PART_BLOCK and (p.r, p.g, p.b) == (255, 235, 190)]
    trunks = [p for p in fparts if p.category == CAT_GROUND and p.material == MAT_WOOD]
    canopies = [p for p in fparts if p.category == CAT_GROUND and p.material == MAT_GRASS and (p.flags & FLAG_SHADOW)]
    assert len(poles) == len(lamps) == fstats["streetlights"]
    assert len(trunks) == len(canopies) == fstats["street_trees"]

    clearance_union = unary_union(rout.road_clearance_geoms)
    bld_union = unary_union(bld_polys)
    for p in poles:
        assert (p.flags & FLAG_DETAIL) != 0
        pt = Point(p.px_studs / STUDS_PER_METER, p.pz_studs / STUDS_PER_METER)
        assert not bld_union.contains(pt)

    for tr in trunks:
        assert (tr.flags & FLAG_DETAIL) != 0
        pt = Point(tr.px_studs / STUDS_PER_METER, tr.pz_studs / STUDS_PER_METER)
        assert not clearance_union.intersects(pt.buffer(0.5))
        assert not bld_union.intersects(pt.buffer(0.5))

    # Orcamento: descarta FLAG_DETAIL antes de remover predios
    bld_core = TilePart(PART_BLOCK, MAT_CONCRETE, CAT_BUILDINGS, FLAG_COLLIDE, 200, 200, 200, 0.0, 5.0, 0.0, 10.0, 10.0, 10.0, 0.0)
    bloated = [bld_core] * 50 + fparts + xwalk_bars
    trimmed = _enforce_tile_budget(bloated, max_parts=50)
    assert len(trimmed) == 50
    assert all(p.category == CAT_BUILDINGS for p in trimmed)


# ---------------------------------------------------------------------------
# Testes de normalizacao enriquecida (fetch.py)
# ---------------------------------------------------------------------------


def test_fetch_speed_limits_units_headings_and_modes():
    from tools.city.fetch import normalize_speed_limits

    raw = [
        {"max_speed": {"value": 30, "unit": "mph"}, "when": {"heading": "forward", "mode": ["car"]}},
        {"max_speed": {"value": 60, "unit": "km/h"}, "when": {"heading": "backward"}},
        {"max_speed": {"value": 10, "unit": "m/s"}, "when": {"mode": ["bicycle"]}},
        {"max_speed": {"value": 50, "unit": "km/h"}, "min_speed": {"value": 20, "unit": "km/h"}},
        {"max_speed": {"value": -5, "unit": "km/h"}},
    ]
    entries, primary, eff_fwd, eff_bwd = normalize_speed_limits(raw)
    assert len(entries) == 4
    assert math.isclose(eff_fwd, round(30 * 1.609344, 2), abs_tol=0.01)
    assert math.isclose(eff_bwd, 60.0, abs_tol=0.01)
    assert math.isclose(primary, eff_fwd, abs_tol=0.01)
    # Bicycle-only m/s entry was recorded (36.0 km/h) but ignored for motor vehicle primary speed
    assert any(math.isclose(e["max_kmh"], 36.0, abs_tol=0.01) for e in entries)

    # Fallback when "both" applies to both directions
    entries2, primary2, fwd2, bwd2 = normalize_speed_limits([{"max_speed": {"value": 45, "unit": "mph"}}])
    assert len(entries2) == 1
    assert math.isclose(primary2, round(45 * 1.609344, 2), abs_tol=0.01)
    assert fwd2 == bwd2 == primary2

    assert normalize_speed_limits(None) == ([], None, None, None)


def test_fetch_access_restrictions_oneway_and_motor_access():
    from tools.city.fetch import normalize_access_restrictions

    # Denied backward -> forward oneway
    fwd = normalize_access_restrictions([
        {"access_type": "denied", "when": {"heading": "backward"}},
    ])
    assert fwd["is_oneway"] is True
    assert fwd["oneway_direction"] == "forward"
    assert fwd["allows_motor_vehicle"] is True

    # Denied forward -> backward oneway
    bwd = normalize_access_restrictions([
        {"access_type": "denied", "when": {"heading": "forward", "mode": ["motor_vehicle"]}},
    ])
    assert bwd["is_oneway"] is True
    assert bwd["oneway_direction"] == "backward"

    # Allowed forward only -> forward oneway
    allowed_fwd = normalize_access_restrictions([
        {"access_type": "allowed", "when": {"heading": "forward"}},
    ])
    assert allowed_fwd["is_oneway"] is True
    assert allowed_fwd["oneway_direction"] == "forward"

    # Temporal / partial span (<0.75) should NOT infer permanent oneway
    partial = normalize_access_restrictions([
        {"access_type": "denied", "when": {"heading": "backward", "during": "Mo-Fr 07:00-09:00"}},
        {"access_type": "denied", "when": {"heading": "backward"}, "between": [0.1, 0.4]},
    ])
    assert partial["is_oneway"] is False
    assert partial["oneway_direction"] is None

    # General denied + private recognized flag
    priv = normalize_access_restrictions([
        {"access_type": "denied", "when": {"recognized": ["as_private"]}},
    ])
    assert priv["allows_motor_vehicle"] is False
    assert priv["is_private"] is True

    # Missing / None fallback
    empty = normalize_access_restrictions(None)
    assert empty == {
        "rules": [],
        "is_oneway": False,
        "oneway_direction": None,
        "allows_motor_vehicle": True,
        "is_private": False,
    }


def test_fetch_prohibited_transitions_subclass_flags_and_lanes():
    from tools.city.fetch import (
        estimate_lanes,
        normalize_connectors,
        normalize_prohibited_transitions,
        normalize_road_flags,
        normalize_subclass,
    )

    conns = normalize_connectors([
        {"connector_id": "c2", "at": 1.2},
        {"connector_id": "c1", "at": 0.0},
        {"connector_id": None, "at": 0.5},
    ])
    assert conns == [{"connector_id": "c1", "at": 0.0}, {"connector_id": "c2", "at": 1.0}]

    pts = normalize_prohibited_transitions([
        {
            "sequence": [{"connector_id": "c1", "segment_id": "s2"}],
            "final_heading": "FORWARD",
            "when": {"heading": "BACKWARD", "mode": ["car"], "during": "07:00-19:00"},
            "between": [0.0, 1.0],
        },
        {"sequence": []},  # invalid, skipped
    ])
    assert len(pts) == 1
    assert pts[0]["sequence"] == [{"connector_id": "c1", "segment_id": "s2"}]
    assert pts[0]["final_heading"] == "forward"
    assert pts[0]["when"]["heading"] == "backward"
    assert pts[0]["when"]["mode"] == ["car"]

    sub, sub_rules = normalize_subclass(None, [{"value": "link", "between": [0.0, 1.0]}])
    assert sub == "link"
    assert len(sub_rules) == 1

    flags = normalize_road_flags(
        [{"values": ["is_bridge"]}],
        [{"value": -1}],
        "motorway_link",
        sub,
        sub_rules,
    )
    assert flags["is_bridge"] is True
    assert flags["is_tunnel"] is True
    assert flags["is_link"] is True
    assert flags["is_roundabout"] is False

    rb_flags = normalize_road_flags(None, None, "residential", "roundabout", [])
    assert rb_flags["is_roundabout"] is True

    # Lane estimation
    assert estimate_lanes("primary", 10.5, is_oneway=True, oneway_direction="forward") == (3, 0, 3.5)
    assert estimate_lanes("secondary", 6.8, is_oneway=True, oneway_direction="backward") == (0, 2, 3.4)
    assert estimate_lanes("primary", None, is_oneway=True, is_link=True) == (1, 0, 9.0)
    assert estimate_lanes("residential", None, is_oneway=False) == (1, 1, 3.5)
    assert estimate_lanes("motorway", 14.0, is_oneway=False) == (2, 2, 3.5)


def test_fetch_missing_columns_parquet_fallback(tmp_path):
    import pyarrow as pa
    import pyarrow.parquet as pq
    from shapely import wkb as shapely_wkb
    from tools.city.fetch import fetch_city_data

    origin_lat, origin_lon = -29.8151, -51.156

    def approx_xz_to_lonlat(x: float, z: float) -> tuple[float, float]:
        return (origin_lon + x / 96650.0, origin_lat - z / 110850.0)

    # Build minimal segments & buildings parquets omitting optional enriched columns
    p0_lon, p0_lat = approx_xz_to_lonlat(-50.0, 0.0)
    p1_lon, p1_lat = approx_xz_to_lonlat(50.0, 0.0)
    seg_wkb = shapely_wkb.dumps(LineString([(p0_lon, p0_lat), (p1_lon, p1_lat)]))

    b_pts = [approx_xz_to_lonlat(x, z) for x, z in [(20.0, 20.0), (35.0, 20.0), (35.0, 35.0), (20.0, 35.0), (20.0, 20.0)]]
    bld_wkb = shapely_wkb.dumps(Polygon(b_pts))

    cache_dir = tmp_path / "synth_city"
    cache_dir.mkdir(parents=True, exist_ok=True)
    pq.write_table(
        pa.table({
            "id": ["seg-1", "seg-nonroad"],
            "subtype": ["road", "water"],
            "class": ["residential", "river"],
            "geometry": [seg_wkb, seg_wkb],
        }),
        cache_dir / "segments.parquet",
    )
    pq.write_table(
        pa.table({
            "id": ["bld-1"],
            "geometry": [bld_wkb],
        }),
        cache_dir / "buildings.parquet",
    )

    boundary, roads, blds = fetch_city_data(
        city_id="synth_city",
        city_cfg={"center": [origin_lat, origin_lon], "radius_m": 300},
        origin_lat=origin_lat,
        origin_lon=origin_lon,
        cache_root=tmp_path,
    )
    assert not boundary.is_empty
    assert len(roads) == 1
    r = roads[0]
    assert r["id"] == "seg-1"
    assert r["connectors"] == []
    assert r["speed_limit_kmh"] is None
    assert r["is_oneway"] is False
    assert r["allows_motor_vehicle"] is True
    assert r["prohibited_transitions"] == []
    assert r["lanes_forward"] == 1 and r["lanes_backward"] == 1
    assert len(blds) == 1
    assert blds[0]["id"] == "bld-1"
    assert blds[0]["height"] is None


# ---------------------------------------------------------------------------
# Testes do codec IFC2 / IFC3 (codec.py)
# ---------------------------------------------------------------------------


def test_codec_ifc2_backward_compat_and_ifc3_full_graph_roundtrip():
    from tools.city.codec import (
        MAGIC_V2,
        MAGIC_V3,
        NODE_CONTROL_PRIORITY,
        NODE_CONTROL_SIGNALIZED,
        NODE_CONTROL_TILE_BORDER,
        RCLASS_PRIMARY,
        RCLASS_RESIDENTIAL,
        TileCrosswalk,
        TileParkedSlot,
        TileRoadEdge,
        TileRoadGraph,
        TileRoadNode,
        TileTrafficLight,
        TileTurnRestriction,
        border_node_id,
        decode_tile_b64,
        decode_tile_with_graph_b64,
        encode_tile_b64,
    )

    ox, oz = 250.0 * STUDS_PER_METER, 250.0 * STUDS_PER_METER
    sample_part = TilePart(PART_BLOCK, MAT_ASPHALT, CAT_ROADS, FLAG_COLLIDE, 63, 65, 68, ox + 10.0, 0.08, oz - 15.0, 25.0, 0.06, 80.0, 0.75)

    # 1) IFC2 legacy (road_graph=None)
    b64_v2, _ = encode_tile_b64(0, 0, ox, oz, [sample_part], road_graph=None)
    from compression import zstd
    raw_v2 = zstd.decompress(base64.b64decode(b64_v2))
    assert raw_v2[:4] == MAGIC_V2
    hdr2, parts2 = decode_tile_b64(b64_v2)
    assert hdr2[:2] == (0, 0) and len(parts2) == 1
    _, parts2_g, graph2 = decode_tile_with_graph_b64(b64_v2)
    assert len(parts2_g) == 1
    assert graph2 is None

    # 2) IFC3 full graph roundtrip (with auto-adjacency when connected_edges left empty)
    n0_id = border_node_id(ox - 250.0 * STUDS_PER_METER, oz)
    graph = TileRoadGraph(
        nodes=[
            TileRoadNode(id=n0_id, x_studs=ox - 250.0 * STUDS_PER_METER, z_studs=oz, control_type=NODE_CONTROL_TILE_BORDER),
            TileRoadNode(id=1002, x_studs=ox, z_studs=oz, control_type=NODE_CONTROL_SIGNALIZED),
            TileRoadNode(id=1003, x_studs=ox + 120.0, z_studs=oz + 90.0, control_type=NODE_CONTROL_PRIORITY),
        ],
        edges=[
            TileRoadEdge(
                id=5001,
                from_node=0,
                to_node=1,
                points_studs=[(ox - 250.0 * STUDS_PER_METER, oz), (ox - 100.0, oz + 5.0), (ox, oz)],
                rclass=RCLASS_PRIMARY,
                is_oneway=True,
                oneway_backward=False,
                lanes_forward=2,
                lanes_backward=0,
                lane_width_m=3.15,
                speed_limit_kmh=60,
                traffic_density=190,
                allows_parking=True,
                is_bridge=False,
                is_roundabout=False,
                is_link=False,
                is_unpaved=False,
                has_sidewalk=True,
            ),
            TileRoadEdge(
                id=5002,
                from_node=1,
                to_node=2,
                points_studs=[(ox, oz), (ox + 120.0, oz + 90.0)],
                rclass=RCLASS_RESIDENTIAL,
                is_oneway=True,
                oneway_backward=True,
                lanes_forward=0,
                lanes_backward=1,
                lane_width_m=3.5,
                speed_limit_kmh=30,
                traffic_density=55,
                allows_parking=False,
                is_bridge=True,
                is_roundabout=False,
                is_link=True,
                is_unpaved=True,
                has_sidewalk=False,
            ),
        ],
        turn_restrictions=[
            TileTurnRestriction(via_node=1, from_edge=0, to_edge=1, is_prohibited=True, from_backward=False, to_backward=True, motor_vehicle_only=True),
        ],
        crosswalks=[
            TileCrosswalk(x_studs=ox - 20.0, z_studs=oz, yaw_rad=1.57, width_m=8.5, node_index=1, edge_index=0, has_stop_line=True, has_zebra=True),
        ],
        parked_slots=[
            TileParkedSlot(x_studs=ox - 60.0, z_studs=oz + 12.0, yaw_rad=0.25, edge_index=0, side_left=True, is_parallel=True),
        ],
        traffic_lights=[
            TileTrafficLight(x_studs=ox - 18.0, z_studs=oz + 14.0, yaw_rad=3.14, is_cantilever=True, node_index=1, edge_index=0),
        ],
    )
    b64_v3, raw_bytes = encode_tile_b64(0, 0, ox, oz, [sample_part], road_graph=graph)
    raw_v3 = zstd.decompress(base64.b64decode(b64_v3))
    assert raw_v3[:4] == MAGIC_V3
    assert raw_bytes == len(raw_v3)

    # Legacy decode_tile_b64 must still decode IFC3 parts cleanly
    _, legacy_parts = decode_tile_b64(b64_v3)
    assert len(legacy_parts) == 1

    hdr3, parts3, dec_g = decode_tile_with_graph_b64(b64_v3)
    assert hdr3[:2] == (0, 0) and len(parts3) == 1
    assert dec_g is not None
    assert len(dec_g.nodes) == 3
    assert dec_g.nodes[0].id == n0_id
    assert dec_g.nodes[0].control_type == NODE_CONTROL_TILE_BORDER
    assert dec_g.nodes[1].control_type == NODE_CONTROL_SIGNALIZED
    assert dec_g.nodes[1].connected_edges == [0, 1]
    assert dec_g.nodes[1].crosswalk_indices == [0]
    assert dec_g.nodes[1].stop_line_indices == [0]
    assert dec_g.nodes[1].prohibited_transitions == [0]

    assert len(dec_g.edges) == 2
    e0, e1 = dec_g.edges
    assert e0.id == 5001 and e0.rclass == RCLASS_PRIMARY
    assert e0.is_oneway and not e0.oneway_backward
    assert (e0.lanes_forward, e0.lanes_backward) == (2, 0)
    assert math.isclose(e0.lane_width_m, 3.15, abs_tol=0.02)
    assert e0.speed_limit_kmh == 60 and e0.traffic_density == 190
    assert e0.allows_parking is True and e0.has_sidewalk is True
    assert len(e0.points_studs) == 3
    assert abs(e0.points_studs[1][0] - (ox - 100.0)) < 0.06
    assert abs(e0.points_studs[1][1] - (oz + 5.0)) < 0.06

    assert e1.is_oneway and e1.oneway_backward
    assert (e1.lanes_forward, e1.lanes_backward) == (0, 1)
    assert e1.is_bridge and e1.is_link and e1.is_unpaved and not e1.has_sidewalk

    assert len(dec_g.turn_restrictions) == 1
    tr = dec_g.turn_restrictions[0]
    assert (tr.via_node, tr.from_edge, tr.to_edge) == (1, 0, 1)
    assert tr.is_prohibited and not tr.from_backward and tr.to_backward and tr.motor_vehicle_only

    assert len(dec_g.crosswalks) == 1
    cw = dec_g.crosswalks[0]
    assert abs(cw.x_studs - (ox - 20.0)) < 0.06
    assert abs(cw.yaw_rad - 1.57) < 0.002
    assert math.isclose(cw.width_m, 8.5, abs_tol=0.02)

    assert len(dec_g.parked_slots) == 1
    pk = dec_g.parked_slots[0]
    assert pk.side_left is True and pk.is_parallel is True
    assert abs(pk.yaw_rad - 0.25) < 0.002

    assert len(dec_g.traffic_lights) == 1
    tl = dec_g.traffic_lights[0]
    assert tl.is_cantilever is True
    assert (tl.node_index, tl.edge_index) == (1, 0)


# ---------------------------------------------------------------------------
# Testes do grafo viario topologico (roads.py)
# ---------------------------------------------------------------------------


def test_roads_graph_metadata_oneway_rhd_parking_lights_and_turns():
    from shapely.geometry import Point
    from shapely.ops import unary_union
    from tools.city.codec import (
        NODE_CONTROL_PRIORITY,
        NODE_CONTROL_ROUNDABOUT,
        NODE_CONTROL_SIGNALIZED,
        RCLASS_PRIMARY,
        RCLASS_RESIDENTIAL,
    )
    from tools.city.roads import CAR_HALF_WIDTH_M, CAR_LANE_CLEARANCE_M

    campus_data = {
        "perimeter": [[-20.0, -20.0], [20.0, -20.0], [20.0, 20.0], [-20.0, 20.0]],
        "streets": [],
        "driveways": [],
    }
    boundary = box(-400, -400, 400, 400)
    roads = [
        # Primary arterial (2-way) crossing a wide oneway residential and a narrow residential
        {
            "id": "arterial_ns",
            "class": "primary",
            "name": "Av Principal",
            "is_tunnel": False,
            "width": 10.0,
            "surface": "asphalt",
            "speed_limit_kmh": 60.0,
            "is_oneway": False,
            "oneway_direction": None,
            "connectors": [
                {"connector_id": "c_start", "at": 0.0},
                {"connector_id": "c_main", "at": 0.5},
                {"connector_id": "c_end", "at": 1.0},
            ],
            "prohibited_transitions": [
                {
                    "sequence": [{"connector_id": "c_main", "segment_id": "res_oneway_ew"}],
                    "final_heading": "forward",
                    "when": {"heading": "forward", "mode": ["car"]},
                }
            ],
            "geom": LineString([(120.0, -200.0), (120.0, 200.0)]),
        },
        # Wide oneway residential -> 1 lane + allows_parking=True + parked slots clear of driving lane
        {
            "id": "res_oneway_ew",
            "class": "residential",
            "name": "Rua Mao Unica",
            "is_tunnel": False,
            "width": 7.0,
            "surface": "asphalt",
            "is_oneway": True,
            "oneway_direction": "forward",
            "connectors": [
                {"connector_id": "c_w", "at": 0.0},
                {"connector_id": "c_main", "at": 0.5},
                {"connector_id": "c_e", "at": 1.0},
            ],
            "geom": LineString([(20.0, 0.0), (220.0, 0.0)]),
        },
        # Narrow service road -> no parking, priority node when meeting higher class
        {
            "id": "svc_narrow",
            "class": "service",
            "name": "Beco Servico",
            "is_tunnel": False,
            "width": 4.5,
            "surface": "asphalt",
            "is_oneway": False,
            "is_private": True,
            "geom": LineString([(20.0, 100.0), (120.0, 100.0)]),
        },
        # Roundabout segment
        {
            "id": "rb_1",
            "class": "secondary",
            "name": "Rotatoria",
            "is_tunnel": False,
            "width": 8.0,
            "surface": "asphalt",
            "is_roundabout": True,
            "geom": LineString([(-180.0, -100.0), (-150.0, -100.0), (-150.0, -130.0)]),
        },
    ]
    rout = build_roads(roads, boundary, campus_data, tile_size_m=500.0)
    g = rout.global_graph
    assert len(g.nodes) >= 6
    assert len(g.edges) >= 5

    # Turn restriction resolved at c_main
    assert len(g.turn_restrictions) >= 1
    assert any(tr.is_prohibited and tr.motor_vehicle_only for tr in g.turn_restrictions)

    # Check hierarchy, oneway, and parking flags
    prim_edges = [e for e in g.edges if e.source_id == "arterial_ns"]
    ow_edges = [e for e in g.edges if e.source_id == "res_oneway_ew"]
    svc_edges = [e for e in g.edges if e.source_id == "svc_narrow"]
    rb_edges = [e for e in g.edges if e.source_id == "rb_1"]
    assert prim_edges and ow_edges and svc_edges and rb_edges

    assert all(e.rclass_id == RCLASS_PRIMARY and e.speed_limit_kmh == 60 for e in prim_edges)
    assert all(e.rclass_id == RCLASS_RESIDENTIAL and e.speed_limit_kmh == 30 for e in ow_edges)
    assert prim_edges[0].traffic_density > ow_edges[0].traffic_density > svc_edges[0].traffic_density
    assert svc_edges[0].traffic_density <= 20
    assert svc_edges[0].allows_parking is False

    assert all(e.is_oneway and not e.oneway_backward and e.lanes_forward == 1 and e.lanes_backward == 0 for e in ow_edges)
    assert all(e.allows_parking for e in ow_edges)
    assert all(e.is_roundabout and e.is_oneway and not e.allows_parking for e in rb_edges)

    # Control types: signalized at main arterial intersection, roundabout at rb nodes
    ctrl_types = {nd.control_type for nd in g.nodes}
    assert NODE_CONTROL_SIGNALIZED in ctrl_types
    assert NODE_CONTROL_ROUNDABOUT in ctrl_types
    assert NODE_CONTROL_PRIORITY in ctrl_types or NODE_CONTROL_SIGNALIZED in ctrl_types

    # Validate street furniture clears buildings and keeps parked slots & traffic lights valid
    bld_polys = [box(126.0, 12.0, 145.0, 35.0)]
    _, _ = build_street_furniture(rout, boundary, bld_polys, tile_size_m=500.0)

    # Parked slots must be clear of driving lanes and crosswalks
    assert len(g.parked_slots) >= 1
    for pk in g.parked_slots:
        edge = g.edges[pk.edge_idx]
        ln = LineString(edge.points_m)
        lat_dist = ln.distance(Point(pk.x_m, pk.z_m))
        if edge.is_oneway:
            outer_lane_center = 0.5 * (edge.lanes_forward + edge.lanes_backward - 1) * edge.lane_width_m
        else:
            outer_lane_center = (max(edge.lanes_forward, edge.lanes_backward) - 0.5) * edge.lane_width_m
        assert lat_dist - CAR_HALF_WIDTH_M >= outer_lane_center + CAR_HALF_WIDTH_M + CAR_LANE_CLEARANCE_M - 0.05
        for cw in g.crosswalks:
            assert math.hypot(pk.x_m - cw.x_m, pk.z_m - cw.z_m) >= 7.9

    # Traffic lights must be outside all carriageways and buildings
    assert len(g.traffic_lights) >= 2
    carriage_union = unary_union(rout.all_carriage_items)
    bld_union = unary_union(bld_polys)
    for tl in g.traffic_lights:
        pt = Point(tl.x_m, tl.z_m)
        assert not carriage_union.contains(pt)
        assert not bld_union.intersects(pt.buffer(0.75))


def test_roads_curve_smoothing_and_micro_edge_cleanup():
    from tools.city.roads import _collapse_micro_edges, _smooth_and_clean_polyline, GraphEdge, GraphNode
    from tools.city.codec import NODE_CONTROL_TILE_BORDER, NODE_CONTROL_UNCONTROLLED, RCLASS_RESIDENTIAL

    # Interior <1.5m point dropped; 90-deg / 45-deg corners handled without moving endpoints
    pts = [(0.0, 0.0), (0.6, 0.1), (20.0, 0.0), (35.0, 15.0), (35.4, 15.2)]
    out_pts = _smooth_and_clean_polyline(pts, allow_smooth=True, min_seg_m=1.5)
    assert out_pts[0] == (0.0, 0.0)
    assert out_pts[-1] == (35.4, 15.2)
    # 45-deg corner at (20, 0) should be chamfered into 2 points
    assert len(out_pts) == 4
    for i in range(len(out_pts) - 1):
        assert math.hypot(out_pts[i + 1][0] - out_pts[i][0], out_pts[i + 1][1] - out_pts[i][1]) >= 1.5

    # Micro-edge collapse preserves border node exact coordinates
    nodes = [
        GraphNode(id=1, x_m=500.0, z_m=10.0, is_border=True, control_type=NODE_CONTROL_TILE_BORDER),
        GraphNode(id=2, x_m=500.5, z_m=10.2, is_border=False, control_type=NODE_CONTROL_UNCONTROLLED),
        GraphNode(id=3, x_m=540.0, z_m=10.0, is_border=False, control_type=NODE_CONTROL_UNCONTROLLED),
    ]
    edges = [
        GraphEdge(
            id=10, source_id="s1", from_node=0, to_node=1, points_m=[(500.0, 10.0), (500.5, 10.2)],
            rclass="residential", rclass_id=RCLASS_RESIDENTIAL, width_m=7.0, is_oneway=False,
            oneway_backward=False, lanes_forward=1, lanes_backward=1, lane_width_m=3.5,
            speed_limit_kmh=30, traffic_density=55, allows_parking=False, is_bridge=False,
            is_roundabout=False, is_link=False, is_unpaved=False, has_sidewalk=True, has_centerline=False,
        ),
        GraphEdge(
            id=11, source_id="s2", from_node=1, to_node=2, points_m=[(500.5, 10.2), (540.0, 10.0)],
            rclass="residential", rclass_id=RCLASS_RESIDENTIAL, width_m=7.0, is_oneway=False,
            oneway_backward=False, lanes_forward=1, lanes_backward=1, lane_width_m=3.5,
            speed_limit_kmh=30, traffic_density=55, allows_parking=False, is_bridge=False,
            is_roundabout=False, is_link=False, is_unpaved=False, has_sidewalk=True, has_centerline=False,
        ),
    ]
    _collapse_micro_edges(nodes, edges, min_len_m=1.5)
    assert len(edges) == 1
    assert edges[0].from_node == 0 and edges[0].to_node == 2
    assert edges[0].points_m[0] == (500.0, 10.0)


def test_roads_campus_anchor_conflation_and_cross_tile_city_border_continuity():
    from tools.city.codec import NODE_CONTROL_TILE_BORDER, border_node_id

    campus_data = {
        "perimeter": [[-40.0, -40.0], [40.0, -40.0], [40.0, 40.0], [-40.0, 40.0]],
        "streets": [
            {"name": "Avenida Copacabana", "width": 8.0, "points": [[-60.0, -150.0], [-60.0, 150.0]]},
        ],
        "driveways": [],
    }
    # City A covers x in [-300, 500], City B covers x in [500, 1200] (sharing border at x=500)
    # Also road crosses internal tile border at x=0 inside City A!
    boundary_a = box(-300.0, -300.0, 500.0, 300.0)
    boundary_b = box(500.0, -300.0, 1200.0, 300.0)

    shared_roads = [
        # Duplicate of campus anchor street -> must be dropped visually, kept as anchor edge in graph
        {
            "id": "ov_copacabana",
            "class": "secondary",
            "name": "Avenida Copacabana",
            "is_tunnel": False,
            "width": 8.0,
            "surface": "asphalt",
            "is_oneway": True,
            "oneway_direction": "forward",
            "speed_limit_kmh": 50.0,
            "geom": LineString([(-60.0, -150.0), (-60.0, 150.0)]),
        },
        # Intersects anchor at (-60, 50), crosses tile border at x=0, and crosses municipal border at x=500
        {
            "id": "cross_city_rd",
            "class": "primary",
            "name": "Av Intermunicipal",
            "is_tunnel": False,
            "width": 9.0,
            "surface": "asphalt",
            "geom": LineString([(-200.0, 50.0), (800.0, 50.0)]),
        },
    ]

    out_a = build_roads(shared_roads, boundary_a, campus_data, tile_size_m=500.0)
    out_b = build_roads(shared_roads, boundary_b, campus_data, tile_size_m=500.0)

    # Anchor edge present in graph with inherited oneway/speed from ov_copacabana and split at (-60, 50)
    anchor_edges = [e for e in out_a.global_graph.edges if e.is_anchor]
    assert len(anchor_edges) == 2
    assert all(e.is_oneway and e.speed_limit_kmh == 50 for e in anchor_edges)

    # Cross-tile continuity inside City A across x=0: tiles (-1, 0) and (0, 0)
    tg_left = out_a.tile_graphs[(-1, 0)]
    tg_right = out_a.tile_graphs[(0, 0)]
    exp_tile_border = border_node_id(0.0, 50.0 * STUDS_PER_METER)
    b_left = [nd for nd in tg_left.nodes if nd.control_type == NODE_CONTROL_TILE_BORDER and nd.id == exp_tile_border]
    b_right = [nd for nd in tg_right.nodes if nd.control_type == NODE_CONTROL_TILE_BORDER and nd.id == exp_tile_border]
    assert len(b_left) == 1 and len(b_right) == 1
    assert abs(b_left[0].x_studs - b_right[0].x_studs) < 1e-4
    assert abs(b_left[0].z_studs - b_right[0].z_studs) < 1e-4

    # Cross-city continuity across x=500 between City A tile (0, 0) and City B tile (1, 0)
    tg_city_b = out_b.tile_graphs[(1, 0)]
    exp_city_border = border_node_id(500.0 * STUDS_PER_METER, 50.0 * STUDS_PER_METER)
    b_city_a = [nd for nd in tg_right.nodes if nd.control_type == NODE_CONTROL_TILE_BORDER and nd.id == exp_city_border]
    b_city_b = [nd for nd in tg_city_b.nodes if nd.control_type == NODE_CONTROL_TILE_BORDER and nd.id == exp_city_border]
    assert len(b_city_a) == 1 and len(b_city_b) == 1
    assert abs(b_city_a[0].x_studs - b_city_b[0].x_studs) < 1e-4
    assert abs(b_city_a[0].z_studs - b_city_b[0].z_studs) < 1e-4


def test_enforce_tile_budget_6000_parts_cap():
    from tools.city.build_city import _enforce_tile_budget

    core_road = TilePart(PART_BLOCK, MAT_ASPHALT, CAT_ROADS, FLAG_COLLIDE | FLAG_SHADOW, 63, 65, 68, 0.0, 0.08, 0.0, 20.0, 0.06, 80.0, 0.0)
    road_detail = TilePart(PART_BLOCK, MAT_SMOOTH_PLASTIC, CAT_ROADS, FLAG_DETAIL, 245, 245, 240, 0.0, 0.13, 0.0, 1.5, 0.05, 6.0, 0.0)
    ground_tree = TilePart(PART_CYLINDER, MAT_WOOD, CAT_GROUND, FLAG_DETAIL, 104, 72, 46, 10.0, 2.0, 10.0, 1.0, 4.0, 1.0, 0.0)
    bld_body = TilePart(PART_BLOCK, MAT_CONCRETE, CAT_BUILDINGS, FLAG_COLLIDE, 200, 200, 200, 20.0, 5.0, 20.0, 15.0, 10.0, 15.0, 0.0)
    bld_detail = TilePart(PART_BLOCK, MAT_GLASS, CAT_BUILDINGS, FLAG_DETAIL, 42, 62, 82, 20.0, 5.0, 20.0, 2.0, 2.0, 0.2, 0.0)
    bld_wedge = TilePart(PART_WEDGE, MAT_CONCRETE, CAT_BUILDINGS, 0, 168, 88, 62, 20.0, 11.0, 20.0, 15.0, 4.0, 8.0, 0.0)

    # Case 1: dropping ground trees + road details brings total <= 6000 while keeping buildings & core roads
    parts_1 = [core_road] * 500 + [bld_body] * 5000 + [ground_tree] * 400 + [road_detail] * 400
    res_1 = _enforce_tile_budget(parts_1, max_parts=6000)
    assert len(res_1) <= 6000
    assert sum(1 for p in res_1 if p.category == CAT_BUILDINGS) == 5000

    # Case 2: even with >6000 core building/road/wedge parts, strictly capped at <= 6000
    parts_2 = [core_road] * 500 + [bld_body] * 4500 + [bld_detail] * 800 + [bld_wedge] * 2000
    res_2 = _enforce_tile_budget(parts_2, max_parts=6000)
    assert len(res_2) == 6000
    assert sum(1 for p in res_2 if p.category == CAT_ROADS and (p.flags & FLAG_COLLIDE)) == 500

