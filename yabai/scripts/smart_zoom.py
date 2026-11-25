#!/usr/bin/env python3
"""Omarchy/Hyprland-style Alt+F zoom for yabai + JankyBorders + win_animd GPU compositor.

Modes: (none) toggle | --reset | --cleanup | --ensure-opacity | --deminimized
"""
import fcntl
import glob
import json
import os
import re
import subprocess
import sys
import time

import anim_client
from smart_balance import q, y

STATE = "/tmp/yabai_zoom_space_{}.json"
LOCK = "/tmp/yabai_zoom.lock"
HIDDEN = 0.001

BORDERS_BIN = "/opt/homebrew/bin/borders"
BORDERS_INACTIVE_NORMAL = "inactive_color=0x22242641"
BORDERS_INACTIVE_HIDDEN = "inactive_color=0x00000000"


def load_normal_inactive_border():
    path = os.path.expanduser("~/.config/borders/bordersrc")
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                t = line.strip().strip("\"'")
                if t.startswith("inactive_color="):
                    return t
    except OSError:
        pass
    return BORDERS_INACTIVE_NORMAL


def set_borders_hidden(hidden):
    """Toggle JankyBorders inactive border visibility non-blockingly."""
    arg = BORDERS_INACTIVE_HIDDEN if hidden else load_normal_inactive_border()
    try:
        subprocess.Popen(
            [BORDERS_BIN, arg],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except OSError:
        pass


def fallback_opacity(app):
    if app == "Telegram":
        return 0.85
    if re.search(r"Brave|Chrome|Safari|Arc|Zen|Firefox|Vivaldi|Edge", app or ""):
        return 0.78
    return 1.0


def set_op(wid, op):
    y("window", wid, "--opacity", f"{op:.3f}")


def load(space):
    try:
        with open(STATE.format(space)) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def drop(space):
    try:
        os.remove(STATE.format(space))
    except OSError:
        pass


def restore_windows(state, space_wins=None):
    if space_wins is None:
        space_wins = q("--windows") or []
    alive = {w["id"]: w for w in space_wins if not w.get("is-minimized")}
    layers = state.get("sub_layer", {})
    for wid_str, op in state.get("opacity", {}).items():
        wid = int(wid_str)
        if wid in alive:
            set_op(wid, float(op))
            default_layer = "above" if alive[wid].get("is-floating") else "normal"
            orig_layer = layers.get(wid_str, default_layer)
            y("window", wid, "--sub-layer", orig_layer if orig_layer in ("above", "below", "normal") else default_layer)


def heal_hidden(space, wins=None):
    """Safety net: guarantee no visible window on the space stays at ~0 opacity or stuck sub-layer."""
    if anim_client.is_animating():
        return
    if wins is None:
        wins = q("--windows", "--space", space) or []
    for w in wins:
        if w.get("is-minimized") or w.get("app") == "wallpaper_gallery":
            continue
        if 0 < w.get("opacity", 1.0) <= HIDDEN:
            set_op(w["id"], fallback_opacity(w.get("app")))
        target_layer = "above" if w.get("is-floating") else "normal"
        if w.get("sub-layer") != target_layer:
            y("window", w["id"], "--sub-layer", target_layer)


def zoom(win, wins, animate=True):
    space = win["space"]
    others = [
        w for w in wins
        if w["id"] != win["id"] and w.get("is-visible") and not w.get("is-minimized")
        and w.get("app") not in ("wallpaper_gallery", "tg_music")
    ]
    raw_op = float(win.get("opacity", 1.0))
    own_op = raw_op if raw_op != HIDDEN else fallback_opacity(win.get("app"))
    own_layer = win.get("sub-layer", "normal")
    state = {
        "zoomed_id": win["id"],
        "floating": bool(win.get("is-floating")),
        "frame": win["frame"] if win.get("is-floating") else None,
        "opacity": {str(w["id"]): w.get("opacity", 1.0) for w in others},
        "sub_layer": {str(w["id"]): w.get("sub-layer", "normal") for w in others},
        "own_opacity": own_op,
        "own_layer": own_layer,
    }
    began = animate and anim_client.begin(space)
    try:
        path = STATE.format(space)
        with open(path + ".tmp", "w") as f:
            json.dump(state, f)
        os.replace(path + ".tmp", path)
        set_borders_hidden(True)
        if own_layer != "normal":
            y("window", win["id"], "--sub-layer", "normal")
        if win.get("is-floating"):
            y("window", win["id"], "--grid", "1:1:0:0:1:1")
        elif not win.get("has-fullscreen-zoom"):
            y("window", win["id"], "--toggle", "zoom-fullscreen")

        for w in others:
            set_op(w["id"], HIDDEN)
            if w.get("sub-layer") != "below":
                y("window", w["id"], "--sub-layer", "below")
        if raw_op == HIDDEN:
            set_op(win["id"], own_op)
    except Exception:
        if began:
            anim_client.abort()
        raise

    if began:
        anim_client.commit(duration_ms=210)


def unzoom(space, state, only_restore=False, wins=None, animate=True):
    zid = state.get("zoomed_id")
    own_op = float(state.get("own_opacity", 1.0))
    own_layer = state.get("own_layer", "normal")
    if not state.get("floating"):
        own_layer = "normal"

    if wins is None:
        wins = q("--windows", "--space", space) or []

    began = animate and (not only_restore) and (zid is not None) and anim_client.begin(space)
    try:
        if not only_restore and zid:
            info = next((w for w in wins if w["id"] == zid), None)
            if info is None:
                info = q("--windows", "--window", zid)
            if info and not info.get("is-minimized"):
                if state.get("floating") and state.get("frame"):
                    f = state["frame"]
                    cur_f = info.get("frame") or {}
                    if (cur_f.get("w"), cur_f.get("h")) != (f["w"], f["h"]):
                        y("window", zid, "--resize", f"abs:{int(f['w'])}:{int(f['h'])}")
                    if (cur_f.get("x"), cur_f.get("y")) != (f["x"], f["y"]):
                        y("window", zid, "--move", f"abs:{int(f['x'])}:{int(f['y'])}")
                elif info.get("has-fullscreen-zoom"):
                    y("window", zid, "--toggle", "zoom-fullscreen")
                if info.get("sub-layer") != own_layer:
                    y("window", zid, "--sub-layer", own_layer)
                if info.get("opacity", 1.0) < 0.2:
                    set_op(zid, own_op)

        restore_windows(state, wins)
        drop(space)
        set_borders_hidden(False)
    except Exception:
        if began:
            anim_client.abort()
        raise

    if began:
        anim_client.commit(duration_ms=210)
    elif animate:
        heal_hidden(space)


def cleanup_stale_zooms():
    if anim_client.is_animating():
        return
    any_active_on_current = False
    cur_space = (q("--spaces", "--space") or {}).get("index")
    for path in glob.glob(STATE.format("*")):
        m = re.search(r"space_(\d+)\.json$", path)
        sp = int(m.group(1)) if m else None
        state = load(sp) if sp else None
        if not state:
            continue
        info = q("--windows", "--window", state.get("zoomed_id"))
        gone = (not info) or info.get("is-minimized") or (not info.get("is-visible"))
        if gone:
            unzoom(sp, state, only_restore=True)
        elif sp == cur_space:
            any_active_on_current = True
    set_borders_hidden(any_active_on_current)


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""

    if mode in ("--ensure-opacity", "--cleanup", "--reset") and anim_client.is_animating():
        return

    lock = open(LOCK, "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX if mode == "" else fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return

    if mode == "--unzoom-no-anim":
        sp = int(sys.argv[2]) if len(sys.argv) > 2 else ((q("--spaces", "--space") or {}).get("index") or 1)
        st = load(sp)
        if st:
            unzoom(sp, st, animate=False)
        return

    if mode in ("--reset", "--cleanup"):
        cleanup_stale_zooms()
        cur_space = (q("--spaces", "--space") or {}).get("index")
        if cur_space and not load(cur_space):
            heal_hidden(cur_space)
        try:
            from smart_balance import adjust_windows, needs_adjust
            if needs_adjust(cur_space):
                adjust_windows(cur_space)
        except Exception:
            pass
        return

    if mode == "--deminimized":
        cleanup_stale_zooms()
        wid = os.environ.get("YABAI_WINDOW_ID")
        if wid:
            info = q("--windows", "--window", wid)
            if info:
                app = info.get("app", "")
                set_op(wid, fallback_opacity(app))
                layer = "above" if info.get("is-floating") else "normal"
                y("window", wid, "--sub-layer", layer)
        try:
            from smart_balance import adjust_windows, needs_adjust
            if needs_adjust():
                adjust_windows()
        except Exception:
            pass
        return

    wins = q("--windows", "--space") or []
    win = next((w for w in wins if w.get("has-focus")), None)
    if not win:
        win = q("--windows", "--window")
    if not win:
        return

    space = win["space"]
    state = load(space)

    if state:
        zinfo = next((w for w in wins if w["id"] == state.get("zoomed_id")), None)
        if not zinfo or zinfo.get("is-minimized") or not zinfo.get("is-visible"):
            unzoom(space, state, only_restore=True, wins=wins)
            state = None

    if mode == "--ensure-opacity":
        if win.get("app") in ("choose", "wallpaper_gallery") or not win.get("has-ax-reference"):
            return
        if state and state.get("zoomed_id") != win["id"]:
            if win.get("is-floating"):
                return
            time.sleep(0.05)
            if anim_client.is_animating():
                return
            win = q("--windows", "--window") or win
            state = load(space)
            if win.get("is-floating") or not state or state.get("zoomed_id") == win["id"]:
                return
            unzoom(space, state)
        elif not state:
            heal_hidden(space, wins)
            set_borders_hidden(False)
        return

    no_anim = (mode == "--no-anim")
    if state or win.get("has-fullscreen-zoom"):
        unzoom(space, state or {"zoomed_id": win["id"], "opacity": {}}, wins=wins, animate=not no_anim)
    else:
        zoom(win, wins, animate=not no_anim)


if __name__ == "__main__":
    main()
