#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DORION_DIR="$HOME/Library/Application Support/dorion"
THEMES_DIR="$DORION_DIR/themes"
CONFIG_FILE="$DORION_DIR/config.json"

mkdir -p "$THEMES_DIR/cache"
cp -f "$SCRIPT_DIR/themes/smoky-hud.css" "$THEMES_DIR/smoky-hud.css"

python3 - "$SCRIPT_DIR/config.json" "$CONFIG_FILE" <<'PY'
import json
import os
import sys

src_path, dst_path = sys.argv[1], sys.argv[2]
with open(src_path, "r", encoding="utf-8") as f:
    desired = json.load(f)

existing = {}
if os.path.isfile(dst_path):
    try:
        with open(dst_path, "r", encoding="utf-8") as f:
            existing = json.load(f)
    except Exception:
        existing = {}

merged = dict(existing)
for key in ("blur", "blur_css", "use_native_titlebar", "client_plugins", "unread_badge"):
    merged[key] = desired[key]

themes = [t for t in merged.get("themes", []) if t != "none"]
if "smoky-hud.css" not in themes:
    themes.insert(0, "smoky-hud.css")
merged["themes"] = themes

mods = list(merged.get("client_mods", []))
for m in desired.get("client_mods", []):
    if m not in mods:
        mods.append(m)
merged["client_mods"] = mods

for k, v in desired.items():
    merged.setdefault(k, v)

with open(dst_path, "w", encoding="utf-8") as f:
    json.dump(merged, f, indent=2)
PY

echo "[+] Dorion config and smoky-hud.css theme applied to $DORION_DIR"
