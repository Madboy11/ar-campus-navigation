#!/usr/bin/env python3
"""
Converts TinkeringHubPU/AR-VR-lab 'Indoor 360' config.json + scenes.json + downloaded panos
into campus-shared's Campus Navigation Graph v1 (exact scene yaw, pitch, targetYaw,
radar north offset, floor labels, and lab info notes) + lightweight WebP 360° images.
"""

import hashlib
import html
import json
import math
import re
from datetime import datetime, timezone
from pathlib import Path
from PIL import Image, ImageOps

REF = Path("/home/mbg/.gemini/antigravity-cli/brain/118ac647-dc0d-4ce8-9722-9daeb7690be4/scratch/indoor360_ref")
RAW_PANOS = REF / "raw_panos"
SHARED = Path("/home/mbg/Projects/Godot/campus-shared")
OUT_PANOS = SHARED / "assets" / "panos" / "cvr_g"
OUT_PLANS = SHARED / "assets" / "floorplans" / "cvr"
DATA_DIR = SHARED / "data"

ALPHABET = "23456789CFGHJMPQRVWX"
PAIR_RES = [20.0, 1.0, 0.05, 0.0025, 0.000125]

# Target resolution for budget ₹10k-₹20k phones (smooth streaming + crisp on mobile screens)
PANO_W = 1536
PANO_H = 768
PANO_Q = 74

# Clean human-friendly display titles + representative destination scenes (keeps Search uncluttered!)
DEST_REP = {
    "scene1":  ("CV Raman Center Entrance", "Entrance", "Main south entry into CV Raman Ground Floor"),
    "scene4":  ("Student Help Desk", "Admin", "Ground floor help desk (West wing)"),
    "scene6":  ("L-102 AI & ML Lab", "Academic", "Artificial Intelligence & Machine Learning Lab"),
    "scene8":  ("Apple Authorized Training Center", "Academic", "Apple lab & device studio"),
    "scene15": ("Data Center", "Academic", "Campus server & network rack center"),
    "scene20": ("L-103 Cloud Computing Lab", "Academic", "Cloud Computing laboratory"),
    "scene23": ("L-104 Cyber Security Lab", "Academic", "Cyber Security laboratory"),
    "scene31": ("L-107 Extended Reality & Game Dev Lab", "Academic", "AR/VR, HoloLens & Game Dev Lab"),
    "scene36": ("L-106 IoT Innovation Lab", "Academic", "Internet of Things boards & sensors lab"),
    "scene38": ("L-108 Network Architecture Lab", "Academic", "Networking & Cisco lab"),
    "scene42": ("Seminar Hall (Ground)", "Academic", "CV Raman ground floor seminar hall"),
    "scene44": ("Fan Area", "Landmark", "Open central seating / fan area"),
    "scene45": ("Lift Lobby (Ground)", "Academic", "Elevator access near central hall"),
    "scene46": ("Way to First Floor (Stairs)", "Academic", "Staircase route to 1F & 2F"),
}

CLEAN_TITLE_MAP = {
    "CV RAMAN CENTER": "CV Raman Center",
    "L-102 ARTIFICIAL INTELLIGENCE & MACHINE LEARNING LAB": "L-102 AI & ML Lab",
    "APPLE AUTHORIZED TRAINING CENTER": "Apple Training Center",
    "DATA CENTER": "Data Center",
    "L-103 CLOUD COMPUTING & L-104 CYBAR SECURITY LAB": "L-103 / L-104 Corridor",
    "L-103 Cloud Computing Lab": "L-103 Cloud Lab",
    "L-104 CYBAR SECURITY LAB": "L-104 Cyber Security Lab",
    "Network Architecture LAB": "Network Lab Junction",
    "L-107 EXTENDED REALITY & GAME DEVELOPMENT LAB": "L-107 XR & Game Lab",
    "L-106 INTERNET OF THINGS INNOVATION LAB": "L-106 IoT Lab",
    "L-108 Network Architecture Lab": "L-108 Network Lab",
    "Seminar Hall": "Seminar Hall",
    "Fan Area": "Fan Area",
    "Way near lift": "Lift Lobby (G)",
    "Way to first floor": "Way to 1st Floor",
    "Student Help Desk": "Student Help Desk",
}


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


def strip_html(raw: str) -> str:
    if not raw:
        return ""
    s = re.sub(r"<li[^>]*>", "• ", raw)
    s = re.sub(r"</(li|h4|ul|p|div)>", "\n", s)
    s = re.sub(r"<[^>]+>", "", s)
    s = html.unescape(s)
    lines = [ln.strip() for ln in s.splitlines() if ln.strip()]
    return "\n".join(lines)[:800]


