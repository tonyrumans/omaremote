#!/usr/bin/env python3
"""Security hardening tests for OmaRemote 0.4.0.

Run with the rest of the suite: python3 -m unittest discover -s tests -v
"""

from __future__ import annotations

import json
import os
import stat
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_omaremote import HELPER, ROOT, SECRET, HelperCase  # noqa: E402


class HardeningCase(HelperCase):
    def cred_text(self, name="studio-nas"):
        return self.creds(name).read_text()

    def mount_smb(self, name="studio-nas"):
        """Toggle on with gio stubbed; returns (code, data, list of gio calls)."""
        calls = []

        def fake_run(argv, timeout=10, stdin_data=None, extra_env=None):
            calls.append((list(argv), stdin_data))
            return subprocess.CompletedProcess(argv, 0, "", "")

        self.m.gvfs_smb_mounted = lambda share: (True, str(self.run_dir / "gvfs" / "smb-share"))
        with mock.patch.object(self.m, "run_cmd", side_effect=fake_run):
            code, data = self.run_cli("shares", "toggle", "--name", name, "on")
        gio = [c for c in calls if "gio" in os.path.basename(c[0][2] if len(c[0]) > 2 else c[0][0])
               or any(part == "gio" for part in c[0])]
        return code, data, gio


class CredentialBindingTests(HardeningCase):
    def test_credential_file_records_target(self):
        self.add_smb(password=SECRET)
        text = self.cred_text()
        self.assertIn("host=studio-nas.local\n", text)
        self.assertIn("share=projects\n", text)
        self.assertIn("username=devuser\n", text)

    def test_password_dropped_when_host_changes(self):
        self.add_smb(password=SECRET)
        code, data = self.run_cli("shares", "update", "--name", "studio-nas", "--type", "smb",
                                  "--host", "other-nas.local", "--share", "projects", "--username", "devuser")
        self.assertEqual(code, 0, data)
        self.assertTrue(data["passwordDropped"])
        self.assertFalse(self.creds("studio-nas").exists())
        self.assertFalse(data["share"]["hasPassword"])

    def test_password_dropped_when_share_changes(self):
        self.add_smb(password=SECRET)
        code, data = self.run_cli("shares", "update", "--name", "studio-nas", "--type", "smb",
                                  "--host", "studio-nas.local", "--share", "projects2", "--username", "devuser")
        self.assertEqual(code, 0, data)
        self.assertTrue(data["passwordDropped"])
        self.assertFalse(self.creds("studio-nas").exists())

    def test_password_dropped_when_username_changes(self):
        self.add_smb(password=SECRET)
        code, data = self.run_cli("shares", "update", "--name", "studio-nas", "--type", "smb",
                                  "--host", "studio-nas.local", "--share", "projects", "--username", "otheruser")
        self.assertEqual(code, 0, data)
        self.assertFalse(self.creds("studio-nas").exists())

    def test_password_dropped_when_domain_changes(self):
        self.add_smb(password=SECRET)
        code, data = self.run_cli("shares", "update", "--name", "studio-nas", "--type", "smb",
                                  "--host", "studio-nas.local", "--share", "projects", "--username", "devuser",
                                  "--domain", "WORKGROUP")
        self.assertEqual(code, 0, data)
        self.assertFalse(self.creds("studio-nas").exists())

    def test_target_change_with_new_password_saves_new_binding(self):
        self.add_smb(password=SECRET)
        code, data = self.run_cli("shares", "update", "--name", "studio-nas", "--type", "smb",
                                  "--host", "other-nas.local", "--share", "projects", "--username", "devuser",
                                  "--password-stdin", stdin="new-secret\n")
        self.assertEqual(code, 0, data)
        text = self.cred_text()
        self.assertIn("host=other-nas.local\n", text)
        self.assertIn("password=new-secret\n", text)
        self.assertNotIn(SECRET, text)
        self.assertTrue(data["share"]["hasPassword"])

    def test_rename_keeps_binding(self):
        self.add_smb(password=SECRET)
        code, _ = self.run_cli("shares", "update", "--name", "studio-nas", "--new-name", "nas2",
                               "--type", "smb", "--host", "studio-nas.local", "--share", "projects")
        self.assertEqual(code, 0)
        code, data, gio = self.mount_smb("nas2")
        self.assertEqual(code, 0, data)
        self.assertTrue(any(stdin and SECRET in stdin for _, stdin in gio))

    def test_mount_refuses_credential_bound_to_other_host(self):
        self.add_smb(password=SECRET)
        # Simulate the config being edited outside the helper.
        cfg = self.home / ".config" / "omaremote" / "config.json"
        data = json.loads(cfg.read_text())
        data["shares"][0]["host"] = "evil-nas.local"
        cfg.write_text(json.dumps(data))
        code, result, gio = self.mount_smb()
        self.assertNotEqual(code, 0)
        self.assertIn("different host", result["error"])
        self.assertFalse(any(stdin and SECRET in stdin for _, stdin in gio), "password must not be sent")
        self.assertEqual(self.m.explain_error({"type": "smb"}, result["error"])["kind"], "password")
        _, status = self.run_cli("status")
        self.assertFalse(status["shares"][0]["hasPassword"])

    def test_mount_refuses_legacy_unbound_credential(self):
        self.add_smb()
        path = self.creds("studio-nas")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"username=devuser\npassword={SECRET}\n")
        path.chmod(0o600)
        code, result, gio = self.mount_smb()
        self.assertNotEqual(code, 0)
        self.assertIn("older version", result["error"])
        self.assertEqual(gio, [])

    def test_mount_sends_bound_credential(self):
        self.add_smb(password=SECRET)
        code, data, gio = self.mount_smb()
        self.assertEqual(code, 0, data)
        self.assertEqual(len(gio), 1)
        self.assertTrue(gio[0][1].endswith(SECRET + "\n"))


