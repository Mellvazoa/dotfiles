#!/usr/bin/env bash
# Ensure target Mission Control space exists (creating if needed) and focus it.
TARGET="${1:-1}"
case "$TARGET" in
  ''|*[!0-9]*) exit 1 ;;
esac

# Cancel any pending launcher target-space marker on manual space switch
rm -f /tmp/yabai_launch_target.json

read -r COUNT CURRENT <<EOF
$(yabai -m query --spaces 2>/dev/null | python3 -c '
import json, sys
try:
    spaces = json.load(sys.stdin)
except Exception:
    spaces = []
cur = next((s.get("index", 0) for s in spaces if s.get("has-focus")), 0)
print(len(spaces), cur)
' 2>/dev/null || echo "0 0")
EOF

CREATED=0
while [ "$COUNT" -lt "$TARGET" ]; do
  yabai -m space --create >/dev/null 2>&1 || break
  COUNT=$((COUNT + 1))
  CREATED=1
done

if [ "$CURRENT" -ne "$TARGET" ]; then
  yabai -m space --focus "$TARGET"
fi

if [ "$CREATED" -eq 1 ]; then
  sketchybar --trigger spaces_resync >/dev/null 2>&1 || true
fi
