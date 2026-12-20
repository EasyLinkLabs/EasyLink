"""Prepare an optional, host-matching EasyLink-Core for local Flutter debug runs."""
import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT.parent / 'EasyLink-Core'
APP = ROOT / 'app'
ABIS = ('arm64-v8a', 'x86_64')


def stage(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, destination)
    print('Prepared', destination.relative_to(ROOT))


def build(target):
    if not (CORE / '.upstream/packages/core/Cargo.toml').is_file():
        sys.exit('Run sh prepare.sh in the sibling EasyLink-Core repository first.')
    if target == 'android':
        with tempfile.TemporaryDirectory() as staging:
            subprocess.run([
                'cargo', 'ndk', '--platform', '24', '-t', ABIS[0], '-t', ABIS[1],
                '-o', staging, 'build', '--locked', '--lib',
            ], cwd=CORE, check=True)
            for abi in ABIS:
                lib = Path(abi) / 'libeasylink_core.so'
                stage(Path(staging) / lib, APP / 'android/app/src/debug/jniLibs' / lib)
        return

    expected_os, name = {
        'windows': ('win32', 'easylink_core.dll'),
        'macos': ('darwin', 'libeasylink_core.dylib'),
    }[target]
    if sys.platform != expected_os:
        sys.exit(f'Build the {target} library on a {target} host.')
    artifacts = CORE / 'target'
    subprocess.run(['cargo', 'build', '--locked', '--lib', '--target-dir', str(artifacts)],
                   cwd=CORE, check=True)
    stage(artifacts / 'debug' / name, APP / target / 'native' / name)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('target', choices=('windows', 'macos', 'android'))
    try:
        build(parser.parse_args().target)
    except (OSError, subprocess.CalledProcessError) as exc:
        sys.exit(f'{exc}\nBuild failed. Do not run with a previously staged library.')
