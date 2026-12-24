# OmaRemote

OmaRemote is an Omarchy 4 (Quattro) bar widget for remote filesystems and SSH hosts.

- **sshfs:** toggle on runs `sshfs` immediately (8s timeout). Shares are not mounted at login.
- **SMB:** `gio mount` (gvfs) with an 8s timeout. Not mounted at login.
- **SSH hosts:** append marked `Host` blocks to `~/.ssh/config` (default identity `~/.ssh/id_ed25519`). Connect still happens in a terminal.

Plugins execute **unsandboxed** inside `omarchy-shell`. Review this source before enabling it.

## Dependencies

Python 3 (stdlib only), `sshfs` / fuse3, `gio` (gvfs), `wl-copy`, `xdg-open`. Optional: `gvfs-smb` for SMB.

## Install

From git:

```bash
omarchy plugin add https://github.com/tonyrumans/omaremote.git --enable
```

Or copy this folder to `~/.config/omarchy/plugins/omaremote`, then:

```bash
omarchy plugin validate ~/.config/omarchy/plugins/omaremote
omarchy plugin enable omaremote --section right
```

Left-click the bar icon to open Hosts, search focused. Type to filter, ↑↓ to move the highlight.

- **Enter** — terminal SSH (`omarchy-launch-terminal ssh -- <alias>`)
- **Ctrl+Enter** (or the folder icon) — file manager over sftp
- **Ctrl+K** (or the key icon) — copy the public key to the clipboard (does not run `ssh-copy-id`)
- **Shift+Enter** — edit an OmaRemote-managed alias (unmanaged Host blocks stay read-only)

Right-click the icon to refresh. The widget defaults to the right section.

## Configure

```bash
omarchy bar move omaremote --section right
```

## How to use

1. Left-click the bar icon. The popup opens on **Shares** when you have shares, otherwise on **SSH Hosts**. Right-click refreshes.
2. **Shares:** flip a card's switch to mount or unmount it. The quick icon opens the folder when the share is mounted, edits it when it's off, and retries when it failed. **⋮** has Open folder, Copy mount path, Edit, and Remove. Use **Mount all** / **Unmount all** in the footer. Keys: ↑↓ select, **Enter** open, **Space** toggle, **Shift+Enter** edit, **Tab** switch tabs, **Esc** close.
3. **SSH Hosts:** type to search, then press **Terminal** (or **Enter**) to SSH in. **⋮** has Open files over SFTP (**Ctrl+Enter**), Copy public key (**Ctrl+K**), and Edit/Remove for hosts this plugin manages. Hosts from your own `~/.ssh/config` are read-only.
4. **+ Add** opens the Add share or Add host sheet inside the popup. **Enter** saves and **Esc** goes back.
5. A failed share shows a plain-language reason with **Retry** and **Details**. If a tool is missing (sshfs, gvfs-smb, wl-clipboard), a **One-time setup** card offers **Install in terminal**, **Copy**, and **Recheck**.

The bar pill shows `0` when idle, a green count when shares are mounted, a spinner while it's working, and a red `!` when a share needs attention.


## Shares

Share definitions live in `~/.config/omaremote/config.json` (created on first use). Mount points default to `~/mnt/<name>` and must stay under `~/mnt`.

### sshfs

Toggle **on** mounts with `sshfs` right away (`timeout 8`, `ConnectTimeout=5`, `BatchMode=yes`). A dead host fails that toggle in about 8s instead of hanging forever. It does **not** auto-mount at login.

Toggle **off** lazy-unmounts with `fusermount3 -uz`. Older builds wrote systemd `--user` automount units; toggle still tears those leftovers down. `allow_other` is never used.

### SMB

cifs user mounts usually need root, so OmaRemote uses `gio mount smb://[domain;]user@host/share` with `timeout 8`. Passwords are stored in `~/.config/omaremote/credentials/<name>` (mode `0600`) and piped to gio on stdin. SMB is not mounted at login.

### Open a share

Click the share name (or run `omaremote shares open --name …`). The helper probes the mount with an 8s timeout, then launches the file manager without waiting on it. sshfs must already be mounted.

## SSH hosts

`omaremote hosts add` appends a marked block so later updates stay scoped to hosts this plugin created:

```
# BEGIN omaremote:<alias>
Host <alias>
    HostName <hostname>
    User <user>
    IdentityFile ~/.ssh/id_ed25519
# END omaremote:<alias>
```

