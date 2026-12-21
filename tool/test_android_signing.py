"""Offline tests. All external calls are mocked, even on a configured laptop."""
import base64
from contextlib import redirect_stdout
from io import StringIO
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import android_signing as signing


class SigningTests(unittest.TestCase):
    def replace(self, target, **options):
        patcher = patch(target, **options)
        self.addCleanup(patcher.stop)
        return patcher.start()

    def setUp(self):
        self.external = self.replace("subprocess.run", side_effect=AssertionError("unexpected command"))
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.folder = self.root / "vault"
        self.folder.mkdir()
        self.data = b"dummy bytes only"
        self.digest = "a" * 64
        self.secret = "test input, never a real password"
        signing.save(self.folder, signing.STORE, self.data)
        signing.save(self.folder, signing.PIN, self.digest.encode())
        self.output = StringIO()
        muted = redirect_stdout(self.output)
        muted.__enter__()
        self.addCleanup(muted.__exit__, None, None, None)

    def test_local_interactive_only(self):
        with patch.dict(os.environ, {"CI": "true"}), self.assertRaises(signing.Stop):
            signing.local_only()
        with patch.dict(os.environ, clear=True), patch("sys.stdin.isatty", return_value=False):
            with self.assertRaises(signing.Stop):
                signing.local_only()
        with patch("builtins.input", return_value="yes"), self.assertRaises(signing.Stop):
            signing.confirm("CREATE EasyLink")

    def test_no_overwrite_or_git_storage(self):
        with self.assertRaises(signing.Stop):
            signing.directory(self.folder, new=True)
        with self.assertRaises(FileExistsError):
            signing.save(self.folder, signing.STORE, b"change")
        (self.root / ".git").mkdir()
        with self.assertRaises(signing.Stop):
            signing.directory(self.root / "new", new=True)
        self.assertEqual((self.folder / signing.STORE).read_bytes(), self.data)

    def test_reject_backup_on_same_volume_before_creation(self):
        argv = ["signing", "create", str(self.root / "new"), str(self.root / "copy")]
        self.replace("android_signing.local_only")
        self.replace("os.umask")
        with patch("sys.argv", argv), self.assertRaises(signing.Stop):
            signing.main()
        self.assertFalse((self.root / "new").exists())
        self.assertFalse((self.root / "copy").exists())

    def test_backup_contains_only_store_and_pin_and_checks_both(self):
        fp = self.replace("android_signing.fingerprint", return_value=self.digest)
        offline = self.root / "backup"
        signing.backup(self.folder, offline, self.secret)
        self.assertEqual([call.args[0] for call in fp.call_args_list], [self.folder, offline])
        self.assertEqual({p.name for p in offline.iterdir()}, {signing.STORE, signing.PIN})
        self.assertEqual((offline / signing.STORE).read_bytes(), self.data)
        fp.return_value = "b" * 64
        with self.assertRaises(signing.Stop):
            signing.verify(offline, self.secret)

    def test_keytool_never_passes_password_as_argument_or_displays_errors(self):
        self.external.side_effect = None
        self.external.return_value.returncode = 1
        self.external.return_value.stderr = self.secret.encode()
        with self.assertRaises(signing.Stop) as failure:
            signing.fingerprint(self.folder, self.secret)
        self.assertNotIn(self.secret, str(failure.exception) + self.output.getvalue())
        self.assertNotIn(self.secret, repr(self.external.call_args.args))
        self.assertEqual(self.external.call_args.kwargs["env"]["EL_STORE_PASSWORD"], self.secret)

    def test_reject_tag_and_active_environment(self):
        gh = self.replace("android_signing.gh_get")
        run = self.replace("android_signing.run", return_value=b"true\n")
        for kind in ("tag", "branch"):
            gh.side_effect = [
                {"login": "maintainer"},
                {"id": 5, "name": signing.ENVIRONMENT,
                 "deployment_branch_policy": {"custom_branch_policies": True}},
                {"total_count": 1, "branch_policies": [{"name": "main", "type": kind}]},
            ]
            with self.assertRaises(signing.Stop):
                signing.preflight()
        self.assertEqual(run.call_count, 1)

    def mock_remote(self):
        self.replace("android_signing.fingerprint", return_value=self.digest)
        self.replace("android_signing.preflight", return_value=("maintainer", 5))
        self.replace("builtins.input", return_value="UPLOAD " + self.digest)
        self.remote = {}
        self.replace("android_signing.metadata", side_effect=self.remote.copy)
        self.writes = {}

        def write(args, *, data):
            self.assertEqual(args[:3], ["gh", "secret", "set"])
            self.assertEqual(args[4:], ["--env", "android-signing", "--repo",
                                        "github.com/EasyLinkLabs/EasyLink"])
            self.assertNotIn(args[3], self.remote)
            self.assertNotIn(self.secret, repr(args))
            self.assertNotIn(base64.b64encode(self.data).decode(), repr(args))
            self.writes[args[3]] = data
            self.remote[args[3]] = "server-time"

        return self.replace("android_signing.run", side_effect=write)

    def test_resume_only_matching_receipts_without_overwrite_or_leaks(self):
        command = self.mock_remote()
        first = signing.NAMES[0]
        self.remote[first] = "first-write"
        receipt = self.folder / signing.LOG
        receipt.write_text(f'[5, "{self.digest}", "{first}", "first-write"]\n', encoding="utf-8")
        signing.upload(self.folder, self.secret)
        signing.upload(self.folder, self.secret)
        self.assertEqual(command.call_count, 4)
        self.assertEqual(self.writes["ANDROID_KEYSTORE_BASE64"], base64.b64encode(self.data))
        self.assertEqual(self.writes["ANDROID_STORE_PASSWORD"], self.secret.encode())
        self.assertEqual(self.writes["ANDROID_KEY_PASSWORD"], self.secret.encode())
        logs = self.output.getvalue() + receipt.read_text(encoding="utf-8")
        self.assertNotIn(self.secret, logs)
        self.assertNotIn(base64.b64encode(self.data).decode(), logs)
        self.remote[first] = "changed"
        with self.assertRaises(signing.Stop):
            signing.upload(self.folder, self.secret)
        self.assertEqual(command.call_count, 4)

    def test_unknown_existing_secret_or_lost_receipt_blocks_upload(self):
        command = self.mock_remote()
        self.remote[signing.NAMES[-1]] = "unexpected"
        with self.assertRaises(signing.Stop):
            signing.upload(self.folder, self.secret)
        command.assert_not_called()

    def test_remote_change_after_confirmation_aborts(self):
        command = self.mock_remote()
        with patch("android_signing.metadata", side_effect=[{}, {"ANDROID_KEY_ALIAS": "new"}]):
            with self.assertRaises(signing.Stop):
                signing.upload(self.folder, self.secret)
        command.assert_not_called()

    def test_account_change_before_first_write_aborts(self):
        command = self.mock_remote()
        accounts = [("maintainer", 5), ("different", 5)]
        with patch("android_signing.preflight", side_effect=accounts):
            with self.assertRaises(signing.Stop):
                signing.upload(self.folder, self.secret)
        command.assert_not_called()

    def test_uncertain_network_outcome_does_not_create_false_receipt(self):
        command = self.mock_remote()
        command.side_effect = signing.Stop("permission denied")
        with self.assertRaises(signing.Stop):
            signing.upload(self.folder, self.secret)
        self.assertFalse((self.folder / signing.LOG).exists())


if __name__ == "__main__":
    unittest.main()