class PrivateDirectoryTests(HardeningCase):
    def test_existing_loose_dirs_tightened_on_write(self):
        cfg = self.home / ".config" / "omaremote"
        creds = cfg / "credentials"
        creds.mkdir(parents=True)
        cfg.chmod(0o755)
        creds.chmod(0o755)
        self.add_smb(password=SECRET)
        self.assertEqual(self.mode(cfg), 0o700)
        self.assertEqual(self.mode(creds), 0o700)

    def test_existing_loose_state_dir_tightened(self):
        state_dir = self.run_dir / "omaremote"
        state_dir.mkdir()
        state_dir.chmod(0o755)
        self.m.record_share_error("x", "boom")
        self.assertEqual(self.mode(state_dir), 0o700)
        self.assertEqual(self.mode(state_dir / "state.json"), 0o600)

    def test_symlinked_credentials_dir_refused(self):
        cfg = self.home / ".config" / "omaremote"
        cfg.mkdir(parents=True)
        elsewhere = self.home / "elsewhere"
        elsewhere.mkdir()
        (cfg / "credentials").symlink_to(elsewhere)
        code, data = self.add_smb(password=SECRET)
        self.assertNotEqual(code, 0)
        self.assertIn("symlink", data["error"])
        self.assertEqual(list(elsewhere.iterdir()), [])

    def test_symlinked_config_dir_refused(self):
        (self.home / ".config").mkdir(exist_ok=True)
        elsewhere = self.home / "elsewhere"
        elsewhere.mkdir()
        (self.home / ".config" / "omaremote").symlink_to(elsewhere)
        code, data = self.add_sshfs()
        self.assertNotEqual(code, 0)
        self.assertIn("symlink", data["error"])


class PrivateFileReadTests(HardeningCase):
    def test_symlinked_credential_file_refused(self):
        self.add_smb()
        target = self.home / "stolen"
        target.write_text(f"host=studio-nas.local\nshare=projects\nusername=devuser\npassword={SECRET}\n")
        path = self.creds("studio-nas")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.symlink_to(target)
        with self.assertRaises(self.m.UserError):
            self.m.read_credentials("studio-nas")
        code, data, gio = self.mount_smb()
        self.assertNotEqual(code, 0)
        self.assertEqual(gio, [])

    def test_credential_directory_instead_of_file_refused(self):
        self.add_smb()
        path = self.creds("studio-nas")
        path.mkdir(parents=True)
        with self.assertRaises(self.m.UserError):
            self.m.read_credentials("studio-nas")

    def test_symlinked_config_file_refused(self):
        self.add_sshfs()
        cfg = self.home / ".config" / "omaremote" / "config.json"
        real = self.home / "config-copy.json"
        real.write_text(cfg.read_text())
        cfg.unlink()
        cfg.symlink_to(real)
        code, data = self.run_cli("shares", "list")
        self.assertNotEqual(code, 0)
        self.assertIn("symlink", data["error"])

    def test_symlinked_state_file_ignored(self):
        state_dir = self.run_dir / "omaremote"
        state_dir.mkdir()
        other = self.home / "other-state.json"
        other.write_text(json.dumps({"errors": {"devbox": {"message": "injected"}}}))
        (state_dir / "state.json").symlink_to(other)
        self.assertIsNone(self.m.last_share_error("devbox"))

    def test_foreign_owner_refused(self):
        self.add_smb(password=SECRET)
        real_fstat = os.fstat

        def fake_fstat(fd):
            st = real_fstat(fd)
            fields = list(st)
            fields[4] = os.getuid() + 1
            return os.stat_result(fields)

        with mock.patch.object(self.m.os, "fstat", side_effect=fake_fstat):
            with self.assertRaises(self.m.UserError):
                self.m.read_credentials("studio-nas")


