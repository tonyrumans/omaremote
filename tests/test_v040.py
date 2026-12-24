#!/usr/bin/env python3
"""Tests for OmaRemote 0.4.0: same-host links, Last used, display toggles, hardening.

Run with the rest of the suite: python3 -m unittest discover -s tests -v
"""

from __future__ import annotations

import json
import os
import socket
import stat
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_folio import FolioCase  # noqa: E402

PEERS = {
    "BackendState": "Running",
    "Self": {"DNSName": "nas-main.example.ts.net.", "HostName": "nas-main",
             "TailscaleIPs": ["10.0.1.5"]},
    "Peer": {
        "k1": {"DNSName": "workstation-02.example.ts.net.", "HostName": "workstation-02",
               "TailscaleIPs": ["10.0.1.12", "fd00::12"]},
        "k2": {"DNSName": "workstation-02b.example.ts.net.", "HostName": "workstation-02b",
               "TailscaleIPs": ["10.0.1.99"]},
    },
}


class V4Case(FolioCase):
    def setUp(self):
        super().setUp()
        self.peers = None
        self.ts_calls = []

        real_peers = self.m.tailscale_peers
        self.real_peers = real_peers

        def fake_peers():
            if self.peers is None:
                return []
            done = subprocess.CompletedProcess([], 0, json.dumps(self.peers), "")
            with mock.patch.object(self.m, "resolve_bin", return_value="/usr/bin/tailscale"), \
                    mock.patch.object(self.m, "run_cmd", return_value=done):
                return real_peers()

        self.m.tailscale_peers = fake_peers
        self.run_cli("folio", "enable")
        self.run_cli("folio", "config", "--ssh-mode", "all")

    def out(self, which="ssh"):
        code, data = self.folio_json("folio", which)
        self.assertEqual(code, 0, data)
        return {item["id"]: item for item in data["items"]}, data["items"]

    def mark_mounted(self, name):
        gvfs = self.run_dir / "gvfs"
        gvfs.mkdir(exist_ok=True)
        (gvfs / f"smb-share:server=nas.local,share={name}").mkdir(exist_ok=True)

    def add_smb(self, name, host):
        return self.run_cli("shares", "add", "--name", name, "--type", "smb", "--host", host,
                            "--share", name)

    @property
    def same_host(self):
        return self.plugins / "omaremote" / "same-host.json"


