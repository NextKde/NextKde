#!/usr/bin/env python3
"""Open the shared menu and the bar panels with real clicks and close them with real keys."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'support'))
from input_fixture import main  # noqa: E402

if __name__ == '__main__':
    main(__file__, 'POPUP_INPUT_PASS')
