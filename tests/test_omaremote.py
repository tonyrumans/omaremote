#!/usr/bin/env python3
"""Unit tests for the OmaRemote 0.3.0 helper (bin/omaremote).

Run: python3 -m unittest discover -s tests -v
Every test runs against a throwaway HOME/runtime dir; nothing touches the real
~/.config, ~/.ssh, mounts or the clipboard.
"""

from __future__ import annotations

import importlib.machinery
import importlib.util
import io
import json
import os
import stat
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
HELPER = ROOT / "bin" / "omaremote"
SECRET = "Tr0ub4dor&3-never-print-me"


def load_helper():
    loader = importlib.machinery.SourceFileLoader("omaremote_helper", str(HELPER))
    spec = importlib.util.spec_from_loader("omaremote_helper", loader)
    module = importlib.util.module_from_spec(spec)
    sys.modules["omaremote_helper"] = module
    loader.exec_module(module)
    return module


class HelperCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)
        self.run_dir = self.home / "run"
        self.run_dir.mkdir(mode=0o700)
        (self.home / ".ssh").mkdir(mode=0o700)
        (self.home / ".ssh" / "id_ed25519").write_text("dummy-private\n")
        (self.home / ".ssh" / "id_ed25519.pub").write_text("ssh-ed25519 AAAATEST test@box\n")
        self.bin = self.home / "fakebin"
        self.bin.mkdir()
        self.env = mock.patch.dict(os.environ, {}, clear=False)
        self.env.start()
        os.environ.pop("XDG_CONFIG_HOME", None)
        os.environ.pop("XDG_DATA_HOME", None)
        self.m = load_helper()
        self.m.home = lambda: self.home
        self.m.runtime_dir = lambda: self.run_dir
        # Isolate mount probing from the real system.
        self.m.findmnt_at = lambda mount_point: None
        self.m.gvfs_smb_mounted = lambda share: (False, None)
        self.set_tools(sshfs=True, gio=True, gvfsSmb=True, wlCopy=True)

    def tearDown(self):
        self.env.stop()
        self.tmp.cleanup()

    def set_tools(self, **present):
        paths = {}
        for key in ("sshfs", "gio", "gvfsSmb", "wlCopy"):
            path = self.bin / key
            if present.get(key):
                path.write_text("#!/bin/sh\nexit 0\n")
                path.chmod(0o755)
            elif path.exists():
                path.unlink()
            paths[key] = (str(path),)
        self.m.TOOL_PATHS = paths

    def run_cli(self, *args, stdin=None):
        out = io.StringIO()
        argv = ["omaremote", *args]
        with mock.patch.object(sys, "argv", argv), redirect_stdout(out), \
                mock.patch.object(sys, "stdin", io.StringIO(stdin or "")):
            code = self.m.main()
        text = out.getvalue()
        self.assertNotIn(SECRET, text, "helper output must never contain the password")
        return code, json.loads(text)

    def add_sshfs(self, name="devbox", alias="dev-box"):
        return self.run_cli("shares", "add", "--name", name, "--type", "sshfs",
                            "--ssh-alias", alias, "--remote-path", "/srv/app")

    def add_smb(self, name="studio-nas", password=None):
        args = ["shares", "add", "--name", name, "--type", "smb", "--host", "studio-nas.local",
                "--share", "projects", "--username", "devuser"]
        if password is not None:
            args.append("--password-stdin")
        return self.run_cli(*args, stdin=(password + "\n") if password is not None else None)

    def creds(self, name):
        return self.home / ".config" / "omaremote" / "credentials" / name

    def mode(self, path):
        return stat.S_IMODE(os.stat(path).st_mode)


