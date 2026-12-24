# Changelog

## 0.4.0 (2026-12-24)

Same-host links, a "Last used" marker, and small hardening fixes.

- **Same host across sections.** Rows that point at the same machine are linked by exact local targets: SSH `HostName` (or the alias when none is set), SSHFS alias resolved the same way, SMB host, and local Tailscale peers (`DNSName`, `HostName`, unique short name, Tailscale IPs). No DNS lookups, pings or network probes, and no fuzzy matching. Rows stay separate. Linked Folio items get `badge` and `group` fields and a `Same host as` details row; `same-host.json` (mode 0600) maps Tailnet peers to groups for a Folio sidebar change.
- **Last used.** The most recently opened remote is stored in `~/.config/omaremote/folio.json`. The popup shows a static perched **Last used** pill and a blue border on that card. Folio items get `"lastUsed": true`.
- **Settings.** **Highlight same host across sections** and **Show "Last used" badge & highlight** in **Settings → Integrations**, both on by default and independent. `omaremote folio config --same-host-badges on|off` and `--last-used-highlight on|off`. Keys with the same names under `[plugins.omaremote]` in `~/.config/folio/folio.conf` override them for Folio's sidebar only.
- SSH aliases read from `~/.ssh/config` are percent-encoded in `sftp://` URIs, and aliases that are not plain tokens are left out of Folio's SSH lists. SSH `Port` values are used only when they are 1 to 65535.
- Uploads create local destination files with `O_CREAT|O_EXCL|O_NOFOLLOW` and never follow symbolic links.
- Turning the Folio integration off removes only the files OmaRemote wrote; other files in those plugin folders are kept.
- Stored share names are checked again before they are listed in Folio, and `gio mount` / `gio info` calls pass `--` before the URI.
- QML moved to `src-0-4-0/` so it reloads without restarting the shell.

## 0.3.0 (2026-12-24)

Optional Folio file manager integration, plus small hardening fixes.

- **Folio sidebar sections.** `omaremote folio enable` installs two Folio plugins under `~/.local/share/folio/plugins/`: `omaremote/` adds a **Remote Shares** section (SMB and SSHFS shares; a mounted share opens its mount folder, an unmounted share is mounted first) and `omaremote-ssh/` adds an **SSH Hosts** section (hosts from `~/.ssh/config`, opened over SFTP). `omaremote folio disable` removes only those folders. The integration is off until turned on.
- **Popup controls.** SSH host rows get a pin star (and a **Pin to Folio** / **Unpin from Folio** menu entry) while the integration is on. A quiet **Folio · On** / **Folio · Off** button in the footer opens **Settings → Integrations**, with the master switch, plugin install status, **SMB shares in Folio**, and **SSH hosts in Folio** (`Pinned + Recent (max 8)` by default, `Pinned only`, `All hosts`). When Folio is not installed the settings sheet shows one muted row.
- **Pins and recents** are stored in `~/.config/omaremote/folio.json` (mode 0600). With no pinned hosts, the six most recent (or first six) hosts are shown. The **All SSH Hosts** view row at the end of the SSH Hosts section is the overflow row.
- **Share → Upload To.** Right-click files in Folio to copy them to a mounted share (an unmounted share is mounted first) or to `~/uploads` on an SSH host. Existing names are never overwritten; `name (2).ext` is used instead. Files are passed as separate arguments, never through a shell.
- **Plugin file safety.** Plugin folders and commands are created 0700 and data files 0600, owned by you; symlinked Folio plugin folders, plugin files and `folio.json` are refused. A plugin folder that OmaRemote did not create is never overwritten or removed.
- **Polls are local only.** Folio polls read config files, `~/.ssh/config`, the mount table and the gvfs folder listing; no network probes.
- Remembered mount errors no longer make `shares toggle ... on` or `mount-all` fail when the state folder is a symlink.
- SMB hosts must be a hostname, an IPv4 address or a bracketed IPv6 address; `@`, `/`, `?`, `#` and similar characters are rejected.
- A symlinked `~/mnt` is refused, and private files are refused when their parent folder is a symlink.
- Closing the popup also clears the password kept on the running job.

