"""Exercise the actual release policy with synthetic metadata, without GitHub."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from textwrap import dedent
import unittest


WORKFLOW = (Path(__file__).resolve().parents[1] / ".github/workflows/release.yml").read_text()
POLICY = dedent(WORKFLOW.split('python3 - "$fingerprint" <<\'PY\'\n', 1)[1].split('\n          PY\n', 1)[0])
PIN = 'a' * 64


def release(tag, digest):
    return dict(id=491037112, tag_name=tag, draft=False, prerelease=False,
                body=f'APK 签名证书 SHA-256 为 `{digest}`。')


class AndroidPublishPolicy(unittest.TestCase):
    def permits(self, releases):
        with tempfile.TemporaryDirectory() as directory:
            Path(directory, 'releases.json').write_text(json.dumps(releases))
            result = subprocess.run([sys.executable, '-I', '-c', POLICY, PIN],
                                    cwd=directory, capture_output=True)
            return result.returncode == 0

    def test_single_supported_migration(self):
        previous = release('v0.8.0', 'b' * 64)
        self.assertTrue(self.permits([previous]))
        self.assertFalse(self.permits([]))
        self.assertFalse(self.permits([dict(previous, id=123)]))

    def test_every_fixed_signature_must_match_even_when_out_of_order(self):
        history = [release('build-9', ''), release('v0.8.2', PIN),
                   release('v0.8.0', 'b' * 64), release('v0.8.1', PIN)]
        self.assertTrue(self.permits(history))
        for bad in ['c' * 64, 'missing']:
            self.assertFalse(self.permits(history + [release('v0.10.0', bad)]))
        ambiguous = release('v0.9.0', PIN)
        ambiguous['body'] *= 2
        self.assertFalse(self.permits(history + [ambiguous]))
        self.assertTrue(self.permits(history + [dict(ambiguous, draft=True)]))

    def test_publishing_requires_signed_job_and_upgrade(self):
        for name in ('Download only the expected raw artifacts and verify SHA-256',
                     'Sign Windows update metadata',
                     'Publish a complete pair as the latest release'):
            step = WORKFLOW.split('- name: ' + name + '\n', 1)[1].split('- name:', 1)[0]
            self.assertIn("steps.build.outputs.publish == 'true' && "
                          "steps.signing.outputs.preview_only != 'true'", step)
        self.assertIn('secrets.EASYLINK_UPDATE_KEY', WORKFLOW)
        self.assertIn('openssl pkeyutl -sign -rawin', WORKFLOW)
        self.assertIn('[[ "$ANDROID_SIGNING" == success ]]', WORKFLOW)
        self.assertIn('.name=="android-upgrade" and .conclusion=="success"', WORKFLOW)


if __name__ == '__main__':
    unittest.main()
