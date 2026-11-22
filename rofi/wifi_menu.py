#!/usr/bin/env python3
"""Compat entrypoint delegating to native compiled AronaControl."""
import os
import sys

shim = os.path.expanduser("~/.local/bin/arona-control")
if os.path.exists(shim):
    os.execv(shim, [shim, *sys.argv[1:]])

sys.stderr.write("arona-control not installed (~/.local/bin/arona-control)\n")
sys.exit(1)