## 0.2.1 (2026-12-23)

Security hardening.

- **Saved SMB passwords are tied to their target.** Each saved password records the host, share, username and domain it belongs to. Editing a share and changing any of those removes the saved password unless a new one is entered, and mounting refuses to send a saved password that belongs to a different target. Passwords saved by 0.2.0 or earlier have no recorded target, so they are not sent; save the password again once after updating. The Edit sheet says when a change will remove the saved password.
- **Private folders stay private.** The config, credentials and state folders are checked without following symlinks (must be a real folder owned by you) and set to mode 0700 on every write, including folders that already existed with looser permissions. Symlinked folders are refused.
- **Mount folders cannot escape `~/mnt` through symlinks.** Every existing folder on the way to a mount point is checked, and a symlinked folder under `~/mnt` is refused. The check runs again right before mount folders or links are created.
- **Credential, config and state files are read safely.** They are opened without following symlinks and must be regular files owned by you.
- **No password on the command line.** The legacy `--password VALUE` option is removed; use `--password-stdin`.
- **No line breaks in saved credentials.** Passwords, usernames and domains containing `\r` or `\n` are rejected, so extra `key=value` lines cannot be injected.
- **SMB prompt order.** When a share has a username but no domain, `gio mount` asks for the domain before the password. The helper now sends an empty domain line first so the password is read as the password.
- **Panel:** the password field is cleared when the sheet closes, after saving, and when the popup closes; finished and queued jobs no longer keep the password.
- QML moved to `src-0-2-1/` so it reloads without restarting the shell.

## 0.2.0 (2026-12-23)

Ground-up popup redesign.

- **Bar pill states**: Idle (`0`), Active (green count + dot), Busy (spinner), Attention (red `!`). The tooltip says why, and attention takes priority over busy, which takes priority over active. Left-click opens the popup and right-click refreshes, as before.
- **Shares tab**: live status header (`2 of 4 mounted · 1 error`), refresh, and `+ Add`. A segmented `Shares (n)` | `SSH Hosts (n)` switch opens on Shares when shares exist. Each share card has a status dot, an `SMB`/`SSHFS` chip, a mount switch, a quick action (open folder, edit, or retry), and a `⋮` menu (Open folder, Copy mount path, Edit, Remove with inline confirm).
- **Mount all / Unmount all** footer buttons and keyboard hints.
- **SSH Hosts tab**: fuzzy search, `Managed` vs `SSH config` chips, a one-click **Terminal** button, and a `⋮` menu (Open files over SFTP, Copy public key with inline "Public key copied", Edit/Remove for managed hosts).
- **Add/Edit share and host sheets** inside the popup. They have an SSHFS/SMB toggle, labeled fields, the `~/mnt/<name>` hint, an optional SMB user and password with a show/hide eye (saved per share at mode 0600), an Advanced domain field, a live URI preview, and Delete / Cancel / Save.
- **Inline error cards** give a plain-language reason (Host unreachable, SSH key not accepted, Password needed, and others) with **Retry**, plus **Details** you can expand and copy. Failures are remembered in `$XDG_RUNTIME_DIR/omaremote/state.json` (mode 0600) until a retry or unmount.
- **One-time setup card** appears when sshfs, gvfs-smb, gio, or wl-clipboard is missing, with **Install in terminal**, **Copy**, and **Recheck**. The other protocol keeps working.
- **Empty state** with **Add your first share**.
- Helper: new `status`, `tools`, `version`, `shares mount-all`, and `shares unmount-all` commands. New `--password-stdin` option (the UI never puts a password in argv) and `--clear-password`. QML moved to `src-0-2-0c/` so it hot-reloads without restarting Quickshell. 0.1.22 QML is kept in `legacy/0.1.22/`.
- Kept from 0.1.22: GUI display/session environment for the file manager, PATH/env hardening, and every keyboard shortcut (Ctrl+Enter files, Ctrl+K copy key, Shift+Enter edit).
- Tests: `python3 -m unittest discover -s tests -v`.
