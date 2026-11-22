#!/usr/bin/env bash
# Ensure target Mission Control space exists (creating if needed) and focus it.
TARGET="${1:-1}"
case "$TARGET" in
  ''|*[!0-9]*) exit 1 ;;
esac

COUNT=$(yabai -m query --spaces 2>/dev/null | grep -c '"index":' || echo 0)
while [ "$COUNT" -lt "$TARGET" ]; do
  yabai -m space --create >/dev/null 2>&1 || break
  COUNT=$((COUNT + 1))
done

exec yabai -m space --focus "$TARGET"
