#!/usr/bin/env python3
"""Show the wallpaper preview controls in a private KWin and measure their labels."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'support'))
from input_fixture import main  # noqa: E402

if __name__ == '__main__':
    main(__file__, 'WALLPAPER_PREVIEW_PASS')