class SameHostTests(V4Case):
    def setUp(self):
        super().setUp()
        (self.home / ".ssh" / "config").write_text(
            "Host prod-web-01\n  HostName 10.0.1.12\n  User deploy\n\n"
            "Host workstation-02b\n  HostName 10.0.1.99\n\n"
            "Host nas-main\n  HostName NAS-01.Example.ts.net.\n\n"
            "Host plain-alias\n\n"
            "Host backup-alias\n  HostName plain-alias\n")
        self.peers = dict(PEERS)
        self.peers["Peer"] = dict(PEERS["Peer"])
        self.peers["Peer"]["k3"] = {"DNSName": "nas-01.example.ts.net.", "HostName": "nas-01",
                                    "TailscaleIPs": ["10.0.1.5"]}

    def test_ssh_hostname_links_to_tailnet_ip_exactly(self):
        items, _ = self.out("ssh")
        self.assertEqual(items["ssh:prod-web-01"]["badge"], {"text": "= workstation-02", "tone": "amber"})
        self.assertIn(["Same host as", "workstation-02 · Tailnet, SSH"],
                      items["ssh:prod-web-01"]["details"])

    def test_similar_name_with_different_target_links_only_its_own_peer(self):
        items, _ = self.out("ssh")
        self.assertEqual(items["ssh:workstation-02b"]["badge"]["text"], "= workstation-02b")
        self.assertNotEqual(items["ssh:workstation-02b"]["group"], items["ssh:prod-web-01"]["group"])

    def test_dnsname_case_and_trailing_dot_normalized(self):
        items, _ = self.out("ssh")
        self.assertEqual(items["ssh:nas-main"]["badge"]["text"], "= nas-01")

    def test_alias_fallback_only_without_hostname(self):
        items, _ = self.out("ssh")
        # backup-alias has HostName plain-alias, same target as plain-alias (no HostName):
        # both are SSH rows only, so no visible group across sections.
        self.assertNotIn("badge", items["ssh:plain-alias"])
        self.assertNotIn("badge", items["ssh:backup-alias"])

    def test_smb_and_sshfs_shares(self):
        self.add_smb("media", "10.0.1.12")
        self.add_smb("archive", "10.0.1.77")
        self.run_cli("shares", "add", "--name", "builds", "--type", "sshfs",
                     "--ssh-alias", "prod-web-01", "--remote-path", "/srv")
        items, order = self.out("shares")
        self.assertEqual(items["smb:media"]["badge"]["text"], "= workstation-02")
        self.assertIn(["Same host as", "workstation-02 · Tailnet, Shares, SSH"], items["smb:media"]["details"])
        self.assertEqual(items["sshfs:builds"]["group"], items["smb:media"]["group"])
        self.assertNotIn("badge", items["smb:archive"])
        self.assertEqual([i["name"] for i in order], ["media", "archive", "builds"])

    def test_group_name_falls_back_to_ssh_alias_then_smb_host(self):
        self.peers = None
        self.add_smb("media", "10.0.1.12")
        items, _ = self.out("shares")
        self.assertEqual(items["smb:media"]["badge"]["text"], "= prod-web-01")
        (self.home / ".ssh" / "config").write_text("")
        self.add_smb("backups", "10.0.1.12")
        items, _ = self.out("shares")
        # Two shares are in one section only, so no group is shown.
        self.assertNotIn("badge", items["smb:media"])
        self.assertNotIn("badge", items["smb:backups"])

    def test_palette_rotates_in_fixed_order(self):
        self.peers = None
        lines = []
        for i in range(5):
            lines += [f"Host host-{i}", f"  HostName 10.0.1.{100 + i}", ""]
            self.add_smb(f"share-{i}", f"10.0.1.{100 + i}")
        (self.home / ".ssh" / "config").write_text("\n".join(lines))
        items, _ = self.out("shares")
        tones = [items[f"smb:share-{i}"]["badge"]["tone"] for i in range(5)]
        self.assertEqual(tones, ["cyan", "amber", "violet", "green", "cyan"])

    def test_ambiguous_short_name_not_matched(self):
        self.peers = {"Peer": {
            "a": {"DNSName": "dup.one.example.ts.net.", "HostName": "node-one", "TailscaleIPs": ["10.0.1.61"]},
            "b": {"DNSName": "dup.two.example.ts.net.", "HostName": "beta-two", "TailscaleIPs": ["10.0.1.62"]},
        }}
        (self.home / ".ssh" / "config").write_text("")
        self.add_smb("media", "dup")
        items, _ = self.out("shares")
        self.assertNotIn("badge", items["smb:media"])
        self.peers["Peer"].pop("b")
        items, _ = self.out("shares")
        self.assertEqual(items["smb:media"]["badge"]["text"], "= node-one")

    def test_separate_rows_preserved(self):
        self.add_smb("media", "10.0.1.12")
        _items, shares = self.out("shares")
        _items, hosts = self.out("ssh")
        self.assertEqual(len(shares), 1)
        self.assertEqual(len(hosts), 5)

    def test_same_host_json_written_private_and_removed_when_off(self):
        self.out("shares")
        self.assertTrue(self.same_host.is_file())
        self.assertEqual(stat.S_IMODE(os.lstat(self.same_host).st_mode), 0o600)
        data = json.loads(self.same_host.read_text())
        self.assertEqual(data["peers"]["workstation-02.example.ts.net"]["label"], "= workstation-02")
        self.assertEqual(data["peers"]["10.0.1.12"]["tone"], "amber")
        self.run_cli("folio", "config", "--same-host-badges", "off")
        self.assertFalse(self.same_host.exists())
        self.run_cli("folio", "config", "--same-host-badges", "on")
        self.out("ssh")
        self.assertTrue(self.same_host.exists())
        self.run_cli("folio", "disable")
        self.assertFalse(self.same_host.exists())

    def test_same_host_json_refuses_symlink(self):
        self.out("shares")
        self.same_host.unlink()
        victim = self.home / "victim"
        victim.write_text("keep")
        os.symlink(victim, self.same_host)
        self.out("shares")
        self.assertEqual(victim.read_text(), "keep")

    def test_labels_are_plain_text(self):
        self.assertEqual(self.m.plain_label("nas\n01\x1b[31m\u202e"), "nas01[31m")

    def test_no_dns_or_network_lookups(self):
        def boom(*_a, **_k):
            raise AssertionError("network lookup attempted")
        with mock.patch.object(socket, "getaddrinfo", side_effect=boom), \
                mock.patch.object(socket, "gethostbyname", side_effect=boom), \
                mock.patch.object(socket, "create_connection", side_effect=boom), \
                mock.patch.object(socket.socket, "connect", side_effect=boom):
            self.out("shares")
            self.out("ssh")

    def test_tailscale_unavailable_fails_open(self):
        with mock.patch.object(self.m, "resolve_bin", side_effect=self.m.UserError("command not found")):
            self.assertEqual(self.real_peers(), [])
        with mock.patch.object(self.m, "resolve_bin", return_value="/usr/bin/tailscale"), \
                mock.patch.object(self.m, "run_cmd", side_effect=subprocess.TimeoutExpired("tailscale", 2)):
            self.assertEqual(self.real_peers(), [])
        with mock.patch.object(self.m, "resolve_bin", return_value="/usr/bin/tailscale"), \
                mock.patch.object(self.m, "run_cmd", return_value=subprocess.CompletedProcess([], 1, "", "x")):
            self.assertEqual(self.real_peers(), [])

    def test_tailscale_call_is_local_status_json_with_timeout(self):
        calls = []

        def fake_run(argv, timeout=10, **_k):
            calls.append((list(argv), timeout))
            return subprocess.CompletedProcess(argv, 0, json.dumps(PEERS), "")
        with mock.patch.object(self.m, "resolve_bin", return_value="/usr/bin/tailscale"), \
                mock.patch.object(self.m, "run_cmd", side_effect=fake_run):
            peers = self.real_peers()
        self.assertEqual(calls[0][0], ["/usr/bin/tailscale", "status", "--json"])
        self.assertLessEqual(calls[0][1], 3)
        self.assertEqual(len(peers), 3)


