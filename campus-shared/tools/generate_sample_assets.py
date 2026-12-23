#!/usr/bin/env python3
"""
Generates sample CV Raman Center graph data (with exact 11-digit Plus Codes),
placeholder 360° equirectangular WebP panoramas, and clean floor-plan PNGs.
Replace panos/floorplans later with real campus photos using compress_panos.py.
"""

import hashlib
import json
import math
from datetime import datetime, timezone
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

SHARED_ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = SHARED_ROOT / "data"
PANOS_DIR = SHARED_ROOT / "assets" / "panos" / "cvr"
PLANS_DIR = SHARED_ROOT / "assets" / "floorplans" / "cvr"

ALPHABET = "23456789CFGHJMPQRVWX"
PAIR_RES = [20.0, 1.0, 0.05, 0.0025, 0.000125]


def olc_encode(lat: float, lon: float, length: int = 11) -> str:
    adj_lat = max(-90.0, min(90.0, lat)) + 90.0
    adj_lon = ((lon + 180.0) % 360.0)
    eps = 1e-12
    out = []
    for i in range(0, min(length, 10), 2):
        step = PAIR_RES[i // 2]
        li = min(19, max(0, int((adj_lat + eps) // step)))
        adj_lat -= li * step
        lo = min(19, max(0, int((adj_lon + eps) // step)))
        adj_lon -= lo * step
        out.append(ALPHABET[li])
        out.append(ALPHABET[lo])
    if length > 10:
        lat_step = PAIR_RES[4]
        lon_step = PAIR_RES[4]
        for _ in range(length - 10):
            lat_step /= 5.0
            lon_step /= 4.0
            row = min(4, max(0, int((adj_lat + eps) // lat_step)))
            col = min(3, max(0, int((adj_lon + eps) // lon_step)))
            adj_lat -= row * lat_step
            adj_lon -= col * lon_step
            out.append(ALPHABET[row * 4 + col])
    raw = "".join(out)
    return raw[:8] + "+" + raw[8:]


def get_font(size: int):
    for candidate in (
        "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/liberation/LiberationSans-Bold.ttf",
    ):
        if Path(candidate).exists():
            return ImageFont.truetype(candidate, size)
    return ImageFont.load_default()


def build_campus_graph() -> dict:
    # Real Parul University anchor coordinates from reference repo Parul-Campus-AR-Main:
    # Main Gate (22.287688, 73.364648), PU Circle (22.289500, 73.363500), CV Raman (22.292246, 73.363148)
    raw_nodes = [
        # --- Outdoor campus backbone (MVP Building-to-Building) ---
        dict(id="main_gate", label="Main Gate", building_id="campus", floor=0, node_type="gate",
             lat=22.287688, lon=73.364648, category="Entrance", description="Main campus entry gate",
             is_destination=True, is_indoor=False, verified=True, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="pu_circle", label="PU Circle", building_id="campus", floor=0, node_type="junction",
             lat=22.289500, lon=73.363500, category="Landmark", description="Central campus roundabout",
             is_destination=True, is_indoor=False, verified=True, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="tea_post", label="Tea Post Junction", building_id="campus", floor=0, node_type="amenity",
             lat=22.290050, lon=73.363420, category="Food", description="Campus cafe junction (sample coord)",
             is_destination=True, is_indoor=False, verified=False, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="supermarket", label="Campus Supermarket", building_id="campus", floor=0, node_type="amenity",
             lat=22.290480, lon=73.363700, category="Food", description="Essential stores & snacks (sample coord)",
             is_destination=True, is_indoor=False, verified=False, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="temple_junc", label="Temple Walkway", building_id="campus", floor=0, node_type="junction",
             lat=22.290900, lon=73.363550, category="Landmark", description="Walkway junction (sample coord)",
             is_destination=False, is_indoor=False, verified=False, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="tagore_a", label="Tagore Bhavan A", building_id="tagore", floor=0, node_type="building_entrance",
             lat=22.291250, lon=73.363900, category="Hostel", description="Hostel block entrance (sample coord)",
             is_destination=True, is_indoor=False, verified=False, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="kathi_junc", label="Kathi Junction", building_id="campus", floor=0, node_type="junction",
             lat=22.291688, lon=73.364020, category="Food", description="Kathi roll corner (sample coord)",
             is_destination=True, is_indoor=False, verified=False, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="cv_circle", label="CV Circle", building_id="campus", floor=0, node_type="junction",
             lat=22.292000, lon=73.363520, category="Landmark", description="Roundabout outside CV Raman (sample coord)",
             is_destination=False, is_indoor=False, verified=False, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="library_ent", label="Central Library", building_id="library", floor=0, node_type="building_entrance",
             lat=22.290200, lon=73.362750, category="Academic", description="Main library entrance (sample coord)",
             is_destination=True, is_indoor=False, verified=False, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="admin_ent", label="Admin Block", building_id="admin", floor=0, node_type="building_entrance",
             lat=22.288620, lon=73.363950, category="Admin", description="Registrar & admissions (sample coord)",
             is_destination=True, is_indoor=False, verified=False, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),

        # --- CV Raman Center: Floor 0 (Ground) ---
        dict(id="cvr_f0_ent", label="CV Raman Center Entrance", building_id="cvr", floor=0, node_type="building_entrance",
             lat=22.292246, lon=73.363148, category="Academic", description="Main south entrance to CV Raman",
             is_destination=True, is_indoor=False, verified=True, indoor_xy=[20.0, 26.0],
             pano_file="cvr/f0_lobby.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f0_lobby", label="CVR Ground Lobby", building_id="cvr", floor=0, node_type="corridor",
             lat=22.292290, lon=73.363148, category="Academic", description="Reception desk & atrium",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[20.0, 17.0],
             pano_file="cvr/f0_lobby.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f0_dean", label="Dean Office (G-01)", building_id="cvr", floor=0, node_type="office",
             lat=22.292310, lon=73.363040, category="Admin", description="Ground floor, West wing",
             is_destination=True, is_indoor=True, verified=False, indoor_xy=[7.0, 15.0],
             pano_file="cvr/f0_dean.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f0_stair", label="CVR Stairs A (G)", building_id="cvr", floor=0, node_type="stair",
             lat=22.292330, lon=73.363148, category="Academic", description="Central staircase to 1F & 2F",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[20.0, 7.0],
             pano_file="cvr/f0_stair.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f0_lift", label="CVR Lift A (G)", building_id="cvr", floor=0, node_type="elevator",
             lat=22.292330, lon=73.363240, category="Academic", description="Wheelchair-accessible elevator",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[32.0, 7.0],
             pano_file="cvr/f0_lift.webp", pano_yaw_offset=0.0),

        # --- CV Raman Center: Floor 1 (NOTE: Stacked coordinates match F0/F2 — unique id + floor disambiguates!) ---
        dict(id="cvr_f1_stair", label="CVR Stairs A (1F)", building_id="cvr", floor=1, node_type="stair",
             lat=22.292330, lon=73.363148, category="Academic", description="1st floor staircase landing",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[20.0, 7.0],
             pano_file="cvr/f1_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f1_lift", label="CVR Lift A (1F)", building_id="cvr", floor=1, node_type="elevator",
             lat=22.292330, lon=73.363240, category="Academic", description="1st floor lift lobby",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[32.0, 7.0],
             pano_file="cvr/f1_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f1_hall", label="1F Main Corridor", building_id="cvr", floor=1, node_type="corridor",
             lat=22.292290, lon=73.363148, category="Academic", description="Central 1st floor hallway",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[20.0, 17.0],
             pano_file="cvr/f1_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f1_101", label="Room 101 - Lecture Hall", building_id="cvr", floor=1, node_type="room",
             lat=22.292310, lon=73.363040, category="Academic", description="1st floor, West wing (stacked above G-01)",
             is_destination=True, is_indoor=True, verified=False, indoor_xy=[7.0, 15.0],
             pano_file="cvr/f1_101.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f1_102", label="Room 102 - Networks Lab", building_id="cvr", floor=1, node_type="room",
             lat=22.292310, lon=73.363260, category="Academic", description="1st floor, East wing",
             is_destination=True, is_indoor=True, verified=False, indoor_xy=[33.0, 17.0],
             pano_file="cvr/f1_102.webp", pano_yaw_offset=0.0),

        # --- CV Raman Center: Floor 2 (SAME lat/lon/Plus Code as Room 101 & G-01!) ---
        dict(id="cvr_f2_stair", label="CVR Stairs A (2F)", building_id="cvr", floor=2, node_type="stair",
             lat=22.292330, lon=73.363148, category="Academic", description="2nd floor staircase landing",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[20.0, 7.0],
             pano_file="cvr/f2_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f2_lift", label="CVR Lift A (2F)", building_id="cvr", floor=2, node_type="elevator",
             lat=22.292330, lon=73.363240, category="Academic", description="2nd floor lift lobby",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[32.0, 7.0],
             pano_file="cvr/f2_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f2_hall", label="2F Main Corridor", building_id="cvr", floor=2, node_type="corridor",
             lat=22.292290, lon=73.363148, category="Academic", description="Central 2nd floor hallway",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[20.0, 17.0],
             pano_file="cvr/f2_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f2_204", label="Room 204 - AI & AR Lab", building_id="cvr", floor=2, node_type="room",
             lat=22.292310, lon=73.363040, category="Academic", description="2nd floor, West wing (same Plus Code as Room 101)",
             is_destination=True, is_indoor=True, verified=False, indoor_xy=[7.0, 15.0],
             pano_file="cvr/f2_204.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f2_205", label="Room 205 - Seminar Hall", building_id="cvr", floor=2, node_type="room",
             lat=22.292310, lon=73.363260, category="Academic", description="2nd floor, East wing",
             is_destination=True, is_indoor=True, verified=False, indoor_xy=[33.0, 17.0],
             pano_file="cvr/f2_205.webp", pano_yaw_offset=0.0),
    ]

    for n in raw_nodes:
        n["plus_code"] = olc_encode(n["lat"], n["lon"], 11)
        n["altitude_m"] = None
        n["accuracy_m"] = 3.5 if n["verified"] else None

    edges = [
        # Outdoor
        dict(from_="main_gate", to="admin_ent", kind="walk", accessible=True),
        dict(from_="admin_ent", to="pu_circle", kind="walk", accessible=True),
        dict(from_="pu_circle", to="library_ent", kind="walk", accessible=True),
        dict(from_="pu_circle", to="tea_post", kind="walk", accessible=True),
        dict(from_="tea_post", to="supermarket", kind="walk", accessible=True),
        dict(from_="supermarket", to="temple_junc", kind="walk", accessible=True),
        dict(from_="temple_junc", to="tagore_a", kind="walk", accessible=True),
        dict(from_="tagore_a", to="kathi_junc", kind="walk", accessible=True),
        dict(from_="temple_junc", to="cv_circle", kind="walk", accessible=True),
        dict(from_="kathi_junc", to="cv_circle", kind="walk", accessible=True),
        dict(from_="cv_circle", to="cvr_f0_ent", kind="walk", accessible=True),
        # CV Raman Floor 0
        dict(from_="cvr_f0_ent", to="cvr_f0_lobby", kind="indoor_walk", accessible=True, instruction="Enter main doors into Ground Lobby"),
        dict(from_="cvr_f0_lobby", to="cvr_f0_dean", kind="indoor_walk", accessible=True, instruction="Turn left (West) for Dean Office G-01"),
        dict(from_="cvr_f0_lobby", to="cvr_f0_stair", kind="indoor_walk", accessible=True, instruction="Walk straight ahead to Stairs A"),
        dict(from_="cvr_f0_lobby", to="cvr_f0_lift", kind="indoor_walk", accessible=True, instruction="Head right (East) to Lift A"),
        dict(from_="cvr_f0_stair", to="cvr_f0_lift", kind="indoor_walk", accessible=True),
        # Vertical connectors (F0 <-> F1 <-> F2)
        dict(from_="cvr_f0_stair", to="cvr_f1_stair", kind="stair", accessible=False, weight_m=9.0, instruction="Take Stairs A up to 1st Floor"),
        dict(from_="cvr_f1_stair", to="cvr_f2_stair", kind="stair", accessible=False, weight_m=9.0, instruction="Take Stairs A up to 2nd Floor"),
        dict(from_="cvr_f0_lift", to="cvr_f1_lift", kind="elevator", accessible=True, weight_m=5.0, instruction="Take Lift A to 1st Floor"),
        dict(from_="cvr_f1_lift", to="cvr_f2_lift", kind="elevator", accessible=True, weight_m=5.0, instruction="Take Lift A to 2nd Floor"),
        # CV Raman Floor 1
        dict(from_="cvr_f1_stair", to="cvr_f1_hall", kind="indoor_walk", accessible=True),
        dict(from_="cvr_f1_lift", to="cvr_f1_hall", kind="indoor_walk", accessible=True),
        dict(from_="cvr_f1_stair", to="cvr_f1_lift", kind="indoor_walk", accessible=True),
        dict(from_="cvr_f1_hall", to="cvr_f1_101", kind="indoor_walk", accessible=True, instruction="West wing: Room 101 Lecture Hall"),
        dict(from_="cvr_f1_hall", to="cvr_f1_102", kind="indoor_walk", accessible=True, instruction="East wing: Room 102 Networks Lab"),
        # CV Raman Floor 2
        dict(from_="cvr_f2_stair", to="cvr_f2_hall", kind="indoor_walk", accessible=True),
        dict(from_="cvr_f2_lift", to="cvr_f2_hall", kind="indoor_walk", accessible=True),
        dict(from_="cvr_f2_stair", to="cvr_f2_lift", kind="indoor_walk", accessible=True),
        dict(from_="cvr_f2_hall", to="cvr_f2_204", kind="indoor_walk", accessible=True, instruction="West wing: Room 204 AI & AR Lab"),
        dict(from_="cvr_f2_hall", to="cvr_f2_205", kind="indoor_walk", accessible=True, instruction="East wing: Room 205 Seminar Hall"),
    ]

    formatted_edges = []
    for e in edges:
        item = {
            "from": e["from_"],
            "to": e["to"],
            "kind": e["kind"],
            "accessible": e["accessible"],
            "bidirectional": True,
        }
        if "weight_m" in e:
            item["weight_m"] = e["weight_m"]
        if "instruction" in e:
            item["instruction"] = e["instruction"]
        formatted_edges.append(item)

    return {
        "schema_version": 1,
        "campus_id": "parul_university",
        "campus_name": "Parul University",
        "data_version": 1,
        "updated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "origin_lat": 22.289500,
        "origin_lon": 73.363500,
        "buildings": [
            {
                "id": "cvr",
                "name": "C V Raman Center",
                "short_code": "CVR",
                "category": "Academic",
                "center_lat": 22.292290,
                "center_lon": 73.363148,
                "floors": [
                    {"floor": 0, "label": "G", "floorplan_file": "cvr/floor_0.png", "plan_width_m": 40.0, "plan_height_m": 30.0},
                    {"floor": 1, "label": "1F", "floorplan_file": "cvr/floor_1.png", "plan_width_m": 40.0, "plan_height_m": 30.0},
                    {"floor": 2, "label": "2F", "floorplan_file": "cvr/floor_2.png", "plan_width_m": 40.0, "plan_height_m": 30.0},
                ],
            },
            {
                "id": "library",
                "name": "Central Library",
                "short_code": "LIB",
                "category": "Academic",
                "center_lat": 22.290200,
                "center_lon": 73.362750,
                "floors": [{"floor": 0, "label": "G", "floorplan_file": None, "plan_width_m": 30.0, "plan_height_m": 24.0}],
            },
            {
                "id": "admin",
                "name": "Admin Block",
                "short_code": "ADM",
                "category": "Admin",
                "center_lat": 22.288620,
                "center_lon": 73.363950,
                "floors": [{"floor": 0, "label": "G", "floorplan_file": None, "plan_width_m": 30.0, "plan_height_m": 24.0}],
            },
            {
                "id": "tagore",
                "name": "Tagore Bhavan A",
                "short_code": "TGA",
                "category": "Hostel",
                "center_lat": 22.291250,
                "center_lon": 73.363900,
                "floors": [{"floor": 0, "label": "G", "floorplan_file": None, "plan_width_m": 30.0, "plan_height_m": 24.0}],
            },
        ],
        "nodes": raw_nodes,
        "edges": formatted_edges,
    }


def make_pano(filename: str, title: str, floor_tag: str, accent_rgb: tuple[int, int, int], subtitle: str) -> None:
    w, h = 1024, 512
    img = Image.new("RGB", (w, h), (18, 24, 34))
    draw = ImageDraw.Draw(img)

    # Vertical gradient: cool ceiling -> bright corridor band -> dark floor
    for y in range(h):
        if y < h * 0.38:
            t = y / (h * 0.38)
            c = (int(28 + 20 * t), int(38 + 26 * t), int(54 + 34 * t))
        elif y < h * 0.62:
            t = (y - h * 0.38) / (h * 0.24)
            c = (int(56 + 18 * math.sin(t * math.pi)), int(68 + 18 * math.sin(t * math.pi)), int(86 + 22 * math.sin(t * math.pi)))
        else:
            t = (y - h * 0.62) / (h * 0.38)
            c = (int(44 - 22 * t), int(50 - 24 * t), int(60 - 26 * t))
        draw.line([(0, y), (w, y)], fill=c)

    # Horizon stripe + architectural lines
    draw.rectangle([0, int(h * 0.49), w, int(h * 0.51)], fill=(*accent_rgb,))
    for deg in range(0, 360, 15):
        x = int((deg / 360.0) * w)
        is_card = (deg % 90 == 0)
        col = (210, 224, 242) if is_card else (72, 86, 108)
        lw = 3 if is_card else 1
        draw.line([(x, int(h * 0.12)), (x, int(h * 0.88))], fill=col, width=lw)

    # Floor & ceiling rings
    for y_frac in (0.22, 0.34, 0.66, 0.78):
        y = int(h * y_frac)
        draw.line([(0, y), (w, y)], fill=(65, 78, 98), width=1)

    f_big = get_font(28)
    f_med = get_font(20)
    f_sm = get_font(15)

    # Compass panels at center=N (x=512), E (x=768), S (x=0/1024), W (x=256)
    panels = [(512, "NORTH (0°)"), (768, "EAST (90°)"), (256, "WEST (270°)"), (64, "SOUTH (180°)")]
    for cx, card in panels:
        box = [cx - 95 if cx > 100 else 6, 175, cx + 95 if cx > 100 else 170, 325]
        draw.rounded_rectangle(box, radius=14, fill=(14, 20, 30), outline=accent_rgb, width=3)
        draw.text((box[0] + 14, box[1] + 14), card, fill=accent_rgb, font=f_sm)
        draw.text((box[0] + 14, box[1] + 44), floor_tag, fill=(240, 245, 255), font=f_big)
        draw.text((box[0] + 14, box[1] + 84), title[:18], fill=(210, 222, 238), font=f_sm)
        draw.text((box[0] + 14, box[1] + 112), subtitle[:22], fill=(148, 166, 190), font=f_sm)

    # Banner notice
    draw.text((310, 390), "SAMPLE 360° PLACEHOLDER — REPLACE WITH compress_panos.py", fill=(160, 178, 204), font=f_med)

    PANOS_DIR.mkdir(parents=True, exist_ok=True)
    img.save(PANOS_DIR / filename, format="WEBP", quality=72, method=6)


def make_floorplan(filename: str, floor_label: str, rooms: list[tuple[str, tuple[int, int, int, int], tuple[int, int, int]]]) -> None:
    # Canvas represents 40m x 30m at 24 px/m -> 960 x 720
    w, h = 960, 720
    sx, sy = w / 40.0, h / 30.0
    img = Image.new("RGB", (w, h), (16, 22, 32))
    draw = ImageDraw.Draw(img)

    # Subtle metre grid
    for xm in range(0, 41, 2):
        x = int(xm * sx)
        draw.line([(x, 0), (x, h)], fill=(24, 34, 48), width=1)
    for ym in range(0, 31, 2):
        y = int(ym * sy)
        draw.line([(0, y), (w, y)], fill=(24, 34, 48), width=1)

    # Outer building footprint
    draw.rounded_rectangle([int(2 * sx), int(2 * sy), int(38 * sx), int(28 * sy)], radius=12, fill=(24, 33, 46), outline=(110, 148, 190), width=4)

    # Central corridor T-shape
    draw.rectangle([int(15 * sx), int(5 * sy), int(25 * sx), int(27 * sy)], fill=(36, 48, 66))
    draw.rectangle([int(10 * sx), int(13 * sy), int(30 * sx), int(20 * sy)], fill=(36, 48, 66))
    draw.rectangle([int(18 * sx), int(5 * sy), int(35 * sx), int(10 * sy)], fill=(36, 48, 66))

    f_title = get_font(26)
    f_room = get_font(20)
    f_sm = get_font(15)

    for label, (x0, y0, x1, y1), col in rooms:
        r = [int(x0 * sx), int(y0 * sy), int(x1 * sx), int(y1 * sy)]
        draw.rounded_rectangle(r, radius=8, fill=(28, 40, 56), outline=col, width=3)
        draw.text((r[0] + 12, r[1] + 14), label, fill=(235, 244, 255), font=f_room)

    # Title badge
    draw.rounded_rectangle([24, 24, 360, 82], radius=10, fill=(10, 16, 26), outline=(56, 189, 248), width=2)
    draw.text((40, 38), f"CV Raman Center — {floor_label}", fill=(56, 189, 248), font=f_title)
    draw.text((w - 190, h - 38), "Sample plan (40×30 m)", fill=(130, 150, 175), font=f_sm)

    # North arrow
    draw.text((w - 64, 26), "N ↑", fill=(250, 204, 21), font=f_room)

    PLANS_DIR.mkdir(parents=True, exist_ok=True)
    img.save(PLANS_DIR / filename, format="PNG", optimize=True)


def main() -> None:
    graph = build_campus_graph()
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    graph_path = DATA_DIR / "campus_graph.json"
    graph_bytes = (json.dumps(graph, indent="\t") + "\n").encode("utf-8")
    graph_path.write_bytes(graph_bytes)

    manifest = {
        "campus_id": graph["campus_id"],
        "data_version": graph["data_version"],
        "updated_at": graph["updated_at"],
        "sha256": hashlib.sha256(graph_bytes).hexdigest(),
        "graph_url": "",
        "assets_base_url": "",
    }
    (DATA_DIR / "manifest.json").write_text(json.dumps(manifest, indent="\t") + "\n", encoding="utf-8")

    # Sample 360° panoramas
    make_pano("f0_lobby.webp", "Ground Lobby", "G", (56, 189, 248), "Reception & Entrance")
    make_pano("f0_dean.webp", "Dean Office G-01", "G", (245, 158, 11), "West Wing Admin")
    make_pano("f0_stair.webp", "Stairs A", "G", (16, 185, 129), "Up to 1F / 2F")
    make_pano("f0_lift.webp", "Lift A", "G", (167, 139, 250), "Accessible Elevator")
    make_pano("f1_hall.webp", "1F Corridor", "1F", (56, 189, 248), "Lecture Wing")
    make_pano("f1_101.webp", "Room 101", "1F", (245, 158, 11), "Lecture Hall")
    make_pano("f1_102.webp", "Room 102", "1F", (236, 72, 153), "Networks Lab")
    make_pano("f2_hall.webp", "2F Corridor", "2F", (56, 189, 248), "AI & Seminar Wing")
    make_pano("f2_204.webp", "Room 204 AI Lab", "2F", (34, 197, 94), "AR / AI Lab")
    make_pano("f2_205.webp", "Room 205", "2F", (249, 115, 22), "Seminar Hall")

    # Sample floor plans
    make_floorplan("floor_0.png", "Ground (G)", [
        ("Dean Office G-01", (3, 11, 13, 21), (245, 158, 11)),
        ("Stairs A", (16, 3, 24, 10), (16, 185, 129)),
        ("Lift A", (28, 3, 36, 10), (167, 139, 250)),
        ("Main Entrance", (15, 23, 25, 28), (56, 189, 248)),
    ])
    make_floorplan("floor_1.png", "1st Floor (1F)", [
        ("Room 101\nLecture Hall", (3, 11, 13, 21), (245, 158, 11)),
        ("Room 102\nNetworks Lab", (28, 12, 37, 22), (236, 72, 153)),
        ("Stairs A", (16, 3, 24, 10), (16, 185, 129)),
        ("Lift A", (28, 3, 36, 10), (167, 139, 250)),
    ])
    make_floorplan("floor_2.png", "2nd Floor (2F)", [
        ("Room 204\nAI & AR Lab", (3, 11, 13, 21), (34, 197, 94)),
        ("Room 205\nSeminar Hall", (28, 12, 37, 22), (249, 115, 22)),
        ("Stairs A", (16, 3, 24, 10), (16, 185, 129)),
        ("Lift A", (28, 3, 36, 10), (167, 139, 250)),
    ])

    print(f"Generated {graph_path} ({len(graph['nodes'])} nodes, {len(graph['edges'])} edges)")
    print(f"Generated {len(list(PANOS_DIR.glob('*.webp')))} panos & {len(list(PLANS_DIR.glob('*.png')))} floorplans")


if __name__ == "__main__":
    main()
