#!/usr/bin/env python3
"""Tests for OmaRemote 0.4.0: Folio sidebar integration and small hardening fixes.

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

HOSTS = [
    ("prod-web-01", "10.0.1.12", "deploy"),
    ("staging-db", "10.0.1.24", "admin"),
    ("build-runner", "10.0.2.8", "ci"),
    ("docs-server", "10.0.2.15", "dev"),
    ("qa-runner-02", "10.0.1.30", "ops"),
    ("api-gateway", "10.0.1.31", "ops"),
    ("cache-01", "10.0.1.32", "ops"),
    ("ci-mirror", "10.0.1.33", "ops"),
    ("backup-01", "10.0.1.34", "ops"),
    ("logs-01", "10.0.1.35", "ops"),
]


class FolioCase(HelperCase):
    def setUp(self):
        super().setUp()
        self.m.folio_installed = lambda: True
        lines = []
        for alias, hostname, user in HOSTS:
            lines += [f"Host {alias}", f"  HostName {hostname}", f"  User {user}", ""]
        (self.home / ".ssh" / "config").write_text("\n".join(lines))

    @property
    def plugins(self):
        return self.home / ".local" / "share" / "folio" / "plugins"

    def mode(self, path):
        return stat.S_IMODE(os.lstat(path).st_mode)

    def folio_json(self, *args):
        out = __import__("io").StringIO()
        with mock.patch.object(sys, "argv", ["omaremote", *args]), \
                __import__("contextlib").redirect_stdout(out):
            code = self.m.main()
        return code, json.loads(out.getvalue())

    def add_smb_share(self, name, share=None):
        return self.run_cli("shares", "add", "--name", name, "--type", "smb",
                            "--host", "nas.local", "--share", share or name)


class FolioInstallTests(FolioCase):
    def test_status_defaults_off(self):
        code, data = self.run_cli("folio", "status")
        self.assertEqual(code, 0)
        self.assertFalse(data["enabled"])
        self.assertTrue(data["sharesEnabled"])
        self.assertEqual(data["sshMode"], "pinned-recent")
        self.assertEqual(data["hostCount"], len(HOSTS))
        self.assertFalse((self.plugins / "omaremote").exists())

    def test_enable_installs_two_private_plugins(self):
        code, data = self.run_cli("folio", "enable")
        self.assertEqual(code, 0, data)
        self.assertTrue(data["enabled"])
        self.assertTrue(data["installedOk"])
        shares = self.plugins / "omaremote"
        ssh = self.plugins / "omaremote-ssh"
        for folder in (self.plugins, shares, ssh):
            self.assertEqual(self.mode(folder), 0o700, folder)
        for path in (shares / "manifest.json", ssh / "manifest.json",
                     shares / ".omaremote-plugin", ssh / ".omaremote-plugin"):
            self.assertEqual(self.mode(path), 0o600, path)
        for path in (shares / "shares", shares / "open-share", shares / "upload",
                     ssh / "hosts", ssh / "upload"):
            self.assertEqual(self.mode(path), 0o700, path)
            self.assertTrue(os.access(path, os.X_OK))
        self.assertEqual(self.mode(self.home / ".config" / "omaremote" / "folio.json"), 0o600)
        manifest = json.loads((shares / "manifest.json").read_text())
        self.assertEqual(manifest["folio"], 1)
        self.assertEqual(manifest["section"]["title"], "Remote Shares")
        self.assertEqual(manifest["poll"], {"command": ["./shares"], "every": 15})
        self.assertEqual(manifest["actions"][0]["menu"], "share")
        self.assertEqual(manifest["actions"][0]["to"], "items")
        ssh_manifest = json.loads((ssh / "manifest.json").read_text())
        self.assertEqual(ssh_manifest["section"]["title"], "SSH Hosts")
        self.assertEqual(ssh_manifest["view"]["title"], "All SSH Hosts")
        self.assertLess("omaremote", "omaremote-ssh")

    def test_enable_tightens_loose_existing_plugin_folder(self):
        self.run_cli("folio", "enable")
        os.chmod(self.plugins / "omaremote", 0o755)
        os.chmod(self.plugins / "omaremote" / "shares", 0o755)
        code, data = self.run_cli("folio", "status")
        self.run_cli("folio", "enable")
        self.assertEqual(self.mode(self.plugins / "omaremote"), 0o700)
        self.assertEqual(self.mode(self.plugins / "omaremote" / "shares"), 0o700)

    def test_disable_removes_only_our_plugins_and_keeps_settings(self):
        self.run_cli("folio", "enable")
        self.run_cli("folio", "config", "--pin", "staging-db")
        other = self.plugins / "other-plugin"
        other.mkdir()
        (other / "manifest.json").write_text("{}")
        code, data = self.run_cli("folio", "disable")
        self.assertEqual(code, 0, data)
        self.assertFalse((self.plugins / "omaremote").exists())
        self.assertFalse((self.plugins / "omaremote-ssh").exists())
        self.assertTrue(other.exists())
        self.assertEqual(data["pinned"], ["staging-db"])
        self.run_cli("folio", "enable")
        self.assertTrue((self.plugins / "omaremote-ssh").exists())

    def test_foreign_plugin_folder_is_not_overwritten(self):
        foreign = self.plugins / "omaremote"
        foreign.mkdir(parents=True)
        (foreign / "manifest.json").write_text("{}")
        code, data = self.run_cli("folio", "enable")
        self.assertNotEqual(code, 0)
        self.assertEqual((foreign / "manifest.json").read_text(), "{}")

    def test_shares_toggle_removes_shares_plugin_only(self):
        self.run_cli("folio", "enable")
        code, data = self.run_cli("folio", "config", "--shares", "off")
        self.assertEqual(code, 0, data)
        self.assertFalse(data["sharesEnabled"])
        self.assertFalse((self.plugins / "omaremote").exists())
        self.assertTrue((self.plugins / "omaremote-ssh").exists())
        self.run_cli("folio", "config", "--shares", "on")
        self.assertTrue((self.plugins / "omaremote").exists())

    def test_enable_refused_without_folio(self):
        self.m.folio_installed = lambda: False
        code, data = self.run_cli("folio", "enable")
        self.assertNotEqual(code, 0)
        self.assertFalse((self.plugins / "omaremote").exists())

    def test_symlinked_plugins_dir_refused(self):
        target = self.home / "elsewhere"
        target.mkdir()
        (self.home / ".local" / "share" / "folio").mkdir(parents=True)
        os.symlink(target, self.plugins)
        code, data = self.run_cli("folio", "enable")
        self.assertNotEqual(code, 0)
        self.assertIn("symlink", data["error"])
        self.assertEqual(os.listdir(target), [])

    def test_symlinked_folio_json_refused(self):
        cfg = self.home / ".config" / "omaremote"
        cfg.mkdir(parents=True, mode=0o700)
        victim = self.home / "victim.json"
        victim.write_text("{}")
        os.symlink(victim, cfg / "folio.json")
        code, data = self.run_cli("folio", "status")
        self.assertNotEqual(code, 0)
        code, data = self.run_cli("folio", "config", "--pin", "staging-db")
        self.assertNotEqual(code, 0)
        self.assertEqual(victim.read_text(), "{}")

    def test_symlinked_plugin_file_not_followed(self):
        self.run_cli("folio", "enable")
        manifest = self.plugins / "omaremote" / "manifest.json"
        manifest.unlink()
        victim = self.home / "victim.json"
        victim.write_text("keep")
        os.symlink(victim, manifest)
        code, data = self.run_cli("folio", "enable")
        self.assertNotEqual(code, 0)
        self.assertEqual(victim.read_text(), "keep")

    def test_wrapper_scripts_call_helper_with_list_args(self):
        self.run_cli("folio", "enable")
        text = (self.plugins / "omaremote-ssh" / "hosts").read_text()
        self.assertIn('folio ssh "$@"', text)
        self.assertNotIn("eval", text)


class FolioOutputTests(FolioCase):
    def names(self, payload):
        return [item["name"] for item in payload["items"]]

    def test_shares_output_mounted_first(self):
        self.add_smb_share("media")
        self.add_smb_share("backups")
        self.add_smb_share("archive")
        gvfs = self.run_dir / "gvfs"
        gvfs.mkdir()
        (gvfs / "smb-share:server=nas.local,share=backups").mkdir()
        code, data = self.folio_json("folio", "shares")
        self.assertEqual(code, 0)
        self.assertEqual(self.names(data), ["backups", "media", "archive"])
        mounted = data["items"][0]
        self.assertEqual(mounted["id"], "smb:backups")
        self.assertEqual(mounted["icon"], "drive")
        self.assertEqual(mounted["subtitle"], "Mounted · nas.local")
        self.assertTrue(mounted["open"]["path"].endswith("share=backups"))
        unmounted = data["items"][1]
        self.assertEqual(unmounted["subtitle"], "Unmounted · nas.local · Click to mount")
        self.assertEqual(unmounted["open"], {"run": ["./open-share", "media"]})
        self.assertIn(["Protocol", "SMB"], unmounted["details"])

    def test_zero_pinned_shows_first_six(self):
        code, data = self.folio_json("folio", "ssh")
        self.assertEqual(self.names(data), [h[0] for h in HOSTS[:6]])
        self.assertEqual(data["items"][0]["open"], {"mount": "sftp://deploy@prod-web-01/"})
        self.assertEqual(data["items"][0]["icon"], "peer")

    def test_pinned_recent_caps_at_eight(self):
        for alias in ("staging-db", "logs-01"):
            self.run_cli("folio", "config", "--pin", alias)
        self.run_cli("folio", "config", "--recent", "ci-mirror")
        code, data = self.folio_json("folio", "ssh")
        names = self.names(data)
        self.assertEqual(names[:2], ["staging-db", "logs-01"])
        self.assertEqual(names[2], "ci-mirror")
        self.assertEqual(len(names), 8)
        self.assertEqual(data["items"][0]["subtitle"], "Pinned · admin@10.0.1.24")
        self.assertEqual(data["items"][2]["subtitle"], "Recent · ops@10.0.1.33")

    def test_pinned_only_mode(self):
        self.run_cli("folio", "config", "--pin", "build-runner")
        self.run_cli("folio", "config", "--ssh-mode", "pinned")
        code, data = self.folio_json("folio", "ssh")
        self.assertEqual(self.names(data), ["build-runner"])

    def test_all_mode(self):
        self.run_cli("folio", "config", "--ssh-mode", "all")
        code, data = self.folio_json("folio", "ssh")
        self.assertEqual(self.names(data), [h[0] for h in HOSTS])

    def test_invalid_mode_rejected(self):
        code, data = self.run_cli("folio", "config", "--ssh-mode", "everything")
        self.assertNotEqual(code, 0)

    def test_missing_pinned_host_drops_quietly(self):
        self.run_cli("folio", "config", "--pin", "gone-host")
        self.run_cli("folio", "config", "--pin", "staging-db")
        code, data = self.run_cli("folio", "status")
        self.assertEqual(data["pinned"], ["staging-db"])
        code, out = self.folio_json("folio", "ssh")
        self.assertIn("staging-db", self.names(out))

    def test_unpin(self):
        self.run_cli("folio", "config", "--pin", "staging-db")
        code, data = self.run_cli("folio", "config", "--unpin", "staging-db")
        self.assertEqual(data["pinned"], [])

    def test_all_hosts_lists_every_host(self):
        code, data = self.folio_json("folio", "all-hosts")
        self.assertEqual(len(data["items"]), len(HOSTS))

    def test_polls_do_not_run_commands(self):
        self.add_smb_share("media")
        with mock.patch.object(self.m, "run_cmd", side_effect=AssertionError("poll ran a command")):
            code, data = self.folio_json("folio", "shares")
            self.assertEqual(code, 0)
            code, data = self.folio_json("folio", "ssh")
            self.assertEqual(code, 0)

    def test_hosts_files_records_recent(self):
        with mock.patch.object(self.m, "run_cmd", return_value=subprocess.CompletedProcess([], 0, "", "")), \
                mock.patch.object(self.m, "gvfs_local_path", return_value=None), \
                mock.patch.object(self.m, "launch_files", return_value=None):
            self.run_cli("hosts", "files", "--alias", "docs-server")
        code, data = self.run_cli("folio", "status")
        self.assertEqual(data["recent"], ["docs-server"])


class FolioActionTests(FolioCase):
    def test_open_share_mounts_unmounted_share(self):
        self.add_smb_share("archive")
        calls = []

        def fake_toggle(share, turn_on, tools=None):
            calls.append((share["name"], turn_on))
            gvfs = self.run_dir / "gvfs"
            gvfs.mkdir(exist_ok=True)
            (gvfs / "smb-share:server=nas.local,share=archive").mkdir(exist_ok=True)

        with mock.patch.object(self.m, "toggle_share", side_effect=fake_toggle):
            code, data = self.folio_json("folio", "open-share", "archive")
        self.assertEqual(code, 0, data)
        self.assertEqual(calls, [("archive", True)])
        self.assertTrue(data["path"].endswith("share=archive"))

    def test_open_share_failure_is_folio_error(self):
        self.add_smb_share("archive")
        with mock.patch.object(self.m, "toggle_share", side_effect=self.m.UserError("SMB mount timed out")):
            code, data = self.folio_json("folio", "open-share", "archive")
        self.assertNotEqual(code, 0)
        self.assertEqual(data["error"], "Host unreachable: archive didn't answer within 8 seconds.")

    def _upload(self, target, sources, existing=()):
        calls = []

        def fake_run(argv, timeout=10, stdin_data=None, extra_env=None):
            calls.append(list(argv))
            if "info" in argv:
                uri = argv[-1]
                name = uri.rsplit("/", 1)[-1]
                return subprocess.CompletedProcess(argv, 0 if name in existing else 1, "", "")
            return subprocess.CompletedProcess(argv, 0, "", "")

        share_dir = self.home / "mnt" / "media"
        share_dir.mkdir(parents=True, exist_ok=True)
        gvfs = self.run_dir / "gvfs"
        gvfs.mkdir(exist_ok=True)
        (gvfs / "smb-share:server=nas.local,share=media").mkdir(exist_ok=True)
        with mock.patch.dict(os.environ, {"FOLIO_TARGET": target}), \
                mock.patch.object(self.m, "run_cmd", side_effect=fake_run):
            code, data = self.folio_json("folio", "upload", *sources)
        return code, data, calls

    def test_upload_to_mounted_share(self):
        self.add_smb_share("media")
        src = self.home / "notes.txt"
        src.write_text("hello")
        code, data, calls = self._upload("smb:media", [str(src)])
        self.assertEqual(code, 0, data)
        self.assertEqual(data["notice"], "Uploaded 1 file to media")
        self.assertEqual((self.home / "mnt" / "media" / "notes.txt").read_text(), "hello")
        code, status = self.run_cli("folio", "status")
        self.assertEqual(status["lastUsed"]["kind"], "share")
        self.assertEqual(status["lastUsed"]["id"], "media")

    def test_upload_never_overwrites(self):
        self.add_smb_share("media")
        dest = self.home / "mnt" / "media"
        dest.mkdir(parents=True, exist_ok=True)
        (dest / "notes.txt").write_text("old")
        (dest / "notes (2).txt").write_text("old2")
        src = self.home / "notes.txt"
        src.write_text("hello")
        code, data, calls = self._upload("smb:media", [str(src)])
        self.assertEqual(code, 0, data)
        self.assertEqual((dest / "notes.txt").read_text(), "old")
        self.assertEqual((dest / "notes (2).txt").read_text(), "old2")
        self.assertEqual((dest / "notes (3).txt").read_text(), "hello")

    def test_upload_file_name_with_dash_is_copied(self):
        self.add_smb_share("media")
        src = self.home / "-weird.txt"
        src.write_text("x")
        code, data, calls = self._upload("smb:media", [str(src)])
        self.assertEqual(code, 0, data)
        self.assertEqual((self.home / "mnt" / "media" / "-weird.txt").read_text(), "x")

    def test_upload_unknown_target(self):
        code, data, calls = self._upload("", [])
        self.assertNotEqual(code, 0)
        self.assertIn("error", data)

    def test_upload_to_ssh_host_uses_uploads_folder(self):
        src = self.home / "a.txt"
        src.write_text("x")
        remote_home = self.run_dir / "gvfs" / "sftp:host=staging-db" / "home" / "admin"
        remote_home.mkdir(parents=True)
        calls = []

        def fake_run(argv, timeout=10, stdin_data=None, extra_env=None):
            calls.append(list(argv))
            if "info" in argv:
                return subprocess.CompletedProcess(argv, 1, f"local path: {self.run_dir / 'gvfs' / 'sftp:host=staging-db'}\n", "")
            return subprocess.CompletedProcess(argv, 0, "", "")

        with mock.patch.dict(os.environ, {"FOLIO_TARGET": "ssh:staging-db"}), \
                mock.patch.object(self.m, "run_cmd", side_effect=fake_run), \
                mock.patch.object(self.m, "gvfs_local_path",
                                  return_value=str(self.run_dir / "gvfs" / "sftp:host=staging-db")), \
                mock.patch.object(self.m, "remote_home_local_path", return_value=str(remote_home)):
            code, data = self.folio_json("folio", "upload", str(src))
        self.assertEqual(code, 0, data)
        self.assertEqual(data["notice"], "Uploaded 1 file to staging-db:~/uploads")
        self.assertTrue(any("mkdir" in c for c in calls))
        code, status = self.run_cli("folio", "status")
        self.assertEqual(status["recent"][0], "staging-db")


class HardeningFollowUpTests(FolioCase):
    def test_symlinked_state_dir_does_not_break_toggle(self):
        self.add_smb_share("media")
        elsewhere = self.home / "elsewhere"
        elsewhere.mkdir()
        os.symlink(elsewhere, self.run_dir / "omaremote")
        with mock.patch.object(self.m, "toggle_share", return_value=None):
            code, data = self.run_cli("shares", "toggle", "--name", "media", "on")
        self.assertEqual(code, 0, data)
        with mock.patch.object(self.m, "toggle_share", side_effect=self.m.UserError("SMB mount timed out")):
            code, data = self.run_cli("shares", "toggle", "--name", "media", "on")
        self.assertNotEqual(code, 0)
        self.assertEqual(data["error"], "SMB mount timed out")
        code, data = self.run_cli("shares", "mount-all")
        self.assertIn(code, (0, 2))
        self.assertEqual(os.listdir(elsewhere), [])

    def test_smb_host_characters_rejected(self):
        for bad in ("user@nas", "nas.local/share", "nas?x", "nas#x", "nas local", "[bad"):
            code, data = self.run_cli("shares", "add", "--name", "bad", "--type", "smb",
                                      "--host", bad, "--share", "media")
            self.assertNotEqual(code, 0, bad)
        for good in ("nas.local", "10.0.1.5", "[fd00::1]"):
            code, data = self.run_cli("shares", "add", "--name", "ok-host" + str(len(good)) + ("v6" if good.startswith("[") else ""), "--type", "smb",
                                      "--host", good, "--share", "media")
            self.assertEqual(code, 0, (good, data))
        self.add_smb_share("media")
        code, data = self.run_cli("shares", "update", "--name", "media", "--type", "smb", "--host", "evil@nas")
        self.assertNotEqual(code, 0)

    def test_symlinked_mnt_root_refused(self):
        outside = self.home / "outside"
        outside.mkdir()
        os.symlink(outside, self.home / "mnt")
        code, data = self.add_smb_share("media")
        self.assertNotEqual(code, 0)
        self.assertIn("symlink", data["error"])

    def test_symlinked_credentials_parent_refused(self):
        self.add_smb(password=SECRET)
        creds = self.creds("studio-nas")
        real_dir = creds.parent
        moved = self.home / "creds-moved"
        real_dir.rename(moved)
        os.symlink(moved, real_dir)
        with self.assertRaises(self.m.UserError):
            self.m.read_private_text(creds)

    def test_qml_clears_running_job_password(self):
        qml = (ROOT / "src-0-4-0" / "Panel.qml").read_text()
        self.assertIn("currentJob.stdin = \"\"", qml)
        self.assertIn("src-0-4-0", (ROOT / "manifest.json").read_text())


if __name__ == "__main__":
    unittest.main()