class LastUsedTests(V4Case):
    def test_records_share_open_and_emits_last_used(self):
        self.add_smb("media", "nas.local")
        self.add_smb("archive", "nas.local")
        code, _ = self.run_cli("folio", "used", "share", "media")
        self.assertEqual(code, 0)
        items, _ = self.out("shares")
        self.assertTrue(items["smb:media"].get("lastUsed"))
        self.assertIn(["Status", "Last used"], items["smb:media"]["details"])
        self.assertNotIn("lastUsed", items["smb:archive"])
        self.run_cli("folio", "used", "ssh", "staging-db")
        items, _ = self.out("shares")
        self.assertNotIn("lastUsed", items["smb:media"])
        hosts, _ = self.out("ssh")
        marked = [k for k, v in hosts.items() if v.get("lastUsed")]
        self.assertEqual(marked, ["ssh:staging-db"])
        code, status = self.run_cli("folio", "status")
        self.assertEqual(status["lastUsed"]["id"], "staging-db")
        mode = stat.S_IMODE(os.lstat(self.home / ".config" / "omaremote" / "folio.json").st_mode)
        self.assertEqual(mode, 0o600)

    def test_share_open_records_last_used(self):
        self.add_smb("media", "nas.local")
        mount = self.home / "mnt" / "media"
        mount.mkdir(parents=True)
        cfg = self.home / ".config" / "omaremote" / "config.json"
        stored = json.loads(cfg.read_text())
        stored["shares"][0]["enabled"] = True
        cfg.write_text(json.dumps(stored))
        with mock.patch.object(self.m, "launch_files", return_value=None), \
                mock.patch.object(self.m, "run_cmd",
                                  return_value=subprocess.CompletedProcess([], 0, "", "")):
            code, data = self.run_cli("shares", "open", "--name", "media")
            self.assertEqual(code, 0, data)
        code, status = self.run_cli("folio", "status")
        self.assertEqual(status["lastUsed"]["kind"], "share")

    def test_all_hosts_view_marks_last_used(self):
        self.run_cli("folio", "used", "ssh", "staging-db")
        code, data = self.folio_json("folio", "all-hosts")
        marked = [i["id"] for i in data["items"] if i.get("lastUsed")]
        self.assertEqual(marked, ["ssh:staging-db"])

    def test_invalid_last_used_ignored(self):
        path = self.home / ".config" / "omaremote" / "folio.json"
        data = json.loads(path.read_text())
        data["last_used"] = {"kind": "ssh", "id": "../bad", "ts": 1}
        path.write_text(json.dumps(data))
        code, status = self.run_cli("folio", "status")
        self.assertIsNone(status["lastUsed"])


