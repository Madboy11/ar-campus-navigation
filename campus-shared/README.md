# campus-shared

Single source of truth for **Campus Mapper** (`../campus-mapper`) and **AR Campus Navigation** (`../ar-campus-navigation`). Zero paid APIs.

## Layout
- `schema/campus_graph.schema.json`: Version 1 multi-floor + indoor 360° schema.
- `core/`: Shared pure-GDScript modules (`PlusCode`, `GeoMath`, `GraphModel`, `GraphRouter`, `GraphValidator`, `StepDetector`).
- `data/campus_graph.json`: Campus graph (buildings, floors, nodes, vertical stair/elevator edges, 11-digit Plus Codes).
- `assets/panos/`: 360° equirectangular WebP panoramas (`<building_id>/<node_id>.webp`).
- `assets/floorplans/`: Building floor plans (`<building_id>/floor_<n>.png`).

## Common Commands
1. Compress raw 360° photos into lightweight WebP (`2048x1024`, q75, EXIF stripped):
   ```bash
   python3 tools/compress_panos.py /path/to/raw_photos assets/panos/cvr
   ```
2. Regenerate sample Parul University data + placeholder panoramas/floorplans:
   ```bash
   python3 tools/generate_sample_assets.py
   ```
3. Validate and sync `core/`, `data/`, and `assets/` into both Godot projects:
   ```bash
   bash tools/sync_to_projects.sh
   ```

## Multi-Floor Same-Coordinate Rule
Every node is keyed by a unique `id` (e.g. `cvr_f1_101`, `cvr_f2_204`) plus integer `floor` (`0` = Ground, `1` = 1F, `-1` = Basement). Two rooms on different floors can share the exact same `lat`, `lon`, and 11-digit `plus_code` (~2.8 × 3.5 m). Vertical edges (`stair`, `elevator`, `ramp`) connect floors explicitly and carry `accessible` flags.
