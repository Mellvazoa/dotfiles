#!/usr/bin/env python3
"""Bracket a single yabai layout change with the compositor's before/after captures."""
import os
import socket
import subprocess
import sys
import time
import uuid

SOCK_PATH = f"/tmp/yabai_animd_{os.getuid()}.sock"
_token = None


def _send(command):
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(0.8)
            client.connect(SOCK_PATH)
            client.sendall((command + "\n").encode())
            with client.makefile("rb") as response:
                return response.readline(256).strip()
    except OSError:
        return b""


def is_animating():
    return _send("STATUS") == b"ANIMATING"


def begin(space):
    global _token
    token = uuid.uuid4().hex
    deadline = time.monotonic() + 0.5
    while True:
        reply = _send(f"BEGIN {token} {int(space)}")
        if reply != b"BUSY" or time.monotonic() >= deadline:
            break
        time.sleep(0.012)
    if reply == b"OK":
        _token = token
        return True
    return False


def commit(duration_ms=210):
    global _token
    if _token:
        _send(f"COMMIT {_token} {round(duration_ms)}")
        _token = None


def abort():
    global _token
    if _token:
        _send(f"ABORT {_token}")
        _token = None


if __name__ == "__main__":
    began = begin(0)
    try:
        status = subprocess.call(["yabai", "-m", *sys.argv[1:]])
    finally:
        if began:
            commit()
    sys.exit(status)