class ToggleTests(V4Case):
    def conf(self, text):
        folder = self.home / ".config" / "folio"
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "folio.conf").write_text(text)

    def test_defaults_on_and_cli_toggles(self):
        code, status = self.run_cli("folio", "status")
        self.assertTrue(status["sameHostBadges"])
        self.assertTrue(status["lastUsedHighlight"])
        code, status = self.run_cli("folio", "config", "--same-host-badges", "off",
                                    "--last-used-highlight", "off")
        self.assertEqual(code, 0, status)
        self.assertFalse(status["sameHostBadges"])
        self.assertFalse(status["lastUsedHighlight"])
        code, status = self.run_cli("folio", "config", "--same-host-badges", "maybe")
        self.assertNotEqual(code, 0)

    def test_toggles_are_independent(self):
        self.peers = PEERS
        self.run_cli("folio", "used", "ssh", "prod-web-01")
        self.run_cli("folio", "config", "--same-host-badges", "off")
        hosts, _ = self.out("ssh")
        self.assertNotIn("badge", hosts["ssh:prod-web-01"])
        self.assertTrue(hosts["ssh:prod-web-01"].get("lastUsed"))
        self.run_cli("folio", "config", "--same-host-badges", "on", "--last-used-highlight", "off")
        hosts, _ = self.out("ssh")
        self.assertIn("badge", hosts["ssh:prod-web-01"])
        self.assertNotIn("lastUsed", hosts["ssh:prod-web-01"])

    def test_folio_conf_overrides_sidebar_only(self):
        self.peers = PEERS
        self.run_cli("folio", "used", "ssh", "prod-web-01")
        self.conf("[General]\nviewMode=list\n\n[plugins.omaremote]\nsame_host_badges=false\n"
                  "last_used_highlight=false\n")
        hosts, _ = self.out("ssh")
        self.assertNotIn("badge", hosts["ssh:prod-web-01"])
        self.assertNotIn("lastUsed", hosts["ssh:prod-web-01"])
        code, status = self.run_cli("folio", "status")
        self.assertTrue(status["sameHostBadges"])
        self.assertTrue(status["lastUsedHighlight"])
        self.assertEqual(status["folioConfOverrides"],
                         {"same_host_badges": False, "last_used_highlight": False})

    def test_folio_conf_can_turn_on_and_bad_values_ignored(self):
        self.peers = PEERS
        self.run_cli("folio", "config", "--same-host-badges", "off")
        self.conf("[plugins.omaremote]\nsame_host_badges=true\nlast_used_highlight=banana\n")
        hosts, _ = self.out("ssh")
        self.assertIn("badge", hosts["ssh:prod-web-01"])
        self.conf("[plugins.omaremote\nbroken")
        hosts, _ = self.out("ssh")
        self.assertNotIn("badge", hosts["ssh:prod-web-01"])


