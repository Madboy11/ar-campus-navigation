#!/usr/bin/env bash
set -euo pipefail

SHARED_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_DIR="$(cd "$SHARED_DIR/.." && pwd)"
TARGETS=("$ROOT_DIR/campus-mapper" "$ROOT_DIR/ar-campus-navigation")

# Validate JSON syntax and recompute manifest sha256
python3 - <<PY
import hashlib, json, pathlib, sys
data_path = pathlib.Path("$SHARED_DIR/data/campus_graph.json")
raw = data_path.read_bytes()
graph = json.loads(raw.decode("utf-8"))
assert graph.get("schema_version") == 1, "schema_version must be 1"
ids = [n["id"] for n in graph["nodes"]]
assert len(ids) == len(set(ids)), "duplicate node IDs found"
id_set = set(ids)
for e in graph["edges"]:
    assert e["from"] in id_set and e["to"] in id_set, f"broken edge: {e}"
manifest_path = pathlib.Path("$SHARED_DIR/data/manifest.json")
manifest = json.loads(manifest_path.read_text(encoding="utf-8")) if manifest_path.exists() else {}
manifest.update({
    "campus_id": graph["campus_id"],
    "data_version": graph.get("data_version", 1),
    "updated_at": graph.get("updated_at", ""),
    "sha256": hashlib.sha256(raw).hexdigest(),
})
manifest_path.write_text(json.dumps(manifest, indent="\t") + "\n", encoding="utf-8")
print(f"Validated campus_graph.json: {len(graph['buildings'])} buildings, {len(graph['nodes'])} nodes, {len(graph['edges'])} edges")
PY

for target in "${TARGETS[@]}"; do
  if [[ ! -d "$target" ]]; then
    echo "Skipping missing target: $target"
    continue
  fi
  rm -rf "$target/core" "$target/data" "$target/assets/panos" "$target/assets/floorplans"
  mkdir -p "$target/core" "$target/data" "$target/assets"
  cp -r "$SHARED_DIR/core/." "$target/core/"
  cp -r "$SHARED_DIR/data/." "$target/data/"
  if [[ -d "$SHARED_DIR/assets/panos" ]]; then
    cp -r "$SHARED_DIR/assets/panos" "$target/assets/panos"
  fi
  if [[ -d "$SHARED_DIR/assets/floorplans" ]]; then
    cp -r "$SHARED_DIR/assets/floorplans" "$target/assets/floorplans"
  fi
  if [[ -d "$SHARED_DIR/addons/campus_android_sensors" ]]; then
    rm -rf "$target/addons/campus_android_sensors"
    mkdir -p "$target/addons"
    cp -r "$SHARED_DIR/addons/campus_android_sensors" "$target/addons/campus_android_sensors"
  fi
  echo "Synced -> $target"
done
