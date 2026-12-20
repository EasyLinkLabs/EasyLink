"""Prepare an optional, host-matching EasyLink-Core for Flutter development and release builds."""
import argparse
import os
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


def build_apple(target, profile, flags):
    if sys.platform != 'darwin':
        sys.exit('Apple targets require macOS and Xcode.')
    if target == 'ios-simulator' and profile != 'debug':
        sys.exit('Use a Flutter debug build for the simulator.')
    triples = {
        'ios': ('aarch64-apple-ios',),
        'ios-simulator': ('aarch64-apple-ios-sim', 'x86_64-apple-ios'),
        'macos': ('aarch64-apple-darwin', 'x86_64-apple-darwin'),
    }[target]
    ios = target != 'macos'
    name = 'libeasylink_core.a' if ios else 'libeasylink_core.dylib'
    artifacts = CORE / 'target'
    build = ['rustc', '--crate-type', 'staticlib'] if ios else ['build']
    env = dict(os.environ)
    if ios:
        env.pop('MACOSX_DEPLOYMENT_TARGET', None)
        env['IPHONEOS_DEPLOYMENT_TARGET'] = '13.0'
    else:
        env.pop('IPHONEOS_DEPLOYMENT_TARGET', None)
        env['MACOSX_DEPLOYMENT_TARGET'] = '11.0'
    libraries = []
    for triple in triples:
        subprocess.run(['cargo', *build, *flags, '--target', triple,
                        '--target-dir', str(artifacts)], cwd=CORE, env=env, check=True)
        libraries.append(artifacts / triple / profile / name)
    if ios:
        sdk = 'iphoneos' if target == 'ios' else 'iphonesimulator'
        destination = APP / 'ios/native' / profile / sdk
    else:
        destination = APP / 'macos/native/release'
    destination.mkdir(parents=True, exist_ok=True)
    if len(libraries) == 1:
        stage(libraries[0], destination / name)
    else:
        subprocess.run(['xcrun', 'lipo', '-create', *libraries,
                        '-output', destination / name], check=True)
        print('Prepared', (destination / name).relative_to(ROOT))
    if ios:
        # Keep FFI entry points alive through dead stripping. Include flags only
        # for the SDK and profile that were explicitly staged.
        symbols = ['el_start_v1', 'el_command', 'el_poll', 'el_free', 'el_close']
        retain = ' '.join('-Wl,-u,_' + symbol for symbol in symbols)
        archive = f'$(PROJECT_DIR)/native/{profile}/{sdk}/{name}'
        (destination / 'Core.xcconfig').write_text(
            f'EASYLINK_CORE_FLAGS[sdk={sdk}*] = {retain} -Wl,-export_dynamic '
            f'-Xlinker -force_load -Xlinker "{archive}" '
            '-framework Security -framework SystemConfiguration -framework CoreFoundation '
            '-liconv -lresolv -lz\n', encoding='utf-8')


def build(target, release=False):
    profile = 'release' if release else 'debug'
    flags = ['--locked', '--lib']
    if release:
        flags.append('--release')
    if not (CORE / '.upstream/packages/core/Cargo.toml').is_file():
        sys.exit('Run sh prepare.sh in the sibling EasyLink-Core repository first.')
    if target in ('ios', 'ios-simulator') or (target == 'macos' and release):
        return build_apple(target, profile, flags)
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
    parser.add_argument('target', choices=('windows', 'macos', 'android', 'ios', 'ios-simulator'))
    parser.add_argument('--release', action='store_true',
                        help='Stage a release build for Android, Windows, macOS or iOS devices')
    args = parser.parse_args()
    try:
        build(args.target, args.release)
    except (OSError, subprocess.CalledProcessError) as exc:
        sys.exit(f'{exc}\nBuild failed. Do not run with a previously staged library.')