class FollowUpTests(V4Case):
    def test_invalid_ssh_alias_skipped_in_folio(self):
        with open(self.home / ".ssh" / "config", "a") as fh:
            fh.write("\nHost bad@alias\n  HostName 10.0.1.80\n\nHost -dashy\n  HostName 10.0.1.81\n")
        hosts, _ = self.out("ssh")
        self.assertNotIn("ssh:bad@alias", hosts)
        self.assertNotIn("ssh:-dashy", hosts)

    def test_sftp_uri_percent_encodes_alias(self):
        host = self.m.Host(alias="we ird@x/y", source="", line=1, options={"user": "u"})
        self.assertEqual(self.m.sftp_uri(host), "sftp://u@we%20ird%40x%2Fy/")
        host = self.m.Host(alias="prod-web-01", source="", line=1, options={})
        self.assertEqual(self.m.sftp_uri(host), "sftp://prod-web-01/")

    def test_ssh_port_validation(self):
        for good in ("1", "22", "2222", "65535"):
            self.assertEqual(self.m.valid_ssh_port(good), good)
        for bad in ("0", "65536", "123456", "-1", "2a", "２２", "", "22;id", "0x16"):
            self.assertIsNone(self.m.valid_ssh_port(bad), bad)
        host = self.m.Host(alias="prod-web-01", source="", line=1, options={"port": "70000"})
        self.assertEqual(self.m.sftp_uri(host), "sftp://prod-web-01/")
        host.options["port"] = "2222"
        self.assertEqual(self.m.sftp_uri(host), "sftp://prod-web-01:2222/")

    def test_upload_uses_exclusive_nofollow_create(self):
        self.add_smb("media", "nas.local")
        dest = self.home / "mnt" / "media"
        dest.mkdir(parents=True)
        self.mark_mounted("media")
        outside = self.home / "outside.txt"
        outside.write_text("secret")
        os.symlink(outside, dest / "notes.txt")
        src = self.home / "notes.txt"
        src.write_text("new")
        flags_seen = []
        real_open = os.open

        def spy(path, flags, *a, **k):
            if flags & os.O_CREAT:
                flags_seen.append(flags)
            return real_open(path, flags, *a, **k)
        with mock.patch.dict(os.environ, {"FOLIO_TARGET": "smb:media"}), \
                mock.patch.object(os, "open", side_effect=spy):
            code, data = self.folio_json("folio", "upload", str(src))
        self.assertEqual(code, 0, data)
        self.assertTrue(flags_seen)
        for flags in flags_seen:
            self.assertTrue(flags & os.O_EXCL)
            self.assertTrue(flags & os.O_NOFOLLOW)
        self.assertEqual(outside.read_text(), "secret")
        self.assertEqual((dest / "notes (2).txt").read_text(), "new")

    def test_upload_skips_symlinks_inside_folders(self):
        self.add_smb("media", "nas.local")
        dest = self.home / "mnt" / "media"
        dest.mkdir(parents=True)
        self.mark_mounted("media")
        srcdir = self.home / "bundle"
        (srcdir / "sub").mkdir(parents=True)
        (srcdir / "sub" / "a.txt").write_text("a")
        secret = self.home / "secret.txt"
        secret.write_text("secret")
        os.symlink(secret, srcdir / "link.txt")
        os.symlink(self.home, srcdir / "linkdir")
        with mock.patch.dict(os.environ, {"FOLIO_TARGET": "smb:media"}):
            code, data = self.folio_json("folio", "upload", str(srcdir))
        self.assertEqual(code, 0, data)
        self.assertEqual((dest / "bundle" / "sub" / "a.txt").read_text(), "a")
        self.assertFalse((dest / "bundle" / "link.txt").exists())
        self.assertFalse((dest / "bundle" / "linkdir").exists())

    def test_disable_keeps_user_added_files(self):
        folder = self.plugins / "omaremote"
        (folder / "my-notes.txt").write_text("mine")
        code, _ = self.run_cli("folio", "disable")
        self.assertEqual(code, 0)
        self.assertTrue((folder / "my-notes.txt").is_file())
        self.assertFalse((folder / "manifest.json").exists())
        self.assertFalse((self.plugins / "omaremote-ssh").exists())

    def test_stored_share_name_rechecked(self):
        self.add_smb("media", "nas.local")
        cfg = self.home / ".config" / "omaremote" / "config.json"
        data = json.loads(cfg.read_text())
        data["shares"].append({"name": "-bad name", "type": "smb", "host": "nas.local",
                               "share": "x", "mountPoint": str(self.home / "mnt" / "x")})
        cfg.write_text(json.dumps(data))
        items, _ = self.out("shares")
        self.assertEqual(list(items), ["smb:media"])

    def test_gio_calls_use_double_dash(self):
        src = Path(self.m.__file__).read_text()
        import re
        calls = re.findall(r'\["timeout", "[0-9]+", "gio", "(?:mount|info)"[^\]]*\]', src)
        self.assertTrue(calls)
        for call in calls:
            if call.endswith('"gio", "mount"]'):
                # SMB mount: "--" is appended (after --anonymous) before the URI.
                self.assertIn('tail_sep = "--"', src)
                continue
            if call.endswith('"-l"]'):
                continue
            self.assertIn('"--"', call, call)
        self.assertEqual(src.count("argv.extend([tail_sep, smb_uri"), 2)

    def test_qml_has_last_used_and_toggles(self):
        root = Path(__file__).resolve().parent.parent
        qml = (root / "src-0-4-0" / "Panel.qml").read_text()
        for needle in ("LastUsedPill", "Highlight same host across sections",
                       "--last-used-highlight", '"folio", "used", kind'):
            self.assertIn(needle, qml)


if __name__ == "__main__":
    unittest.main()
