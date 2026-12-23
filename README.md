# AR Campus Navigation (Zero-Cost Godot 4.7)

Zero-API, offline-first Parul University outdoor AR and indoor 360° campus navigation built with **Godot 4.7.2 (GDScript)** — designed to run on ₹10k–₹20k budget Android phones with **₹0 in API, cloud, or beacon costs**.

## Monorepo Structure

| Folder | Description |
|---|---|
| `campus-shared/` | Schema v1, shared pure-GDScript `core/` (`PlusCode`, `GeoMath`, `GraphModel`, `GraphRouter`, `GraphValidator`, `StepDetector`), `campus_graph.json` v2 (**4 buildings, 73 nodes, 134 edges, 12 floor labels**), 55 compressed CV Raman Ground Floor 360° WebP panoramas (**4.17 MB**, down 91.8% from 51.19 MB), real aerial satellite floor map (`floor_0.jpg`), plus sample F1/F2 stacked-room assets. |
| `campus-mapper/` | Field mapping app (with `addons/godot_ai`) for weighted GNSS averaging (median + MAD outlier rejection), 11-digit Plus Code capture (~2.8 × 3.5 m), interactive campus & floor-plan node/edge editor, cross-floor stair/lift connector, validator, and JSON export. |
| `ar-campus-navigation/` | Student/visitor navigator app (with `addons/godot_ai`) featuring native Android `CameraServer` outdoor AR chevron, **arrow-free gyro + motion-driven 360° indoor Street-View engine**, Ring-0/1/2 **50 MB LRU panorama chunk streaming** (instant wrong-turn recovery with zero loading screen), real floorplan overlay with live heading radar cone, accessible lift-only A* routing, and JSON import. |

## Arrow-Free, Sensor-Driven 360° Navigation
- **Zero floating arrows over the panorama photo.**
- **Look around:** Hardware gyroscope on Android (touch drag / `A`/`D` / `←`/`→` fallback on desktop & budget phones without gyro).
- **Walk forward:** Accelerometer software `StepDetector` (plus optional **Tilt-to-Walk**, `W`/`↑`, or **Step (Sim)** button) advances smoothly into whichever doorway matches your facing yaw using exact `yaw_deg` and `target_yaw_deg` values from the reference CV Raman mapping.
- **Zero loading screen on wrong turns:** Ring-1 RAM cache keeps the next 2 route nodes and all 1-hop neighbor branches warm.
- **Lab specs preserved:** Rooms with equipment info (e.g. L-106 IoT Lab, Data Center) expose specs behind an optional `ⓘ Lab Specs` pill.

## Multi-Floor Same-Coordinate Handling
Every node uses a unique `id` + integer `floor` (`0` = Ground, `1` = 1F, `-1` = Basement). Two stacked rooms on different floors can share the exact same latitude, longitude, and 11-digit Plus Code while connecting through explicit `stair` / `elevator` / `ramp` edges with `accessible` flags.

## Running & Testing (Godot 4.7.2)

Sync shared core & assets into both projects:
```bash
bash campus-shared/tools/sync_to_projects.sh
```

Compress additional raw 360° photos into lightweight WebP:
```bash
python3 campus-shared/tools/compress_panos.py /path/to/raw_photos campus-shared/assets/panos/<building_floor>
```

Run headless GDScript test suites:
```bash
godot --headless --path campus-mapper --import
godot --headless --path campus-mapper --script res://tests/test_mapper.gd

godot --headless --path ar-campus-navigation --import
godot --headless --path ar-campus-navigation --script res://tests/test_navigator.gd
```

## Reference Attribution
CV Raman Center ground-floor 360° panoramas, aerial floor map (`ground_map_view.jpg`), scene coordinates, yaw/targetYaw transitions, and outdoor anchor coordinates are adapted from [`TinkeringHubPU/AR-VR-lab`](https://github.com/TinkeringHubPU/AR-VR-lab) (`Parul-Campus-AR-Main` and `Indoor 360`).

*(Note: `addons/godot_ai` is bundled for Godot AI/MCP development workflows. No API keys, `.env` files, or cloud credentials are included.)*