def wrap_180(deg: float) -> float:
    v = (deg + 180.0) % 360.0 - 180.0
    return v


def compute_scene_offset(sid: str, scene: dict, coords: dict) -> float:
    ca = coords.get(sid)
    if not ca:
        return 0.0
    for hp in scene.get("hotSpots", []):
        if hp.get("type") == "info":
            continue
        tid = hp.get("clickHandlerArgs", {}).get("sceneId")
        cb = coords.get(tid)
        if not cb:
            continue
        dx = float(cb["x"]) - float(ca["x"])
        dy = float(cb["y"]) - float(ca["y"])
        if abs(dx) > 0.5 or abs(dy) > 0.5:
            map_angle = math.degrees(math.atan2(dx, -dy))
            hp_yaw = float(hp.get("yaw", 0.0))
            return round(wrap_180(map_angle - hp_yaw), 1)
    return 0.0


def category_for(title: str) -> str:
    t = title.lower()
    if "help desk" in t or "admin" in t:
        return "Admin"
    if "center" in t and "training" not in t and "data" not in t:
        return "Entrance"
    if "fan area" in t:
        return "Landmark"
    return "Academic"


def compress_all_panos(scenes: dict) -> tuple[int, int]:
    OUT_PANOS.mkdir(parents=True, exist_ok=True)
    # Clean old placeholder folder panos? Keep cvr/ for F1/F2 sample rooms!
    raw_total = 0
    out_total = 0
    for sid in sorted(scenes.keys(), key=lambda x: int(x.replace("scene", ""))):
        src_name = Path(scenes[sid]["panorama"]).name
        src = RAW_PANOS / src_name
        if not src.exists():
            raise FileNotFoundError(f"Missing downloaded pano: {src}")
        raw_total += src.stat().st_size
        dst = OUT_PANOS / f"{sid}.webp"
        with Image.open(src) as im:
            im = ImageOps.exif_transpose(im).convert("RGB")
            im = im.resize((PANO_W, PANO_H), Image.Resampling.LANCZOS)
            im.save(dst, format="WEBP", quality=PANO_Q, method=5)
        out_total += dst.stat().st_size
    return raw_total, out_total


