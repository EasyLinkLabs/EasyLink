"""Stage Mac native media plugins after flutter pub get --enforce-lockfile."""
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PREPARE = ROOT.parent / "EasyLink-Drivers/macos/bridge/desktop.py"

if __name__ == "__main__":
    subprocess.run([sys.executable, str(PREPARE), str(ROOT), *sys.argv[1:]], check=True)
