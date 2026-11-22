#!/usr/bin/env python3
"""Compat entrypoint delegating to native compiled bar_popup --mode opacity."""
import os
import sys

bin_path = os.path.expanduser("~/.local/bin/bar_popup")
if os.path.exists(bin_path):
    os.execv(bin_path, [bin_path, "--mode", "opacity", *sys.argv[1:]])

sys.stderr.write("bar_popup not installed (~/.local/bin/bar_popup)\n")
sys.exit(1)
