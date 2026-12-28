"""Exercise the launcher's folder delegate through a private compositor."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'support'))
from input_fixture import main  # noqa: E402

if __name__ == '__main__':
    main(__file__, 'FOLDER_APP_INPUT_PASS')
