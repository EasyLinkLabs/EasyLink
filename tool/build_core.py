"""Prepare an optional, host-matching EasyLink-Core for Flutter development and release builds."""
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


def build(target, release=False):
    if release and target == 'macos':
        sys.exit('macOS currently supports debug builds only.')
    profile = 'release' if release else 'debug'
    flags = ['--locked', '--lib']
    if release:
        flags.append('--release')
    if not (CORE / '.upstream/packages/core/Cargo.toml').is_file():
        sys.exit('Run sh prepare.sh in the sibling EasyLink-Core repository first.')
    if target == 'android':
        with tempfile.TemporaryDirectory() as staging:
            subprocess.run([
                'cargo', 'ndk', '--platform', '24', '-t', ABIS[0], '-t', ABIS[1],
                '-o', staging, 'build', *flags,
            ], cwd=CORE, check=True)
            for abi in ABIS:
                lib = Path(abi) / 'libeasylink_core.so'
                stage(Path(staging) / lib, APP / 'android/app/src' / profile / 'jniLibs' / lib)
        return

    expected_os, name = {
        'windows': ('win32', 'easylink_core.dll'),
        'macos': ('darwin', 'libeasylink_core.dylib'),
    }[target]
    if sys.platform != expected_os:
        sys.exit(f'Build the {target} library on a {target} host.')
    artifacts = CORE / 'target'
    subprocess.run(['cargo', 'build', *flags, '--target-dir', str(artifacts)],
                   cwd=CORE, check=True)
    native = APP / target / 'native'
    stage(artifacts / profile / name, (native / 'release' if release else native) / name)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('target', choices=('windows', 'macos', 'android'))
    parser.add_argument('--release', action='store_true',
                        help='Stage a release build for Android or Windows')
    args = parser.parse_args()
    try:
        build(args.target, args.release)
    except (OSError, subprocess.CalledProcessError) as exc:
        sys.exit(f'{exc}\nBuild failed. Do not run with a previously staged library.')
