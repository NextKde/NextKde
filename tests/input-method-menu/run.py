#!/usr/bin/env python3
"""Open the menu of the input method button in a private KWin and measure it."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'support'))
from input_fixture import main  # noqa: E402

if __name__ == '__main__':
    main(__file__, 'INPUT_METHOD_MENU_PASS')