Existing `Host` stanzas this plugin did not write are never modified. `--generate-key` creates `~/.ssh/omaremote_<alias>_ed25519` only if that file does not already exist. Private key material is never printed.

Connect is not done by the helper. The panel launches:

```bash
omarchy-launch-terminal ssh -- <alias>
```

## Helper

`bin/omaremote` is Python 3, standard library only. It always prints one JSON object on stdout. Exit `0` on success, `2` on user/config errors, `1` on unexpected failures. User values are passed as argument arrays, never interpolated into a shell string.

External tools (`sshfs`, `gio`, `systemctl`, `ssh-keygen`, `xdg-open`, etc.) are resolved only under `/usr/bin` and `/bin` (plus `/usr/sbin`/`/sbin` for fuse/systemd helpers), via a fixed `PATH=/usr/bin:/bin`. Subprocesses get a minimal trusted environment (`HOME`/`USER` from the passwd database, validated `XDG_CONFIG_HOME` / `XDG_RUNTIME_DIR`). Captured stdout/stderr and helper JSON output are capped at 64KiB. The panel launches the helper with `/usr/bin/python3`.

```
omaremote status                    # hosts + shares + tools + setup in one call
omaremote tools                     # installed tools and one-time setup commands
omaremote hosts list
omaremote hosts add --alias NAME --hostname HOST --user USER [--identity PATH] [--generate-key]
omaremote hosts update --alias NAME [--new-alias NAME] [--hostname HOST] [--user USER] [--identity PATH]
omaremote hosts remove --alias NAME
omaremote hosts files --alias NAME
omaremote hosts pubkey --alias NAME

omaremote shares list
omaremote shares status
omaremote shares add --name NAME --type sshfs --ssh-alias ALIAS [--remote-path PATH] [--mount-point PATH]
omaremote shares add --name NAME --type smb --host HOST --share SHARE [--username USER] [--domain DOM]
omaremote shares update --name NAME [--new-name NAME] …
omaremote shares password --name NAME --password-stdin   # reads one line from stdin
omaremote shares mount-all | unmount-all
omaremote shares toggle --name NAME on|off
omaremote shares open --name NAME
omaremote shares remove --name NAME
```

SMB passwords are only accepted over stdin (`--password-stdin`, one line) or from the panel; there is no `--password VALUE` option, so a password never shows up in process lists. Passwords, usernames and domains must not contain line breaks. A saved password is tied to the share's host, share, username and domain: `shares update` removes it when any of those change and no new password is given, and mounting refuses a saved password that belongs to a different target (or was saved by a version before 0.2.1, which did not record the target; save the password again in that case). `shares update --clear-password` forgets a saved password. When a share has a username but no domain, the helper sends an empty domain line before the password, because `gio mount` asks for Domain before Password whenever the URI has no domain. Mount failures are remembered in `$XDG_RUNTIME_DIR/omaremote/state.json` (mode 0600) until a retry or unmount.

Tests: `python3 -m unittest discover -s tests -v`.

## Folio integration (optional)

OmaRemote can show your shares and SSH hosts in the sidebar of the Folio file manager. It is off by default.

```bash
omaremote folio status
omaremote folio enable
omaremote folio disable
omaremote folio config --shares on|off
omaremote folio config --ssh-mode pinned-recent|pinned|all
omaremote folio config --pin ALIAS
omaremote folio config --unpin ALIAS
```

Enabling installs `~/.local/share/folio/plugins/omaremote/` (**Remote Shares**) and `~/.local/share/folio/plugins/omaremote-ssh/` (**SSH Hosts**). Press F5 in Folio to reload plugins. Right-click files and choose **Share → Upload To** to copy them to a share or to `~/uploads` on an SSH host. Folio draws sidebar plugin rows with an icon and name; the mounted/unmounted and pinned/recent details appear in Folio's list view and details column. In the capped SSH modes the All SSH Hosts view lists the same hosts as the sidebar, because a Folio view shows its plugin's items. Settings and pins live in `~/.config/omaremote/folio.json`.

## Remove

Toggle shares off in the panel first (unmounts sshfs / `gio mount -u`), then:

```bash
omarchy plugin disable omaremote
omarchy plugin remove omaremote
```

Removing the plugin leaves `~/.config/omaremote/` and any marked SSH blocks in place:

```bash
omaremote shares list   # then toggle off / remove each share
omaremote hosts remove --alias NAME
rm -rf ~/.config/omaremote
```

## License

MIT
