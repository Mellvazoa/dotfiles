#!/usr/bin/env bash
PID_FILE="/tmp/arona_control.pid"
if [ -f "$PID_FILE" ]; then
  OLD_PID="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
    exec kill -USR1 "$OLD_PID"
  fi
fi
if [ "$#" -gt 0 ]; then
  exec /usr/bin/open -a "/Applications/AronaControl.app" --args "$@"
else
  exec /usr/bin/open -a "/Applications/AronaControl.app"
fi
