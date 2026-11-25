#!/usr/bin/env python3
"""Toggle the focused window and rebalance its space in a single transition."""
import fcntl

import anim_client
import smart_zoom
from smart_balance import adjust_windows, needs_adjust, q, y


def main():
    with open(smart_zoom.LOCK, "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        win = q("--windows", "--window")
        if not win:
            return
        wid, space = win["id"], win["space"]
        began = anim_client.begin(space)
        try:
            state = smart_zoom.load(space)
            if state:
                smart_zoom.unzoom(space, state, animate=False)
            elif win.get("has-fullscreen-zoom"):
                y("window", wid, "--toggle", "zoom-fullscreen")
            ok, _ = y("window", wid, "--toggle", "float")
            if not ok:
                return
            if win["is-floating"]:
                y("window", wid, "--sub-layer", "normal")
            else:
                y("window", wid, "--grid", "10:10:1:1:8:8")
                y("window", wid, "--sub-layer", "above")
            # With auto_balance on, inserting/removing the node already balanced this tree.
            if y("config", "--space", space, "auto_balance")[1] != "on":
                y("space", space, "--balance")
            if needs_adjust(space):
                adjust_windows(space, equalize_scalable=win["is-floating"])
        finally:
            if began:
                anim_client.commit()


if __name__ == "__main__":
    main()
