#!/bin/sh
# Read a dotfiles checkout without changing it. Output is private build data.
set -eu
cd "$(dirname "$0")/.."
source_repo=${1:?usage: scripts/export-keymap.sh /path/to/dotfiles}
mkdir -p .build
parsed=$(mktemp)
trap 'rm -f "$parsed"' EXIT
uvx --from keymap-drawer keymap -c "$source_repo/keyboard/keymap_drawer.yaml" parse -z "$source_repo/keyboard/toucan.keymap" > "$parsed"
uvx --from keymap-drawer python - "$parsed" .build/keymap.json <<'PY'
import json, pathlib, sys, yaml
layers = yaml.safe_load(pathlib.Path(sys.argv[1]).read_text())["layers"]
assert layers and all(len(keys) == 42 for keys in layers.values()), "Expected 42-key Toucan layers"
assert all(isinstance(k, (str, int, dict)) for keys in layers.values() for k in keys)
output = pathlib.Path(sys.argv[2])
# Seed new exports from the example; preserve local labels (including an empty list).
previous = output if output.exists() else pathlib.Path("examples/toucan2/keymap.json")
gestures = json.loads(previous.read_text()).get("$gestures", [])
export = {"$gestures": gestures, **layers}
temp = output.with_suffix('.tmp')
temp.write_text(json.dumps(export, ensure_ascii=False))
temp.replace(output)
print(f"Exported {len(layers)} local keymap layers")
PY
