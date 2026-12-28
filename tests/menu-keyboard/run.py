#!/usr/bin/env python3
"""Drive the shared context menu with real keys in a private KWin."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'support'))
from input_fixture import main  # noqa: E402

if __name__ == '__main__':
    main(__file__, 'MENU_KEYBOARD_PASS')
