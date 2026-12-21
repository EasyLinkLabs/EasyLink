"""Stage the camera-only Windows plugin in a clean checkout, without changing pub cache."""
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "app"
PREPARE = ROOT.parent / "EasyLink-Drivers/windows/bridge/prepare.py"


def other_packages(lock):
    text = lock.read_text(encoding="utf-8")
    result, count = re.subn(r"^  flutter_webrtc:\n(?:    .*\n)+", "", text,
                            flags=re.MULTILINE)
    if count != 1:
        raise ValueError("Expected locked flutter_webrtc")
    return result


def stage():
    # Run flutter pub get --enforce-lockfile first. Refuse to replace a
    # developer's own overrides or reuse stale local native code.
    overrides = APP / "pubspec_overrides.yaml"
    destination = ROOT / "dist/flutter_webrtc"
    if overrides.exists() or destination.exists():
        raise FileExistsError("Use a fresh checkout for Windows packaging")
    lock = APP / "pubspec.lock"
    pinned = other_packages(lock)
    subprocess.run([sys.executable, str(PREPARE), "--camera-only", str(destination)],
                   check=True)
    overrides.write_text("dependency_overrides:\n  flutter_webrtc:\n    path: ../dist/flutter_webrtc\n",
                         encoding="utf-8")
    subprocess.run([shutil.which("flutter") or "flutter", "pub", "get", "--offline"],
                   cwd=APP, check=True)
    if other_packages(lock) != pinned:
        raise ValueError("Another dependency changed during Windows packaging")


if __name__ == "__main__":
    stage()
