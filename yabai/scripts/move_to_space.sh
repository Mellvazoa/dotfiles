#!/usr/bin/env bash
# Ensure target space exists, move the focused window there, and follow focus.
TARGET="${1:-1}"
case "$TARGET" in
  ''|*[!0-9]*) exit 1 ;;
esac

# Cancel any pending launcher target-space marker on manual move
rm -f /tmp/yabai_launch_target.json

WID=$(yabai -m query --windows --window 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("id",""))' 2>/dev/null || true)
[ -n "$WID" ] || exit 0

CREATED=0
COUNT=$(yabai -m query --spaces 2>/dev/null | grep -c '"index":' || echo 0)
while [ "$COUNT" -lt "$TARGET" ]; do
  yabai -m space --create >/dev/null 2>&1 || break
  COUNT=$((COUNT + 1))
  CREATED=1
done

yabai -m window "$WID" --space "$TARGET"
yabai -m space --focus "$TARGET" 2>/dev/null || true
yabai -m window --focus "$WID" 2>/dev/null || true

(sketchybar --trigger spaces_resync >/dev/null 2>&1 || true) &