def main() -> None:
    cfg = json.loads((REF / "config.json").read_text())
    sc_pos = json.loads((REF / "scenes.json").read_text())
    scenes = cfg["scenes"]

    # Real satellite map of CV Raman Center (1024x625)
    OUT_PLANS.mkdir(parents=True, exist_ok=True)
    map_im = Image.open(REF / "ground_map_view.jpg").convert("RGB")
    aspect = map_im.height / float(map_im.width)
    plan_w = 100.0
    plan_h = round(100.0 * aspect, 2)
    map_im.save(OUT_PLANS / "floor_0.jpg", format="JPEG", quality=82, optimize=True)

    print("Compressing 55 equirectangular panoramas to WebP (%dx%d q%d)..." % (PANO_W, PANO_H, PANO_Q))
    raw_b, out_b = compress_all_panos(scenes)
    print(f"Panos: {raw_b/1024/1024:.2f} MB -> {out_b/1024/1024:.2f} MB ({100*(1-out_b/raw_b):.1f}% saved)")

    # Center reference (CV Raman Center from Parul-Campus-AR-Main repo)
    cvr_lat = 22.292246
    cvr_lon = 73.363148
    m_per_deg_lat = 111320.0
    m_per_deg_lon = 111320.0 * math.cos(math.radians(cvr_lat))

    nodes = [
        # --- Outdoor campus backbone (MVP Building-to-Building) ---
        dict(id="main_gate", label="Main Gate", building_id="campus", floor=0, node_type="gate",
             lat=22.287688, lon=73.364648, category="Entrance", description="Main campus entry gate",
             is_destination=True, is_indoor=False, verified=True, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="admin_ent", label="Admin Block", building_id="admin", floor=0, node_type="building_entrance",
             lat=22.288620, lon=73.363950, category="Admin", description="Registrar & admissions (sample coord)",
             is_destination=True, is_indoor=False, verified=False, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="pu_circle", label="PU Circle", building_id="campus", floor=0, node_type="junction",
             lat=22.289500, lon=73.363500, category="Landmark", description="Central campus roundabout",
             is_destination=True, is_indoor=False, verified=True, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
        dict(id="library_ent", label="Central Library", building_id="library", floor=0, node_type="building_entrance",
             lat=22.290200, lon=73.362750, category="Academic", description="Main library entrance (sample coord)",
             is_destination=True, is_indoor=False, verified=False, indoor_xy=None, pano_file=None, pano_yaw_offset=0.0),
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
    ]

    # --- ALL 55 real CV Raman Ground Floor 360° scenes (mapped identically to website!) ---
    for sid in sorted(scenes.keys(), key=lambda x: int(x.replace("scene", ""))):
        s = scenes[sid]
        pos = sc_pos[sid]
        x_pct = float(pos["x"])
        y_pct = float(pos["y"])
        # Convert satellite map % to approximate local metres (~85m wide footprint centered on scene1)
        dx_m = (x_pct - 59.0) * 0.85
        dy_m = -(y_pct - 68.0) * 0.85 * aspect
        lat = round(cvr_lat + dy_m / m_per_deg_lat, 6)
        lon = round(cvr_lon + dx_m / m_per_deg_lon, 6)

        raw_title = s.get("title", "").strip()
        short_base = CLEAN_TITLE_MAP.get(raw_title, raw_title)
        scene_num = sid.replace("scene", "")
        is_dest = sid in DEST_REP
        if is_dest:
            label, cat, desc = DEST_REP[sid]
        else:
            label = f"{short_base} ({scene_num})"
            cat = category_for(raw_title)
            desc = f"CV Raman Ground • {raw_title}"

        node_type = "corridor"
        if sid == "scene1":
            node_type = "building_entrance"
        elif sid == "scene45":
            node_type = "elevator"
        elif sid == "scene46":
            node_type = "stair"
        elif is_dest:
            node_type = "office" if "desk" in label.lower() else "room"

        info_notes = []
        for h in s.get("hotSpots", []):
            if h.get("type") == "info":
                args = h.get("clickHandlerArgs", {})
                t = str(args.get("title", h.get("text", ""))).strip()
                body = strip_html(str(args.get("description", "")))
                if t:
                    info_notes.append({"title": t, "description": body})

        node_obj = dict(
            id=f"cvr_g_{sid}",
            label=label,
            building_id="cvr",
            floor=0,
            node_type=node_type,
            lat=lat,
            lon=lon,
            category=cat,
            description=desc,
            is_destination=is_dest,
            is_indoor=(sid != "scene1"),
            verified=True,
            indoor_xy=[round(x_pct, 2), round(y_pct * aspect, 2)],
            pano_file=f"cvr_g/{sid}.webp",
            pano_yaw_offset=compute_scene_offset(sid, s, sc_pos),
            source_scene=sid,
        )
        if info_notes:
            node_obj["info_notes"] = info_notes
        nodes.append(node_obj)

    # --- Sample Floor 1 & Floor 2 nodes demonstrating SAME Plus Code multi-floor disambiguation ---
    # Anchored directly above scene46 (stairs) & scene45 (lift)
    s46 = next(n for n in nodes if n["id"] == "cvr_g_scene46")
    s45 = next(n for n in nodes if n["id"] == "cvr_g_scene45")
    nodes.extend([
        dict(id="cvr_f1_stair", label="CVR Stairs A (1F)", building_id="cvr", floor=1, node_type="stair",
             lat=s46["lat"], lon=s46["lon"], category="Academic", description="1st floor staircase landing (sample)",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[20.0, 7.0],
             pano_file="cvr/f1_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f1_lift", label="CVR Lift A (1F)", building_id="cvr", floor=1, node_type="elevator",
             lat=s45["lat"], lon=s45["lon"], category="Academic", description="1st floor lift lobby (sample)",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[32.0, 7.0],
             pano_file="cvr/f1_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f1_hall", label="1F Main Corridor", building_id="cvr", floor=1, node_type="corridor",
             lat=22.292290, lon=73.363148, category="Academic", description="Central 1st floor hallway (sample)",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[20.0, 17.0],
             pano_file="cvr/f1_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f1_101", label="Room 101 - Lecture Hall", building_id="cvr", floor=1, node_type="room",
             lat=22.292310, lon=73.363040, category="Academic", description="1F West wing (same Plus Code as Room 204)",
             is_destination=True, is_indoor=True, verified=False, indoor_xy=[7.0, 15.0],
             pano_file="cvr/f1_101.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f2_stair", label="CVR Stairs A (2F)", building_id="cvr", floor=2, node_type="stair",
             lat=s46["lat"], lon=s46["lon"], category="Academic", description="2nd floor staircase landing (sample)",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[20.0, 7.0],
             pano_file="cvr/f2_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f2_lift", label="CVR Lift A (2F)", building_id="cvr", floor=2, node_type="elevator",
             lat=s45["lat"], lon=s45["lon"], category="Academic", description="2nd floor lift lobby (sample)",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[32.0, 7.0],
             pano_file="cvr/f2_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f2_hall", label="2F Main Corridor", building_id="cvr", floor=2, node_type="corridor",
             lat=22.292290, lon=73.363148, category="Academic", description="Central 2nd floor hallway (sample)",
             is_destination=False, is_indoor=True, verified=False, indoor_xy=[20.0, 17.0],
             pano_file="cvr/f2_hall.webp", pano_yaw_offset=0.0),
        dict(id="cvr_f2_204", label="Room 204 - AI & AR Lab", building_id="cvr", floor=2, node_type="room",
             lat=22.292310, lon=73.363040, category="Academic", description="2F West wing (same Plus Code as Room 101)",
             is_destination=True, is_indoor=True, verified=False, indoor_xy=[7.0, 15.0],
             pano_file="cvr/f2_204.webp", pano_yaw_offset=0.0),
    ])

    for n in nodes:
        n["plus_code"] = olc_encode(n["lat"], n["lon"], 11)
        n["altitude_m"] = None
        n["accuracy_m"] = 3.5 if n.get("verified") else None

    edges = [
        # Outdoor backbone -> CV Raman scene1 entrance
        {"from": "main_gate", "to": "admin_ent", "kind": "walk", "accessible": True, "bidirectional": True},
        {"from": "admin_ent", "to": "pu_circle", "kind": "walk", "accessible": True, "bidirectional": True},
        {"from": "pu_circle", "to": "library_ent", "kind": "walk", "accessible": True, "bidirectional": True},
        {"from": "pu_circle", "to": "tea_post", "kind": "walk", "accessible": True, "bidirectional": True},
        {"from": "tea_post", "to": "supermarket", "kind": "walk", "accessible": True, "bidirectional": True},
        {"from": "supermarket", "to": "temple_junc", "kind": "walk", "accessible": True, "bidirectional": True},
        {"from": "temple_junc", "to": "tagore_a", "kind": "walk", "accessible": True, "bidirectional": True},
        {"from": "tagore_a", "to": "kathi_junc", "kind": "walk", "accessible": True, "bidirectional": True},
        {"from": "temple_junc", "to": "cv_circle", "kind": "walk", "accessible": True, "bidirectional": True},
        {"from": "kathi_junc", "to": "cv_circle", "kind": "walk", "accessible": True, "bidirectional": True},
        {"from": "cv_circle", "to": "cvr_g_scene1", "kind": "walk", "accessible": True, "bidirectional": True},
    ]

    # Exact directed indoor edges from config.json (preserving exact yaw, pitch, targetYaw!)
    seen_dir = set()
    for sid in sorted(scenes.keys(), key=lambda x: int(x.replace("scene", ""))):
        s = scenes[sid]
        ca = sc_pos[sid]
        for h in s.get("hotSpots", []):
            if h.get("type") == "info":
                continue
            args = h.get("clickHandlerArgs", {})
            tid = args.get("sceneId")
            if not tid or tid not in scenes:
                continue
            pair = (sid, tid)
            if pair in seen_dir:
                continue
            seen_dir.add(pair)
            cb = sc_pos[tid]
            dist_m = max(2.0, round(math.hypot(float(cb["x"]) - float(ca["x"]), (float(cb["y"]) - float(ca["y"])) * aspect) * 0.85, 1))
            edges.append({
                "from": f"cvr_g_{sid}",
                "to": f"cvr_g_{tid}",
                "kind": "indoor_walk",
                "weight_m": dist_m,
                "accessible": True,
                "bidirectional": False,
                "yaw_deg": float(h.get("yaw", 0.0)),
                "pitch_deg": float(h.get("pitch", -15.0)),
                "target_yaw_deg": float(args.get("targetYaw", 0.0)),
            })

    # Vertical connectors to sample F1/F2
    edges.extend([
        {"from": "cvr_g_scene46", "to": "cvr_f1_stair", "kind": "stair", "weight_m": 9.0, "accessible": False, "bidirectional": True, "instruction": "Take stairs up to 1st Floor"},
        {"from": "cvr_f1_stair", "to": "cvr_f2_stair", "kind": "stair", "weight_m": 9.0, "accessible": False, "bidirectional": True, "instruction": "Take stairs up to 2nd Floor"},
        {"from": "cvr_g_scene45", "to": "cvr_f1_lift", "kind": "elevator", "weight_m": 5.0, "accessible": True, "bidirectional": True, "instruction": "Take Lift A to 1st Floor"},
        {"from": "cvr_f1_lift", "to": "cvr_f2_lift", "kind": "elevator", "weight_m": 5.0, "accessible": True, "bidirectional": True, "instruction": "Take Lift A to 2nd Floor"},
        {"from": "cvr_f1_stair", "to": "cvr_f1_hall", "kind": "indoor_walk", "accessible": True, "bidirectional": True},
        {"from": "cvr_f1_lift", "to": "cvr_f1_hall", "kind": "indoor_walk", "accessible": True, "bidirectional": True},
        {"from": "cvr_f1_hall", "to": "cvr_f1_101", "kind": "indoor_walk", "accessible": True, "bidirectional": True, "instruction": "West wing: Room 101 Lecture Hall"},
        {"from": "cvr_f2_stair", "to": "cvr_f2_hall", "kind": "indoor_walk", "accessible": True, "bidirectional": True},
        {"from": "cvr_f2_lift", "to": "cvr_f2_hall", "kind": "indoor_walk", "accessible": True, "bidirectional": True},
        {"from": "cvr_f2_hall", "to": "cvr_f2_204", "kind": "indoor_walk", "accessible": True, "bidirectional": True, "instruction": "West wing: Room 204 AI & AR Lab"},
    ])

    floor_labels = []
    for lbl in sc_pos.get("_labels", []):
        floor_labels.append({
            "text": lbl["text"],
            "x": round(float(lbl["x"]), 2),
            "y": round(float(lbl["y"]) * aspect, 2),
            "rotation": float(lbl.get("rotation", 0.0)),
        })

    graph = {
        "schema_version": 1,
        "campus_id": "parul_university",
        "campus_name": "Parul University",
        "data_version": 2,
        "updated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "origin_lat": 22.289500,
        "origin_lon": 73.363500,
        "buildings": [
            {
                "id": "cvr",
                "name": "C V Raman Center",
                "short_code": "CVR",
                "category": "Academic",
                "center_lat": cvr_lat,
                "center_lon": cvr_lon,
                "floors": [
                    {
                        "floor": 0,
                        "label": "G",
                        "floorplan_file": "cvr/floor_0.jpg",
                        "plan_width_m": plan_w,
                        "plan_height_m": plan_h,
                        "labels": floor_labels,
                    },
                    {"floor": 1, "label": "1F", "floorplan_file": "cvr/floor_1.png", "plan_width_m": 40.0, "plan_height_m": 30.0},
                    {"floor": 2, "label": "2F", "floorplan_file": "cvr/floor_2.png", "plan_width_m": 40.0, "plan_height_m": 30.0},
                ],
            },
            {"id": "library", "name": "Central Library", "short_code": "LIB", "category": "Academic",
             "center_lat": 22.290200, "center_lon": 73.362750,
             "floors": [{"floor": 0, "label": "G", "floorplan_file": None, "plan_width_m": 30.0, "plan_height_m": 24.0}]},
            {"id": "admin", "name": "Admin Block", "short_code": "ADM", "category": "Admin",
             "center_lat": 22.288620, "center_lon": 73.363950,
             "floors": [{"floor": 0, "label": "G", "floorplan_file": None, "plan_width_m": 30.0, "plan_height_m": 24.0}]},
            {"id": "tagore", "name": "Tagore Bhavan A", "short_code": "TGA", "category": "Hostel",
             "center_lat": 22.291250, "center_lon": 73.363900,
             "floors": [{"floor": 0, "label": "G", "floorplan_file": None, "plan_width_m": 30.0, "plan_height_m": 24.0}]},
        ],
        "nodes": nodes,
        "edges": edges,
    }

    raw_bytes = (json.dumps(graph, indent="\t") + "\n").encode("utf-8")
    (DATA_DIR / "campus_graph.json").write_bytes(raw_bytes)
    manifest = {
        "campus_id": graph["campus_id"],
        "data_version": graph["data_version"],
        "updated_at": graph["updated_at"],
        "sha256": hashlib.sha256(raw_bytes).hexdigest(),
        "graph_url": "",
        "assets_base_url": "",
    }
    (DATA_DIR / "manifest.json").write_text(json.dumps(manifest, indent="\t") + "\n", encoding="utf-8")
    print(f"Wrote campus_graph.json v2: {len(nodes)} nodes, {len(edges)} edges, {len(floor_labels)} floor labels")


if __name__ == "__main__":
    main()
