#!/bin/bash
# KWin starts this as its --exit-with-session application; the driver owns the
# whole nested session: fixture clients, D-Bus assertions and the final exit
# that tears the compositor down in the middle of an animation.
exec /usr/bin/python3 "$(cd "$(dirname "$0")" && pwd)/driver.py"