class StatusTests(HelperCase):
    def test_status_empty(self):
        code, data = self.run_cli("status")
        self.assertEqual(code, 0)
        self.assertTrue(data["ok"])
        self.assertEqual(data["version"], "0.3.0")
        self.assertEqual(data["shares"], [])
        self.assertEqual(data["setup"], [])
        self.assertEqual(set(data["tools"]), {"sshfs", "gio", "gvfsSmb", "wlCopy"})

    def test_status_lists_hosts_and_shares(self):
        (self.home / ".ssh" / "config").write_text(
            "Host media\n  HostName 192.0.2.5\n  User devuser\n\nHost *\n  ServerAliveInterval 30\n")
        self.add_sshfs()
        code, data = self.run_cli("status")
        self.assertEqual(code, 0)
        self.assertEqual([h["alias"] for h in data["hosts"]], ["media"])
        self.assertFalse(data["hosts"][0]["managed"])
        share = data["shares"][0]
        self.assertEqual(share["state"], "off")
        self.assertTrue(share["ready"])
        self.assertIsNone(share["problem"])

    def test_version_command(self):
        code, data = self.run_cli("version")
        self.assertEqual((code, data["version"]), (0, "0.3.0"))

    def test_bad_config_reported_not_crash(self):
        cfg = self.home / ".config" / "omaremote"
        cfg.mkdir(parents=True)
        (cfg / "config.json").write_text("{not json")
        code, data = self.run_cli("status")
        self.assertEqual(code, 0)
        self.assertIn("Could not read", data["sharesError"])


class ShareDefinitionTests(HelperCase):
    def test_add_sshfs_default_mount_point(self):
        code, data = self.add_sshfs()
        self.assertEqual(code, 0)
        self.assertEqual(data["share"]["mountPoint"], str(self.home / "mnt" / "devbox"))
        cfg = self.home / ".config" / "omaremote" / "config.json"
        self.assertEqual(self.mode(cfg), 0o600)

    def test_mount_point_must_stay_under_mnt(self):
        code, data = self.run_cli("shares", "add", "--name", "x", "--type", "sshfs",
                                  "--ssh-alias", "dev-box", "--mount-point", "/etc/x")
        self.assertNotEqual(code, 0)
        self.assertIn("~/mnt", data["error"])

    def test_rejects_shell_metacharacters_in_names(self):
        for bad in ("a;rm -rf ~", "$(id)", "\x60id\x60", "a b", "../x"):
            code, data = self.run_cli("shares", "add", "--name", bad, "--type", "sshfs", "--ssh-alias", "h")
            self.assertNotEqual(code, 0, bad)
            self.assertFalse(data["ok"])

    def test_duplicate_share_rejected(self):
        self.add_sshfs()
        code, data = self.add_sshfs()
        self.assertNotEqual(code, 0)
        self.assertIn("already exists", data["error"])

    def test_remove_share_and_credentials(self):
        self.add_smb(password=SECRET)
        self.assertTrue(self.creds("studio-nas").exists())
        code, data = self.run_cli("shares", "remove", "--name", "studio-nas")
        self.assertEqual((code, data["removed"]), (0, "studio-nas"))
        self.assertFalse(self.creds("studio-nas").exists())


class SmbCredentialTests(HelperCase):
    def test_password_stdin_saved_0600(self):
        code, data = self.add_smb(password=SECRET)
        self.assertEqual(code, 0)
        path = self.creds("studio-nas")
        self.assertEqual(self.mode(path), 0o600)
        self.assertEqual(self.mode(path.parent), 0o700)
        self.assertIn("password=" + SECRET, path.read_text())
        self.assertTrue(data["share"]["hasPassword"])

    def test_status_never_contains_password(self):
        self.add_smb(password=SECRET)
        code, data = self.run_cli("status")
        self.assertEqual(code, 0)
        self.assertNotIn(SECRET, json.dumps(data))
        self.assertTrue(data["shares"][0]["hasPassword"])

    def test_shares_password_command_stdin(self):
        self.add_smb()
        self.assertFalse(self.creds("studio-nas").exists())
        code, data = self.run_cli("shares", "password", "--name", "studio-nas", "--password-stdin",
                                  stdin=SECRET + "\n")
        self.assertEqual((code, data["credentials"]), (0, True))
        self.assertEqual(self.mode(self.creds("studio-nas")), 0o600)

    def test_update_keeps_password_when_blank_and_target_unchanged(self):
        self.add_smb(password=SECRET)
        code, data = self.run_cli("shares", "update", "--name", "studio-nas", "--type", "smb",
                                  "--host", "studio-nas.local", "--share", "projects", "--username", "devuser",
                                  "--mount-point", "mnt/other-folder")
        self.assertEqual(code, 0)
        self.assertFalse(data["passwordDropped"])
        self.assertIn(SECRET, self.creds("studio-nas").read_text())
        code, data = self.run_cli("shares", "update", "--name", "studio-nas", "--type", "smb",
                                  "--host", "studio-nas.local", "--share", "projects",
                                  "--username", "devuser", "--clear-password")
        self.assertEqual(code, 0)
        self.assertFalse(self.creds("studio-nas").exists())
        self.assertFalse(data["share"]["hasPassword"])

    def test_rename_moves_credentials(self):
        self.add_smb(password=SECRET)
        code, _ = self.run_cli("shares", "update", "--name", "studio-nas", "--new-name", "nas2",
                               "--type", "smb", "--host", "studio-nas.local", "--share", "projects")
        self.assertEqual(code, 0)
        self.assertFalse(self.creds("studio-nas").exists())
        self.assertEqual(self.mode(self.creds("nas2")), 0o600)

    def test_password_stdin_only_strips_newline(self):
        with mock.patch.object(sys, "stdin", io.StringIO("  spaced pass \r\n")):
            self.assertEqual(self.m.read_password_stdin(), "  spaced pass ")

    def test_missing_password_explained(self):
        self.add_smb()
        # No credentials file + username set -> helper refuses before calling gio.
        self.m.run_cmd = mock.Mock(side_effect=AssertionError("gio must not run"))
        code, data = self.run_cli("shares", "toggle", "--name", "studio-nas", "on")
        self.assertNotEqual(code, 0)
        self.assertEqual(data["share"]["state"], "error")
        self.assertEqual(data["share"]["problem"]["kind"], "password")
        self.assertEqual(data["share"]["problem"]["title"], "Password needed")


