"""Prepare minimal camera host entitlements from a decoded distribution profile."""
import datetime
import pathlib
import plistlib
import re
import sys

HOST = 'io.easylinklabs.easylink'


def host_rights(profile, team):
    rights = profile['Entitlements']
    app_id = f'{team}.{HOST}'
    if (not re.fullmatch(r'[A-Z0-9]{10}', team)
            or team not in profile['TeamIdentifier']
            or rights.get('com.apple.application-identifier') != app_id
            or rights.get('com.apple.developer.team-identifier') != team
            or rights.get('com.apple.developer.system-extension.install') is not True
            or app_id not in rights.get('com.apple.security.application-groups', [])
            or rights.get('get-task-allow') or rights.get('com.apple.security.get-task-allow')
            or profile['ExpirationDate'] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)):
        raise ValueError("A valid distribution profile for the host, group and extension is required")
    return {
        'com.apple.application-identifier': app_id,
        'com.apple.developer.team-identifier': team,
        'com.apple.developer.system-extension.install': True,
        'com.apple.security.application-groups': [app_id],
    }


if __name__ == '__main__':
    output = pathlib.Path(sys.argv[3])
    base = pathlib.Path(__file__).resolve().parents[1] / 'app/macos/Runner/Release.entitlements'
    entitlements = plistlib.loads(base.read_bytes())
    entitlements.update(host_rights(plistlib.loads(pathlib.Path(sys.argv[1]).read_bytes()), sys.argv[2]))
    with output.open('xb') as stream:
        plistlib.dump(entitlements, stream)
