#!/usr/bin/env bash
# Ensure target space exists, move the focused window there, and follow focus.
TARGET="${1:-1}"
case "$TARGET" in
  ''|*[!0-9]*) exit 1 ;;
esac

CREATED=0
COUNT=$(yabai -m query --spaces 2>/dev/null | grep -c '"index":' || echo 0)
while [ "$COUNT" -lt "$TARGET" ]; do
  yabai -m space --create >/dev/null 2>&1 || break
  COUNT=$((COUNT + 1))
  CREATED=1
done

yabai -m window --space "$TARGET" && yabai -m space --focus "$TARGET"
if [ "$CREATED" -eq 1 ]; then
  sketchybar --trigger spaces_resync >/dev/null 2>&1 || true
fi