class ToggleAndErrorTests(HelperCase):
    def test_failure_is_remembered_and_explained(self):
        self.add_sshfs(name="render-node", alias="render-01")
        self.m.toggle_sshfs = mock.Mock(side_effect=self.m.UserError("SSH connection timed out"))
        code, data = self.run_cli("shares", "toggle", "--name", "render-node", "on")
        self.assertEqual(code, 2)
        self.assertFalse(data["ok"])
        problem = data["share"]["problem"]
        self.assertEqual(data["share"]["state"], "error")
        self.assertEqual(problem["kind"], "unreachable")
        self.assertEqual(problem["title"], "Host unreachable")
        self.assertIn("render-01 didn't answer within 8 seconds", problem["text"])
        self.assertEqual(problem["details"], "SSH connection timed out")
        # Still an error on the next status read...
        _, status = self.run_cli("status")
        self.assertEqual(status["shares"][0]["state"], "error")
        state_file = self.run_dir / "omaremote" / "state.json"
        self.assertEqual(self.mode(state_file), 0o600)
        self.assertEqual(self.mode(state_file.parent), 0o700)
        # ...until a retry succeeds.
        self.m.toggle_sshfs = mock.Mock(return_value=None)
        self.m.findmnt_at = lambda mount_point: "fuse.sshfs"
        code, data = self.run_cli("shares", "toggle", "--name", "render-node", "on")
        self.assertEqual(code, 0)
        self.assertEqual(data["share"]["state"], "mounted")
        self.m.findmnt_at = lambda mount_point: None
        _, status = self.run_cli("status")
        self.assertEqual(status["shares"][0]["state"], "off")

    def test_turning_off_clears_error(self):
        self.add_sshfs()
        self.m.toggle_sshfs = mock.Mock(side_effect=self.m.UserError("sshfs failed"))
        self.run_cli("shares", "toggle", "--name", "devbox", "on")
        self.m.toggle_sshfs = mock.Mock(return_value=None)
        code, data = self.run_cli("shares", "toggle", "--name", "devbox", "off")
        self.assertEqual(code, 0)
        self.assertEqual(data["share"]["state"], "off")

    def test_explain_error_mapping(self):
        share = {"type": "sshfs", "sshAlias": "dev-box"}
        smb = {"type": "smb", "host": "nas.local"}
        e = self.m.explain_error
        self.assertEqual(e(share, "SSH authentication failed. Copy the public key")["kind"], "auth")
        self.assertEqual(e(share, "Permission denied (publickey).")["title"], "SSH key not accepted")
        self.assertEqual(e(smb, "SMB mount timed out (host down or password prompt)")["kind"], "unreachable")
        self.assertEqual(e(smb, "SMB authentication failed; update credentials and retry")["kind"], "password")
        self.assertEqual(e(share, "IdentityFile not found: /x")["kind"], "key")
        self.assertEqual(e(smb, "SMB share is enabled but not mounted")["kind"], "dropped")
        other = e(share, "fuse: bad mount point\nmore")
        self.assertEqual((other["kind"], other["title"], other["text"]), ("error", "Couldn't mount", "fuse: bad mount point"))
        self.assertEqual(other["details"], "fuse: bad mount point\nmore")

    def test_unknown_share(self):
        code, data = self.run_cli("shares", "toggle", "--name", "nope", "on")
        self.assertNotEqual(code, 0)
        self.assertIn("unknown share", data["error"])


