"""Offline tests. All external calls are mocked, even on a configured laptop."""
import base64
import json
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

    def test_denied_access_never_echoes_github_output(self):
        self.external.side_effect = None
        self.external.return_value.returncode = 1
        self.external.return_value.stderr = b"HTTP 403 " + self.secret.encode()
        with self.assertRaisesRegex(signing.Stop, "403") as failure:
            signing.gh_get("user")
        self.assertNotIn(self.secret, str(failure.exception) + self.output.getvalue())

    def test_setup_checks_environment_before_vault_creation(self):
        self.replace("android_signing.run", return_value=b"")
        self.replace("android_signing.prepare_environment", side_effect=signing.Stop("denied"))
        create = self.replace("android_signing.create_vault")
        with self.assertRaisesRegex(signing.Stop, "denied"):
            signing.setup()
        create.assert_not_called()

    def test_create_main_only_environment_if_absent(self):
        self.replace("android_signing.admin", return_value=("owner", 123))
        self.replace("android_signing.signing_switch", return_value=b"false")
        self.replace("android_signing.environment_exists", return_value=False)
        self.replace("android_signing.preflight", return_value=("owner", 12))
        self.replace("builtins.input", return_value="CREATE android-signing")
        client = self.replace("android_signing.run")
        self.assertEqual(signing.prepare_environment(), ("owner", 12))
        put, post = client.call_args_list
        self.assertEqual(put.args[0][-4:], ["PUT", signing.API, "--input", "-"])
        self.assertEqual(json.loads(put.kwargs["data"]), {"deployment_branch_policy": {
            "protected_branches": False, "custom_branch_policies": True}})
        self.assertEqual(post.args[0][-6:], ["POST", signing.API + "/deployment-branch-policies",
                                             "-f", "type=branch", "-f", "name=main"])

    def test_never_relax_or_replace_an_existing_environment(self):
        self.replace("android_signing.admin", return_value=("owner", 123))
        self.replace("android_signing.signing_switch", return_value=b"")
        self.replace("android_signing.preflight", side_effect=signing.Stop("verify policy"))
        self.replace("builtins.input", return_value="CREATE android-signing")
        client = self.replace("android_signing.run")
        for states in ([True], [False, True]):
            with patch("android_signing.environment_exists", side_effect=states):
                with self.assertRaises(signing.Stop):
                    signing.prepare_environment()
        client.assert_not_called()

    def test_require_complete_environment_list_and_exact_repo(self):
        gh = self.replace("android_signing.gh_get")
        gh.return_value = {"total_count": 101, "environments": []}
        with self.assertRaises(signing.Stop):
            signing.environment_exists()
        for name, main, admin in ((signing.REPO, "dev", True), (signing.REPO, "main", False),
                                  ("fake/EasyLink", "main", True)):
            gh.return_value = {"full_name": name, "default_branch": main, "permissions": {"admin": admin}}
            with self.assertRaises(signing.Stop):
                signing.admin()

    def test_wizard_requires_verified_matching_backup(self):
        self.replace("android_signing.run", return_value=b"")
        self.replace("android_signing.prepare_environment", return_value=("owner", 12))
        self.replace("android_signing.metadata", return_value={})
        self.replace("android_signing.password", return_value=self.secret)
        self.replace("android_signing.separate_volumes")
        self.replace("android_signing.fingerprint", return_value=self.digest)
        self.replace("android_signing.confirm")
        upload = self.replace("android_signing.upload")
        other = self.root / "offline"
        other.mkdir()
        signing.save(other, signing.STORE, b"changed bytes")
        signing.save(other, signing.PIN, self.digest.encode())
        with patch("builtins.input", side_effect=[str(self.folder), str(other)]):
            with self.assertRaisesRegex(signing.Stop, "不一致"):
                signing.setup()
        upload.assert_not_called()

    def test_no_activation_if_receipts_incomplete_or_cancelled(self):
        command = self.mock_remote()
        target = ("maintainer", 5)
        with self.assertRaisesRegex(signing.Stop, "已取消"):
            signing.activate(self.folder, self.digest, target)
        with patch("builtins.input", return_value="ENABLE EasyLink"):
            with self.assertRaisesRegex(signing.Stop, "缺少密钥回执"):
                signing.activate(self.folder, self.digest, target)
            with self.assertRaisesRegex(signing.Stop, "变化"):
                signing.activate(self.folder, self.digest, ("different", 5))
        command.assert_not_called()

    def test_end_to_end_wizard_can_resume_after_declining_activation(self):
        target = ("maintainer", 5)
        new, other = self.root / "new", self.root / "backup"
        self.replace("android_signing.prepare_environment", return_value=target)
        self.replace("android_signing.preflight", return_value=target)
        self.replace("android_signing.password", return_value=self.secret)
        self.replace("android_signing.separate_volumes")
        self.replace("android_signing.fingerprint", return_value=self.digest)
        self.replace("android_signing.signing_switch", return_value=b"true")
        remote, commands = {}, []
        self.replace("android_signing.metadata", side_effect=remote.copy)

        def fake_gh(args, *, data=None, extra=None):
            commands.append(args)
            if args[:2] == ["keytool", "-genkeypair"]:
                signing.save(new, signing.STORE, self.data)
            elif args[:3] == ["gh", "secret", "set"]:
                self.assertEqual((other / signing.STORE).read_bytes(), self.data)
                self.assertNotIn(args[3], remote)
                remote[args[3]] = "timestamp"
            elif args[:3] == ["gh", "variable", "set"]:
                self.assertEqual(set(remote), set(signing.NAMES))
                self.assertEqual(args[3:], [signing.SWITCH, "--repo", "github.com/" + signing.REPO,
                                            "--body", "true"])
            else:
                self.assertEqual(args, ["keytool", "-help"])

        self.replace("android_signing.run", side_effect=fake_gh)
        steps = [f'"{new}"', str(other), "CREATE EasyLink", "CHECK BACKUP", "ONLINE",
                 "UPLOAD " + self.digest, "cancel"]
        with patch("builtins.input", side_effect=steps), self.assertRaisesRegex(signing.Stop, "已取消"):
            signing.setup()
        self.assertEqual(len(remote), 5)
        self.assertFalse(any("variable" in c for c in commands))
        steps = [str(new), str(other), "VERIFY EasyLink", "CHECK BACKUP", "ONLINE", "ENABLE EasyLink", ""]
        with patch("builtins.input", side_effect=steps):
            signing.setup()
        self.assertEqual(sum("-genkeypair" in c for c in commands), 1)
        self.assertEqual(sum("variable" in c for c in commands), 1)
        self.assertEqual(sum("secret" in c for c in commands), 5)
        self.assertFalse(any("workflow" in c for c in commands))
        logs = self.output.getvalue() + repr(commands)
        self.assertNotIn(self.secret, logs)
        self.assertNotIn(base64.b64encode(self.data).decode(), logs)

    def test_dispatch_requires_explicit_consent_matching_target_switch_and_receipts(self):
        target = ("maintainer", 5)
        client = self.replace("android_signing.run")
        gh = self.replace("android_signing.gh_get")
        state = self.replace("android_signing.signing_switch", return_value=b"false")
        receipt = self.replace("android_signing.receipts", return_value={})
        authorize = self.replace("builtins.input", return_value="")
        signing.offer_build(self.folder, self.digest, target)
        gh.assert_not_called()
        self.assertIn("https://github.com/EasyLinkLabs/EasyLink/actions/workflows/build.yml",
                      self.output.getvalue())
        authorize.return_value = "BUILD EasyLink"
        checks = [
            {"login": "maintainer"},
            {"id": 5, "name": signing.ENVIRONMENT,
             "deployment_branch_policy": {"custom_branch_policies": True}},
            {"total_count": 1, "branch_policies": [{"name": "main", "type": "branch"}]},
        ]
        gh.side_effect = checks * 4
        with self.assertRaisesRegex(signing.Stop, "开关状态"):
            signing.offer_build(self.folder, self.digest, target)
        state.return_value = b"true"
        with self.assertRaisesRegex(signing.Stop, "变化"):
            signing.offer_build(self.folder, self.digest, ("other", 5))
        with self.assertRaisesRegex(signing.Stop, "回执不完整"):
            signing.offer_build(self.folder, self.digest, target)
        client.assert_not_called()
        receipt.return_value = dict.fromkeys(signing.NAMES, "server-time")
        signing.offer_build(self.folder, self.digest, target)
        client.assert_called_once_with(["gh", "workflow", "run", "build.yml", "--ref", "main",
                                        "--repo", "github.com/EasyLinkLabs/EasyLink"])


if __name__ == "__main__":
    unittest.main()
