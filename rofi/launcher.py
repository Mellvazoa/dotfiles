#!/usr/bin/env python3
"""Compat entrypoint delegating to native compiled arona-launcher."""
import os
import sys

bin_path = os.path.expanduser("~/.local/bin/arona-launcher")
if os.path.exists(bin_path):
    os.execv(bin_path, [bin_path, *sys.argv[1:]])

sys.stderr.write("arona-launcher not installed (~/.local/bin/arona-launcher)\n")
sys.exit(1)