class MountAllTests(HelperCase):
    def test_mount_all_partial_failure(self):
        self.add_sshfs(name="a", alias="ha")
        self.add_sshfs(name="b", alias="hb")
        calls = []

        def fake(share, turn_on):
            calls.append((share["name"], turn_on))
            if share["name"] == "b":
                raise self.m.UserError("SSH connection timed out")
        self.m.toggle_sshfs = fake
        code, data = self.run_cli("shares", "mount-all")
        self.assertEqual(code, 0)
        self.assertEqual((data["changed"], data["failed"]), (1, 1))
        self.assertEqual(calls, [("a", True), ("b", True)])
        states = {row["name"]: row["state"] for row in data["shares"]}
        self.assertEqual(states["b"], "error")
        cfg = json.loads((self.home / ".config" / "omaremote" / "config.json").read_text())
        enabled = {row["name"]: row["enabled"] for row in cfg["shares"]}
        self.assertEqual(enabled, {"a": True, "b": False})

    def test_mount_all_skips_mounted_and_unready(self):
        self.add_sshfs(name="a", alias="ha")
        self.add_smb(name="nas")
        self.set_tools(sshfs=True, gio=True, gvfsSmb=False, wlCopy=True)
        self.m.findmnt_at = lambda mp: "fuse.sshfs" if mp.endswith("/a") else None
        self.m.toggle_sshfs = mock.Mock(side_effect=AssertionError("must not remount"))
        self.m.toggle_smb = mock.Mock(side_effect=AssertionError("must not mount without gvfs-smb"))
        code, data = self.run_cli("shares", "mount-all")
        self.assertEqual(code, 0)
        self.assertEqual(data["changed"], 0)
        self.assertEqual(data["results"], [{"name": "nas", "ok": False, "skipped": True, "error": "setup needed"}])

    def test_unmount_all(self):
        self.add_sshfs(name="a", alias="ha")
        self.add_sshfs(name="b", alias="hb")
        self.m.findmnt_at = lambda mp: "fuse.sshfs"
        seen = []
        self.m.toggle_sshfs = lambda share, on: seen.append((share["name"], on))
        code, data = self.run_cli("shares", "unmount-all")
        self.assertEqual(code, 0)
        self.assertEqual(seen, [("a", False), ("b", False)])
        self.assertEqual(data["changed"], 2)


