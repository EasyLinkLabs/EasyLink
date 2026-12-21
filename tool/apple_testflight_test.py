"""No developer account, keychain, native tool or network access required."""
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

import apple_testflight as tf

TEAM = 'ABCDE12345'


class TestFlightTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.archive = self.root / 'EasyLink.xcarchive'
        self.output = self.root / 'EasyLink.ipa'
        self.app = self.archive / 'Products/Applications/Runner.app'
        self.share = self.app / 'PlugIns/EasyLinkShare.appex'
        self.share.mkdir(parents=True)
        for target, identifier, exe in [(self.app, tf.HOST, 'Runner'),
                                        (self.share, tf.HOST + '.share', 'EasyLinkShare')]:
            (target / exe).write_bytes(b'binary')
            (target / 'Info.plist').write_bytes(plistlib.dumps({
                'DTPlatformName': 'iphoneos',
                'CFBundleIdentifier': identifier,
                'CFBundleExecutable': exe,
                'CFBundleShortVersionString': '0.8.0',
                'CFBundleVersion': '2',
            }))

    def test_unsigned_check(self):
        with patch('subprocess.run', side_effect=AssertionError('No signatures needed')):
            self.assertEqual(tf.check_app(self.app), ('0.8.0', '2'))
        path = self.share / 'Info.plist'
        info = plistlib.loads(path.read_bytes())
        for bad in [{'DTPlatformName': 'iphonesimulator'}, {'CFBundleIdentifier': tf.HOST},
                    {'CFBundleShortVersionString': '0.7.0'}, {'CFBundleVersion': '1'}]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                path.write_bytes(plistlib.dumps({**info, **bad}))
                tf.check_app(self.app)

    def test_distribution_rights(self):
        app_id = TEAM + '.' + tf.HOST
        rights = {
            'com.apple.developer.team-identifier': TEAM,
            'application-identifier': app_id,
            'com.apple.security.application-groups': [tf.GROUP],
            'keychain-access-groups': [app_id],
            'get-task-allow': False,
            'beta-reports-active': True,
        }
        tf.check_rights(rights, TEAM, tf.HOST, True)
        for bad in [{'com.apple.developer.team-identifier': 'OTHER'},
                    {'application-identifier': app_id + '.share'},
                    {'com.apple.security.application-groups': []},
                    {'keychain-access-groups': [app_id + '.share']},
                    {'get-task-allow': True}, {'beta-reports-active': False}]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                tf.check_rights({**rights, **bad}, TEAM, tf.HOST, True)

    @patch.object(tf.sys, 'platform', 'darwin')
    def test_export_only(self):
        def run(args, check):
            self.assertTrue(check)
            if args[0] == 'ditto':
                return
            self.assertEqual(args[:2], ['xcodebuild', '-exportArchive'])
            self.assertNotIn('-allowProvisioningUpdates', args)
            options = plistlib.loads(args[args.index('-exportOptionsPlist') + 1].read_bytes())
            self.assertEqual(options, {'method': 'app-store-connect', 'destination': 'export',
                                       'teamID': TEAM, 'signingStyle': 'automatic',
                                       'manageAppVersionAndBuildNumber': False})
            out = args[args.index('-exportPath') + 1]
            out.mkdir()
            (out / 'EasyLink.ipa').write_bytes(b'ipa')

        with patch.object(tf, 'check_app', return_value=('0.8.0', '2')) as verify, \
                patch('subprocess.run', side_effect=run):
            with self.assertRaises(ValueError):
                tf.export(self.archive, 'wrong', self.output)
            verify.side_effect = [('0.8.0', '2'), ('0.8.0', '3')]
            with self.assertRaises(ValueError):
                tf.export(self.archive, TEAM, self.output)
            self.assertFalse(self.output.exists())
            verify.side_effect = None
            tf.export(self.archive, TEAM, self.output)
            self.assertTrue(verify.call_args.kwargs['distribution'])
            self.assertEqual(self.output.read_bytes(), b'ipa')
            with self.assertRaises(ValueError):
                tf.export(self.archive, TEAM, self.output)


if __name__ == '__main__':
    unittest.main()
