#!/usr/bin/env python3
"""window_created guard for yabai (direct UNIX socket, <15ms).

1. If a new window opens while another window on the same space is zoomed (Alt+F),
   the new window is immediately made floating and centered (Alt+Space style) so it
   never flies off-screen or breaks the zoom.
2. Otherwise, for normal tiled window creation, runs smart_balance.adjust_windows()
   immediately so wide siblings (e.g. Preview + Brave, IDE + Telegram) resize and
   eliminate any overlap cleanly without requiring manual Alt+B.
3. If a window still overflows the display edge after smart_balance (when two apps'
   hard macOS minimum widths exceed the display width), floats and centers it.

Called from yabai: window_created (env YABAI_WINDOW_ID is set).
"""
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from smart_balance import adjust_windows, needs_adjust, q, y

GRID = "10:10:1:1:8:8"
MARGIN = 6  # tolerated overflow in px
LAUNCH_TARGET_FILE = "/tmp/yabai_launch_target.json"

_APP_ALIAS_GROUPS = (
    {"zen", "zen browser"},
    {"brave", "brave browser"},
    {"google chrome", "chrome"},
    {"antigravity", "antigravity ide"},
    {"visual studio code", "code"},
    {"microsoft edge", "edge"},
    {"telegram", "telegram desktop"},
)


def _norm_app_name(name):
    s = (name or "").strip().lower()
    if s.endswith(".app"):
        s = s[:-4]
    return s


def app_matches(win_app, target_app):
    a = _norm_app_name(win_app)
    b = _norm_app_name(target_app)
    if not a or not b:
        return False
    if a == b:
        return True
    for group in _APP_ALIAS_GROUPS:
        if a in group and b in group:
            return True
    return False


def apply_launch_target_space(info):
    """If launcher recorded a target space for a freshly opened app window, enforce it."""
    if not os.path.exists(LAUNCH_TARGET_FILE):
        return info
    try:
        with open(LAUNCH_TARGET_FILE, "r", encoding="utf-8") as f:
            target = json.load(f)
    except Exception:
        return info

    ts = float(target.get("ts") or 0)
    if (time.time() - ts) > 3.5:
        try:
            os.remove(LAUNCH_TARGET_FILE)
        except OSError:
            pass
        return info

    if info.get("is-floating") or info.get("is-minimized") or info.get("is-sticky"):
        return info
    subrole = info.get("subrole") or ""
    if subrole and subrole != "AXStandardWindow":
        return info

    target_space = int(target.get("space") or 0)
    target_app = target.get("app") or ""
    win_app = info.get("app") or ""
    before_ids = set(target.get("beforeIds") or [])

    if target_space <= 0 or info["id"] in before_ids:
        return info

    if app_matches(win_app, target_app):
        if int(info.get("space") or 0) != target_space:
            y("window", info["id"], "--space", target_space)
            y("space", "--focus", target_space)
            y("window", "--focus", info["id"])
            updated = q("--windows", "--window", info["id"])
            if updated:
                info = updated
        try:
            os.remove(LAUNCH_TARGET_FILE)
        except OSError:
            pass
    return info


def float_center(wid):
    info = q("--windows", "--window", wid)
    if not info:
        return
    if not info.get("is-floating"):
        y("window", wid, "--toggle", "float")
    y("window", wid, "--grid", GRID)
    y("window", wid, "--sub-layer", "above")


def is_space_zoomed(space, space_wins):
    state_file = f"/tmp/yabai_zoom_space_{space}.json"
    if os.path.exists(state_file):
        try:
            with open(state_file) as f:
                st = json.load(f)
            zid = st.get("zoomed_id")
            zinfo = next((w for w in space_wins if w["id"] == zid), None)
            if zinfo and zinfo.get("is-visible") and not zinfo.get("is-minimized"):
                return True
            # Stale zoom state (zoomed window was minimized or closed)
            os.remove(state_file)
        except Exception:
            pass
    return any(
        w.get("has-fullscreen-zoom")
        for w in space_wins
        if not w.get("is-minimized") and w.get("is-visible")
    )


def overflowing(space, disp):
    dx, dw = disp["x"], disp["w"]
    bad = []
    for w in q("--windows", "--space", space) or []:
        if w.get("is-floating") or not w.get("is-visible") or w.get("is-minimized"):
            continue
        if w.get("has-fullscreen-zoom"):
            continue
        f = w["frame"]
        if f["x"] + f["w"] > dx + dw + MARGIN or f["x"] < dx - MARGIN:
            bad.append(w)
    return bad


def main():
    wid = os.environ.get("YABAI_WINDOW_ID")
    info = q("--windows", "--window", wid) if wid else None
    if not info:
        return

    info = apply_launch_target_space(info)

    # Ignore non-standard / already floating dialog windows
    space = info["space"]
    space_wins = q("--windows", "--space", space) or []

    # Case 1: Space has an active zoomed window -> float and center the new window immediately
    if is_space_zoomed(space, space_wins) and not info.get("has-fullscreen-zoom"):
        float_center(info["id"])
        return

    if info.get("is-floating"):
        return

    # Case 2: Tiled window created -> let yabai insert it into the BSP tree, then
    # run smart_balance so siblings resize cleanly and eliminate any overlaps.
    time.sleep(0.04)
    if needs_adjust(space):
        adjust_windows(space)

    # Check if any window still overflows due to hard macOS minimum window widths
    disp = (q("--displays", "--display") or {}).get("frame")
    if not disp:
        return
    for w in overflowing(space, disp):
        float_center(w["id"])


if __name__ == "__main__":
    main()