class ToolsAndSetupTests(HelperCase):
    def test_all_tools_present_no_setup(self):
        code, data = self.run_cli("tools")
        self.assertEqual(code, 0)
        self.assertTrue(all(data["tools"].values()))
        self.assertEqual(data["setup"], [])

    def test_missing_tools_setup_commands(self):
        self.set_tools(sshfs=False, gio=True, gvfsSmb=False, wlCopy=False)
        _, data = self.run_cli("tools")
        by_id = {item["id"]: item for item in data["setup"]}
        self.assertEqual(by_id["sshfs"]["command"], "sudo pacman -S --needed sshfs")
        self.assertEqual(by_id["smb"]["packages"], ["gvfs-smb"])
        self.assertEqual(by_id["smb"]["command"], "sudo pacman -S --needed gvfs-smb")
        self.assertEqual(by_id["clipboard"]["packages"], ["wl-clipboard"])
        for item in data["setup"]:
            self.assertEqual(item["title"], "One-time setup")
            self.assertTrue(item["reason"].endswith("then Recheck."))

    def test_missing_gio_adds_glib_and_gvfs(self):
        self.set_tools(sshfs=True, gio=False, gvfsSmb=False, wlCopy=True)
        _, data = self.run_cli("tools")
        self.assertEqual(data["setup"][0]["packages"], ["glib2", "gvfs", "gvfs-smb"])

    def test_waiting_state_does_not_block_other_protocol(self):
        self.add_sshfs(name="dev")
        self.add_smb(name="nas")
        self.set_tools(sshfs=True, gio=True, gvfsSmb=False, wlCopy=True)
        _, data = self.run_cli("status")
        states = {row["name"]: (row["state"], row["ready"]) for row in data["shares"]}
        self.assertEqual(states, {"dev": ("off", True), "nas": ("waiting", False)})
        nas = [row for row in data["shares"] if row["name"] == "nas"][0]
        self.assertEqual(nas["problem"]["title"], "Waiting for SMB support")
        self.m.toggle_smb = mock.Mock(side_effect=AssertionError("must not mount"))
        code, data = self.run_cli("shares", "toggle", "--name", "nas", "on")
        self.assertNotEqual(code, 0)
        self.assertIn("support is not installed", data["error"])
        self.assertEqual(data["share"]["state"], "waiting")  # not recorded as an error

    def test_setup_command_rejects_injection(self):
        for bad in ("x; rm -rf ~", "$(id)", "a b", "-Syu", ""):
            with self.assertRaises(self.m.UnexpectedError):
                self.m.setup_command([bad])


class HostTests(HelperCase):
    def test_add_update_remove_managed_host(self):
        code, data = self.run_cli("hosts", "add", "--alias", "dev-box", "--hostname", "192.0.3.02",
                                  "--user", "devuser", "--identity", "~/.ssh/id_ed25519")
        self.assertEqual(code, 0, data)
        _, status = self.run_cli("status")
        host = status["hosts"][0]
        self.assertEqual((host["alias"], host["managed"], host["user"]), ("dev-box", True, "devuser"))
        code, data = self.run_cli("hosts", "update", "--alias", "dev-box", "--new-alias", "dev",
                                  "--hostname", "192.0.3.03", "--user", "devuser")
        self.assertEqual(code, 0, data)
        _, status = self.run_cli("status")
        self.assertEqual([h["alias"] for h in status["hosts"]], ["dev"])
        code, data = self.run_cli("hosts", "remove", "--alias", "dev")
        self.assertEqual(code, 0, data)
        _, status = self.run_cli("status")
        self.assertEqual(status["hosts"], [])

    def test_ssh_config_hosts_are_read_only(self):
        (self.home / ".ssh" / "config").write_text("Host media\n  HostName 10.0.0.5\n")
        code, data = self.run_cli("hosts", "remove", "--alias", "media")
        self.assertNotEqual(code, 0)
        self.assertIn("media", (self.home / ".ssh" / "config").read_text())

    def test_rejects_bad_alias(self):
        code, data = self.run_cli("hosts", "add", "--alias", "a;b", "--hostname", "h", "--user", "u")
        self.assertNotEqual(code, 0)


class QmlSafetyTests(unittest.TestCase):
    """Static checks on the 0.3.0 QML: no shell interpolation, no password argv."""

    def setUp(self):
        manifest = json.loads((ROOT / "manifest.json").read_text())
        self.manifest = manifest
        self.qml = (ROOT / manifest["entryPoints"]["barWidget"]).read_text()

    def test_manifest_points_at_versioned_dir(self):
        self.assertEqual(self.manifest["version"], "0.3.0")
        self.assertEqual(self.manifest["entryPoints"]["barWidget"], "src-0-3-0/Panel.qml")

    def test_password_goes_over_stdin(self):
        self.assertIn('"--password-stdin"', self.qml)
        self.assertNotIn('"--password",', self.qml)

    def test_only_fixed_bash_script(self):
        # The one bash -c is the setup script; packages are passed as "$@".
        self.assertEqual(self.qml.count('"/usr/bin/bash", "-c"'), 1)
        self.assertIn('-- \\"$@\\"', self.qml)
        self.assertNotIn('"sh", "-c"', self.qml)

    def test_helper_resolved_relative_to_qml(self):
        self.assertIn('Qt.resolvedUrl("../bin/omaremote")', self.qml)


if __name__ == "__main__":
    unittest.main()