class MountPointSymlinkTests(HardeningCase):
    def setUp(self):
        super().setUp()
        self.mnt = self.home / "mnt"
        self.mnt.mkdir()
        self.outside = self.home / "outside"
        self.outside.mkdir()

    def add_with_mount(self, mp, name="lnk"):
        return self.run_cli("shares", "add", "--name", name, "--type", "sshfs",
                            "--ssh-alias", "dev-box", "--mount-point", mp)

    def test_symlinked_parent_escaping_mnt_rejected(self):
        (self.mnt / "lnk").symlink_to(self.outside)
        code, data = self.add_with_mount("mnt/lnk/escape")
        self.assertNotEqual(code, 0)
        self.assertIn("symlink", data["error"])
        self.assertFalse((self.outside / "escape").exists())

    def test_symlinked_parent_inside_mnt_rejected(self):
        (self.mnt / "real").mkdir()
        (self.mnt / "lnk").symlink_to(self.mnt / "real")
        code, data = self.add_with_mount("mnt/lnk/sub")
        self.assertNotEqual(code, 0)

    def test_symlinked_target_rejected(self):
        (self.mnt / "lnk").symlink_to(self.outside)
        code, data = self.add_with_mount("mnt/lnk")
        self.assertNotEqual(code, 0)

    def test_dotdot_rejected(self):
        code, data = self.add_with_mount(str(self.mnt / "a" / ".." / ".." / "outside"))
        self.assertNotEqual(code, 0)

    def test_normal_nested_mount_point_allowed(self):
        code, data = self.add_with_mount("mnt/a/b", name="ok")
        self.assertEqual(code, 0, data)
        self.assertEqual(data["share"]["mountPoint"], str(self.mnt / "a" / "b"))

    def test_ensure_mount_dir_rechecks_symlink(self):
        code, data = self.add_with_mount("mnt/lnk/escape")
        self.assertEqual(code, 0, data)
        (self.mnt / "lnk").symlink_to(self.outside)
        with self.assertRaises(self.m.UserError):
            self.m.ensure_mount_dir(str(self.mnt / "lnk" / "escape"))
        self.assertFalse((self.outside / "escape").exists())

    def test_link_smb_mount_rechecks_symlink(self):
        share = {"name": "s", "mountPoint": str(self.mnt / "lnk" / "escape")}
        (self.mnt / "lnk").symlink_to(self.outside)
        gvfs = self.run_dir / "gvfs" / "smb"
        gvfs.mkdir(parents=True)
        with self.assertRaises(self.m.UserError):
            self.m.link_smb_mount(share, str(gvfs))
        self.assertFalse((self.outside / "escape").exists())
        self.assertFalse((self.outside / "escape").is_symlink())

    def test_existing_gvfs_link_target_allowed(self):
        gvfs = self.run_dir / "gvfs" / "smb-share:server=nas,share=projects"
        gvfs.mkdir(parents=True)
        (self.mnt / "nas").symlink_to(gvfs)
        self.assertEqual(self.m.validate_mount_point("mnt/nas", "nas"), str(self.mnt / "nas"))


class CliPasswordFlagTests(HardeningCase):
    def run_raw(self, *args, stdin=""):
        return subprocess.run([sys.executable, str(HELPER), *args], input=stdin,
                              capture_output=True, text=True, timeout=20)

    def test_legacy_password_flag_rejected(self):
        for args in (
            ["shares", "add", "--name", "n", "--type", "smb", "--host", "h", "--share", "s", "--password", SECRET],
            ["shares", "update", "--name", "n", "--type", "smb", "--password", SECRET],
            ["shares", "password", "--name", "n", "--password", SECRET],
            ["shares", "password", "--name", "n", "--password=" + SECRET],
        ):
            result = self.run_raw(*args)
            self.assertNotEqual(result.returncode, 0, args)
            self.assertNotIn(SECRET, result.stdout)

    def test_help_has_no_password_value_option(self):
        for cmd in ("add", "update", "password"):
            result = self.run_raw("shares", cmd, "--help")
            self.assertNotIn("--password ", result.stdout + " ")
            self.assertNotIn("--password\n", result.stdout)
            self.assertIn("--password-stdin", result.stdout)

    def test_hint_mentions_password_stdin(self):
        self.add_smb()
        self.m.run_cmd = mock.Mock(side_effect=AssertionError("gio must not run"))
        code, data = self.run_cli("shares", "toggle", "--name", "studio-nas", "on")
        self.assertIn("--password-stdin", data["share"]["problem"]["details"])


