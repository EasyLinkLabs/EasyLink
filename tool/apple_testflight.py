"""Check iPhone device builds or export one locally signed archive for TestFlight."""
import argparse
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

HOST = 'io.easylinklabs.easylink'
GROUP = 'group.' + HOST


def export_options(team):
    if not re.fullmatch(r'[A-Z0-9]{10}', team):
        raise ValueError('Expected the 10-character Apple team ID')
    return {
        'method': 'app-store-connect',
        'destination': 'export',
        'teamID': team,
        'signingStyle': 'automatic',
        'manageAppVersionAndBuildNumber': False,
    }


def check_rights(rights, team, identifier, distribution):
    app_id = team + '.' + identifier
    if (rights.get('com.apple.developer.team-identifier') != team
            or rights.get('application-identifier') != app_id
            or rights.get('com.apple.security.application-groups') != [GROUP]
            or rights.get('keychain-access-groups') != [app_id]):
        raise ValueError(f'Unexpected team, identifier, App Group or keychain group for {identifier}')
    if distribution and (rights.get('get-task-allow', False) is not False
                         or (identifier == HOST and rights.get('beta-reports-active') is not True)):
        raise ValueError(f'Expected a TestFlight distribution signature for {identifier}')


def check_app(app, team=None, distribution=False):
    """CI checks unsigned metadata. Local export also verifies both signatures."""
    version = None
    for bundle, identifier, exe in [
        (app, HOST, 'Runner'),
        (app / 'PlugIns/EasyLinkShare.appex', HOST + '.share', 'EasyLinkShare'),
    ]:
        info = plistlib.loads((bundle / 'Info.plist').read_bytes())
        if (info['DTPlatformName'] != 'iphoneos' or info['CFBundleIdentifier'] != identifier
                or info['CFBundleExecutable'] != exe or not (bundle / exe).is_file()):
            raise ValueError(f'Expected the iOS device build of {exe}')
        current = (info['CFBundleShortVersionString'], info['CFBundleVersion'])
        if (not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', current[0])
                or not re.fullmatch(r'[1-9][0-9]*(?:\.[0-9]+){0,2}', current[1])
                or (version and version != current)):
            raise ValueError('Expected matching version and build numbers')
        version = current
        if team is not None:
            subprocess.run(['codesign', '--verify', '--deep', '--strict', bundle], check=True)
            rights = subprocess.check_output(['codesign', '-d', '--entitlements', '-', bundle])
            check_rights(plistlib.loads(rights), team, identifier, distribution)
    return version


def export(archive, team, output):
    if sys.platform != 'darwin':
        raise ValueError('Export requires Xcode on macOS')
    if output.suffix != '.ipa' or output.exists() or output.is_symlink():
        raise ValueError('Use a new .ipa path')
    options = export_options(team)
    version = check_app(archive / 'Products/Applications/Runner.app', team)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        work = Path(tmp)
        config, destination = work / 'ExportOptions.plist', work / 'export'
        config.write_bytes(plistlib.dumps(options))
        # Do not ask Xcode to upload the app or manage developer portal resources.
        subprocess.run(['xcodebuild', '-exportArchive', '-archivePath', archive,
                        '-exportOptionsPlist', config, '-exportPath', destination], check=True)
        packages = list(destination.glob('*.ipa'))
        if len(packages) != 1:
            raise ValueError('Expected a single exported IPA')
        subprocess.run(['ditto', '-x', '-k', packages[0], work / 'verify'], check=True)
        actual = check_app(work / 'verify/Payload/Runner.app', team, distribution=True)
        if version != actual:
            raise ValueError('The exported version differs from the signed archive')
        os.link(packages[0], output)
    return version


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    check = commands.add_parser('check', help='check metadata only, including unsigned builds')
    check.add_argument('app', type=Path)
    signed = commands.add_parser('export', help='export and verify a local signed Xcode archive')
    signed.add_argument('archive', type=Path)
    signed.add_argument('team')
    signed.add_argument('output', type=Path)
    args = parser.parse_args()
    try:
        if args.command == 'check':
            version = check_app(args.app)
        else:
            version = export(args.archive, args.team, args.output)
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException, subprocess.CalledProcessError) as exc:
        parser.exit(1, f'Failed to {args.command}: {exc}\n')
    print(f'iOS {args.command} passed for {version[0]} ({version[1]}). Nothing uploaded.')


if __name__ == '__main__':
    main()
