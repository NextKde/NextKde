#!/usr/bin/env python3
"""Edit the Dock on each screen edge in a private KWin and look where its button lies."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'support'))
from input_fixture import main  # noqa: E402

if __name__ == '__main__':
    main(__file__, 'DOCK_EDIT_PASS')