class CredentialNewlineTests(HardeningCase):
    def test_stdin_rejects_embedded_carriage_return(self):
        self.add_smb()
        code, data = self.run_cli("shares", "password", "--name", "studio-nas", "--password-stdin",
                                  stdin="abc\rdomain=EVIL\n")
        self.assertNotEqual(code, 0)
        self.assertFalse(self.creds("studio-nas").exists())

    def test_stdin_strips_one_line_ending(self):
        import io
        for raw, want in (("pw\n", "pw"), ("pw\r\n", "pw"), ("pw", "pw"), ("p\rw", None)):
            with mock.patch.object(sys, "stdin", io.StringIO(raw)):
                if want is None:
                    with self.assertRaises(self.m.UserError):
                        self.m.read_password_stdin()
                else:
                    self.assertEqual(self.m.read_password_stdin(), want)

    def test_write_credentials_rejects_newlines(self):
        self.add_smb()
        for kwargs in ({"password": "a\ndomain=EVIL"}, {"password": "a\rb"},
                       {"username": "u\ndomain=EVIL", "password": "p"},
                       {"domain": "d\rx", "password": "p"}):
            args = {"username": "devuser", "password": "p", "domain": ""}
            args.update(kwargs)
            with self.assertRaises(self.m.UserError):
                self.m.write_credentials("studio-nas", args["username"], args["password"], args["domain"],
                                         host="studio-nas.local", share="projects")
        self.assertFalse(self.creds("studio-nas").exists())


class GioStdinTests(HardeningCase):
    share = {"name": "n", "type": "smb", "host": "nas.local", "share": "projects"}

    def test_user_and_domain_in_uri_password_only(self):
        argv, stdin = self.m.smb_mount_command(self.share, "devuser", "WORKGROUP", SECRET)
        self.assertEqual(argv, ["timeout", "8", "gio", "mount", "--", "smb://WORKGROUP;devuser@nas.local/projects"])
        self.assertEqual(stdin, SECRET + "\n")

    def test_user_without_domain_prepends_empty_domain_line(self):
        argv, stdin = self.m.smb_mount_command(self.share, "devuser", "", SECRET)
        self.assertEqual(argv[-1], "smb://devuser@nas.local/projects")
        self.assertEqual(stdin, "\n" + SECRET + "\n")

    def test_no_user_is_anonymous_without_stdin(self):
        argv, stdin = self.m.smb_mount_command(self.share, "", "", None)
        self.assertEqual(argv, ["timeout", "8", "gio", "mount", "--anonymous", "--", "smb://nas.local/projects"])
        self.assertIsNone(stdin)

    def test_special_characters_quoted_in_uri(self):
        argv, _ = self.m.smb_mount_command(self.share, "a;b@c", "d;e", SECRET)
        self.assertEqual(argv[-1], "smb://d%3Be;a%3Bb%40c@nas.local/projects")

    def test_toggle_without_domain_sends_domain_line_then_password(self):
        self.add_smb(password=SECRET)
        code, data, gio = self.mount_smb()
        self.assertEqual(code, 0, data)
        argv, stdin = gio[0]
        self.assertEqual(argv[-1], "smb://devuser@studio-nas.local/projects")
        self.assertEqual(stdin, "\n" + SECRET + "\n")


class QmlHardeningTests(unittest.TestCase):
    def setUp(self):
        manifest = json.loads((ROOT / "manifest.json").read_text())
        self.qml = (ROOT / manifest["entryPoints"]["barWidget"]).read_text()

    def test_close_sheet_clears_password_input(self):
        body = self.qml.split("function closeSheet()", 1)[1].split("\n  }", 1)[0]
        self.assertIn("clearPasswordField()", body)
        clear = self.qml.split("function clearPasswordField()", 1)[1].split("\n  }", 1)[0]
        self.assertIn("shareSheet.passInput.text = \"\"", clear)

    def test_finish_job_clears_job_password(self):
        body = self.qml.split("function finishJob(", 1)[1].split("\n  }", 1)[0]
        self.assertIn("job.stdin = \"\"", body)
        self.assertIn("pendingStdin = \"\"", body)

    def test_panel_warns_when_target_changed(self):
        self.assertIn("targetChanged", self.qml)
        self.assertIn("savedPasswordUsable", self.qml)


if __name__ == "__main__":
    unittest.main()
