pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "Model.js" as Model

// OmaRemote 0.4.0 — redesigned popup with optional Folio sidebar integration
// and a static "Last used" pill on the most recently opened remote.
// Shares tab · SSH Hosts tab · in-popup Add/Edit sheets · inline error,
// one-time setup and empty states · bar pill states.
Panel {
  id: root
  moduleName: "omaremote"
  ipcTarget: moduleName
  manageIpc: false

  // ---- palette (same as the OmaPass popup) ----
  readonly property color cCard: "#13161d"
  readonly property color cInput: "#171b24"
  readonly property color cButton: "#1d2230"
  readonly property color cButtonHot: "#242a3a"
  readonly property color cBorder: "#262b38"
  readonly property color cBorderStrong: "#333a4a"
  readonly property color cText: "#e6eaf2"
  readonly property color cSub: "#8b95a7"
  readonly property color cFaint: "#6b7485"
  readonly property color cAccent: "#6b93ff"
  readonly property color cGreen: "#22c55e"
  readonly property color cGreenText: "#4ade80"
  readonly property color cAmber: "#f59e0b"
  readonly property color cAmberText: "#fbbf24"
  readonly property color cRed: "#ef4444"
  readonly property color cRedText: "#f87171"
  readonly property color cOnAccent: "#0b0d12"

  // qs.Commons types these as QtObject, so qmllint can't see their members.
  // qmllint disable missing-property
  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property int fsCaption: Style.font.caption
  readonly property int fsSmall: Style.font.bodySmall
  readonly property int fsBody: Style.font.body
  readonly property int fsSub: Style.font.subtitle
  readonly property int fsTitle: Style.font.title
  readonly property int fsHeading: Style.font.heading
  readonly property int fsDisplay: Style.font.display
  // qmllint enable missing-property
  readonly property bool reduceMotion: Style.reduceMotion
  readonly property string home: Quickshell.env("HOME")

  // ---- data from the helper ----
  property var shares: []
  property var hosts: []
  property var hostErrors: []
  property var tools: ({})
  property var setup: []
  property string sharesError: ""
  property string globalError: ""
  property bool loaded: false
  property bool loading: false
  property bool refreshQueued: false

  // ---- view state ----
  property int tab: 0                 // 0 Shares, 1 SSH Hosts
  property bool tabChosen: false
  property string view: "list"        // list | share | host
  property int selectedIndex: 0
  property string query: ""
  property string menuKey: ""         // "s:<name>" / "h:<alias>" with an open ⋮ menu
  property string confirmKey: ""      // "s:<name>" / "h:<alias>" waiting for remove confirm
  property string expandedShare: ""   // error card expanded
  property string detailsShare: ""    // technical details revealed
  property string flashKey: ""        // "h:<alias>" / "s:<name>"
  property string flashText: ""
  property string setupFeedback: ""   // "copied:<id>" / "missing:<id>"
  property bool enterPressed: false

  // ---- running actions ----
  property var queue: []
  property var currentJob: null
  property string pendingStdin: ""
  property string busyShare: ""
  property string busyText: ""
  property bool busyAll: false
  property string busyAllKind: ""

  // ---- share sheet ----
  property string editingShare: ""
  property var editingShareRow: null
  property string fType: "sshfs"
  property string fName: ""
  property string fAlias: ""
  property string fRemote: "."
  property string fHost: ""
  property string fSmb: ""
  property string fMount: ""
  property string fUser: ""
  property string fPassword: ""
  property string fDomain: ""
  property bool fShowPassword: false
  property bool fAdvanced: false
  property bool fClearPassword: false
  property string formError: ""
  property string formErrorField: ""
  property bool confirmDelete: false

  // ---- host sheet ----
  property string editingHost: ""
  property string hAlias: ""
  property string hHostname: ""
  property string hUser: ""
  property string hIdentity: "~/.ssh/id_ed25519"
  property bool hGenerate: false

  // ---- Folio integration (checked once each time the popup opens) ----
  property bool folioInstalled: false
  property bool folioEnabled: false
  property bool folioSharesEnabled: true
  property string folioSshMode: "pinned-recent"
  property var folioPinned: []
  property bool folioInstalledOk: false
  property string folioPluginPath: "~/.local/share/folio/plugins/omaremote/"
  property int folioHostCount: 0
  property int folioShareCount: 0
  property string folioError: ""
  // ---- 0.4.0 display options ----
  property bool sameHostBadges: true
  property bool lastUsedHighlight: true
  property string lastUsedKind: ""
  property string lastUsedId: ""
  // The popup palette is dark; a dark foreground means a light theme.
  readonly property bool lightTheme: (0.299 * foreground.r + 0.587 * foreground.g + 0.114 * foreground.b) < 0.5
  readonly property color lastUsedBorder: lightTheme ? "#2563eb" : "#60a5fa"
  readonly property color lastUsedFill: Qt.rgba(59 / 255, 130 / 255, 246 / 255, 0.10)
  readonly property color lastUsedPillFill: lightTheme ? "#fff1f2" : "#1c1015"
  readonly property color lastUsedPillBorder: lightTheme ? "#e11d48" : "#f43f5e"
  readonly property color lastUsedPillText: lightTheme ? "#9f1239" : "#ffe4e6"
  readonly property bool folioBusy: currentJob !== null && String(currentJob.kind).indexOf("folio") === 0
  readonly property bool showPinStars: folioInstalled && folioEnabled

  function isPinned(host) {
    if (!host || !host.alias) return false
    return folioPinned.indexOf(String(host.alias)) !== -1
  }

  function applyFolio(result) {
    if (!result || result.ok === false) {
      folioError = String(result && result.error || "Could not read Folio settings")
      return
    }
    folioError = ""
    folioInstalled = !!result.folioInstalled
    folioEnabled = !!result.enabled
    folioSharesEnabled = result.sharesEnabled !== false
    folioSshMode = String(result.sshMode || "pinned-recent")
    folioPinned = result.pinned instanceof Array ? result.pinned.map(String) : []
    folioInstalledOk = !!result.installedOk
    folioHostCount = Number(result.hostCount || 0)
    sameHostBadges = result.sameHostBadges !== false
    lastUsedHighlight = result.lastUsedHighlight !== false
    var last = result.lastUsed
    lastUsedKind = last && last.kind ? String(last.kind) : ""
    lastUsedId = last && last.id ? String(last.id) : ""
    folioShareCount = Number(result.shareCount || 0)
    var dir = String(result.pluginsDir || "")
    if (dir !== "") {
      if (home !== "" && dir.indexOf(home) === 0) dir = "~" + dir.slice(home.length)
      folioPluginPath = dir + "/omaremote/"
    }
  }

  function refreshFolio() {
    if (folioProc.running) return
    folioProc.command = helperCommand(["folio", "status"])
    folioProc.running = true
  }

  function openSettings() {
    menuKey = ""
    confirmKey = ""
    folioError = ""
    view = "settings"
    refreshFolio()
    Qt.callLater(function() { if (settingsFlick) settingsFlick.contentY = 0 })
  }

  function setFolioEnabled(on) {
    enqueue({ kind: "folio", refresh: false, args: ["folio", on ? "enable" : "disable"] })
  }

  function setFolioShares(on) {
    enqueue({ kind: "folio", refresh: false, args: ["folio", "config", "--shares", on ? "on" : "off"] })
  }

  function setFolioSshMode(mode) {
    if (mode === folioSshMode) return
    enqueue({ kind: "folio", refresh: false, args: ["folio", "config", "--ssh-mode", String(mode)] })
  }

  function isLastUsedShare(share) {
    return lastUsedHighlight && lastUsedKind === "share" && !!share && String(share.name) === lastUsedId
  }

  function isLastUsedHost(host) {
    return lastUsedHighlight && lastUsedKind === "ssh" && !!host && String(host.alias) === lastUsedId
  }

  function markUsed(kind, ident) {
    Quickshell.execDetached(helperCommand(["folio", "used", kind, String(ident)]))
  }

  function setSameHostBadges(on) {
    enqueue({ kind: "folio", refresh: false, args: ["folio", "config", "--same-host-badges", on ? "on" : "off"] })
  }

  function setLastUsedHighlight(on) {
    enqueue({ kind: "folio", refresh: false, args: ["folio", "config", "--last-used-highlight", on ? "on" : "off"] })
  }

  function togglePin(host) {
    if (!host || !host.alias) return
    var alias = String(host.alias)
    enqueue({ kind: "folio", refresh: false,
              args: ["folio", "config", isPinned(host) ? "--unpin" : "--pin", alias] })
  }

  readonly property int mountedCount: Model.mountedCount(shares)
  readonly property int errorCount: Model.errorCount(shares)
  readonly property var filteredHosts: Model.filterHosts(hosts, query)
  readonly property var currentList: tab === 0 ? shares : filteredHosts
  readonly property bool busy: currentJob !== null && (busyShare !== "" || busyAll || currentJob.kind === "open" || currentJob.kind === "files")
  readonly property string pill: Model.pillState(shares, busy)
  readonly property var setupSmb: Model.setupFor(setup, "smb")
  readonly property var setupSshfs: Model.setupFor(setup, "sshfs")
  readonly property var setupClipboard: Model.setupFor(setup, "clipboard")
  readonly property bool hasSmbShares: shares.some(function(s) { return s && s.type === "smb" })
  readonly property bool hasSshfsShares: shares.some(function(s) { return s && s.type === "sshfs" })
  readonly property var visibleSetup: {
    var items = []
    if (setupSshfs && hasSshfsShares) items.push(setupSshfs)
    if (setupSmb && hasSmbShares) items.push(setupSmb)
    return items
  }
  readonly property var hostOptions: {
    var out = []
    for (let i = 0; i < hosts.length; i++) {
      const h = hosts[i]
      if (!h || !h.alias) continue
      out.push({ value: String(h.alias), label: String(h.alias), description: Model.hostTarget(h) })
    }
    return out
  }
  readonly property bool sheetOpen: view !== "list"
  // Popup is capped at 620; these keep the scroll areas inside that cap so the
  // header and footer always stay visible.
  readonly property int maxBodyHeight: Style.space(430)
  readonly property int maxSheetHeight: Style.space(480)

  function motion(ms) { return reduceMotion ? 0 : ms }
  function alpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }
  function shareKey(share) { return "s:" + String(share && share.name || "") }
  function hostKey(host) { return "h:" + String(host && host.alias || "") }

  function helperPath() {
    var url = String(Qt.resolvedUrl("../bin/omaremote"))
    return decodeURIComponent(url.replace(/^file:\/\//, ""))
  }

  function helperCommand(args) {
    // Absolute interpreter and an argument array: nothing goes through a shell.
    return ["/usr/bin/python3", helperPath()].concat(args)
  }

  // ---------------------------------------------------------------- status
  function refresh() {
    if (statusProc.running) {
      refreshQueued = true
      return
    }
    loading = true
    statusProc.command = helperCommand(["status"])
    statusProc.running = true
  }

  function applyStatus(raw) {
    loading = false
    var result
    try {
      result = JSON.parse(String(raw || "{}"))
    } catch (error) {
      globalError = "Could not read OmaRemote status"
      return
    }
    if (result.ok === false) {
      globalError = String(result.error || "OmaRemote helper failed")
      return
    }
    shares = result.shares instanceof Array ? result.shares : []
    hosts = result.hosts instanceof Array ? result.hosts : []
    hostErrors = result.hostErrors instanceof Array ? result.hostErrors : []
    tools = result.tools || ({})
    setup = result.setup instanceof Array ? result.setup : []
    sharesError = result.sharesError ? String(result.sharesError) : ""
    if (!loaded && opened && !tabChosen)
      tab = defaultTab()
    loaded = true
    if (setupFeedback.indexOf("recheck:") === 0) {
      const id = setupFeedback.slice(8)
      setupFeedback = Model.setupFor(setup, id) ? "missing:" + id : ""
    }
    if (editingShare !== "") {
      for (let i = 0; i < shares.length; i++)
        if (shares[i].name === editingShare) editingShareRow = shares[i]
    }
    ensureSelection()
  }

  function defaultTab() {
    if (shares.length > 0) return 0
    return hosts.length > 0 ? 1 : 0
  }

  // --------------------------------------------------------------- actions
  function enqueue(job) {
    var q = queue.slice()
    q.push(job)
    queue = q
    if (!actionProc.running && currentJob === null)
      startNext()
  }

  function startNext() {
    if (queue.length === 0) {
      currentJob = null
      busyShare = ""
      busyAll = false
      busyText = ""
      return
    }
    var q = queue.slice()
    var job = q.shift()
    queue = q
    currentJob = job
    busyShare = job.share || ""
    busyAll = job.kind === "all"
    busyAllKind = job.allKind || ""
    busyText = job.busyText || ""
    pendingStdin = job.stdin || ""
    actionProc.out = ""
    actionProc.gotOut = false
    actionProc.gotExit = false
    actionProc.stdinEnabled = pendingStdin !== ""
    actionProc.command = helperCommand(job.args)
    actionProc.running = true
  }

  function finishJob(raw, exitCode) {
    var job = currentJob
    var result = null
    try {
      result = JSON.parse(String(raw || "{}"))
    } catch (error) {
      result = { ok: false, error: "Could not read OmaRemote helper output" }
    }
    if (exitCode !== 0 && result.ok !== false)
      result = { ok: false, error: result.error || "OmaRemote helper failed" }
    if (job) handleResult(job, result)
    // Do not keep the password on the finished job or in the pending stdin slot.
    if (job && job.stdin !== undefined) job.stdin = ""
    pendingStdin = ""
    currentJob = null
    busyShare = ""
    busyAll = false
    busyText = ""
    if (queue.length > 0) Qt.callLater(startNext)
    if (!job || job.refresh !== false) Qt.callLater(refresh)
  }

  function handleResult(job, result) {
    var good = result && result.ok !== false
    var message = String(result && result.error || "")
    if (job.kind === "toggle") {
      if (good) {
        if (expandedShare === job.share) expandedShare = ""
        globalError = ""
      } else if (!result.share) {
        globalError = message
      } else {
        expandedShare = job.share
      }
    } else if (job.kind === "all") {
      if (good && result.shares instanceof Array) shares = result.shares
      if (!good) globalError = message
    } else if (job.kind === "save-share" || job.kind === "save-host") {
      if (good) {
        closeSheet()
      } else {
        formError = message
        formErrorField = ""
      }
    } else if (job.kind === "remove-share" || job.kind === "remove-host") {
      confirmKey = ""
      menuKey = ""
      if (good) {
        if (view !== "list") closeSheet()
      } else {
        globalError = message
      }
    } else if (job.kind === "folio") {
      root.applyFolio(result)
    } else if (job.kind === "pubkey") {
      if (good) flash(job.key, "Public key copied")
      else globalError = message
    } else if (job.kind === "open" || job.kind === "files") {
      if (good) close()
      else globalError = message
    }
  }

  function flash(key, text) {
    flashKey = key
    flashText = text
    flashTimer.restart()
  }

  function copyText(text, key, label) {
    var value = String(text || "")
    if (value === "") return
    if (!tools.wlCopy) {
      globalError = "Copying needs wl-clipboard (see the setup card on SSH Hosts)."
      return
    }
    copyProc.pendingKey = key
    copyProc.pendingLabel = label
    copyProc.command = ["/usr/bin/wl-copy", "--", value]
    copyProc.running = true
  }

  // ---------------------------------------------------------------- shares
  function toggleShare(share) {
    if (!share || !share.name || isBusyShare(share)) return
    if (!share.ready) {
      expandedShare = ""
      return
    }
    var on = !share.mounted
    menuKey = ""
    enqueue({
      kind: "toggle",
      share: String(share.name),
      busyText: (on ? "Mounting " : "Unmounting ") + share.name + "…",
      args: ["shares", "toggle", "--name", String(share.name), on ? "on" : "off"]
    })
  }

  function retryShare(share) {
    if (!share || !share.name || isBusyShare(share)) return
    enqueue({
      kind: "toggle",
      share: String(share.name),
      busyText: "Mounting " + share.name + "…",
      args: ["shares", "toggle", "--name", String(share.name), "on"]
    })
  }

  function openShare(share) {
    if (!share || !share.name) return
    if (!share.mounted) {
      toggleShare(share)
      return
    }
    enqueue({
      kind: "open",
      share: String(share.name),
      busyText: "Opening " + share.name + "…",
      refresh: false,
      args: ["shares", "open", "--name", String(share.name)]
    })
  }

  function mountAll(on) {
    if (busyAll) return
    menuKey = ""
    enqueue({
      kind: "all",
      allKind: on ? "mount" : "unmount",
      busyText: on ? "Mounting all shares…" : "Unmounting all shares…",
      args: ["shares", on ? "mount-all" : "unmount-all"]
    })
  }

  function removeShare(share) {
    if (!share || !share.name) return
    enqueue({ kind: "remove-share", args: ["shares", "remove", "--name", String(share.name)] })
  }

  function isBusyShare(share) {
    if (!share) return false
    if (busyShare !== "" && busyShare === share.name && currentJob && currentJob.kind !== "open") return true
    if (busyAll) return busyAllKind === "mount" ? (!share.mounted && share.ready !== false) : !!share.mounted
    return false
  }

  // ----------------------------------------------------------------- hosts
  function connectHost(host) {
    if (!host || !host.alias) return
    close()
    markUsed("ssh", host.alias)
    Quickshell.execDetached(["omarchy-launch-terminal", "ssh", "--", String(host.alias)])
  }

  function browseHost(host) {
    if (!host || !host.alias) return
    menuKey = ""
    enqueue({
      kind: "files",
      busyText: "Opening " + host.alias + " files…",
      refresh: false,
      args: ["hosts", "files", "--alias", String(host.alias)]
    })
  }

  function copyKey(host) {
    if (!host || !host.alias) return
    menuKey = ""
    if (!tools.wlCopy) {
      globalError = "Copying needs wl-clipboard (see the setup card on SSH Hosts)."
      return
    }
    enqueue({ kind: "pubkey", key: hostKey(host), refresh: false, args: ["hosts", "pubkey", "--alias", String(host.alias)] })
  }

  function copyShareKey(share) {
    if (!share || !share.sshAlias) return
    for (let i = 0; i < hosts.length; i++) {
      if (hosts[i].alias === share.sshAlias) {
        enqueue({ kind: "pubkey", key: shareKey(share), refresh: false, args: ["hosts", "pubkey", "--alias", String(share.sshAlias)] })
        return
      }
    }
    globalError = "Host " + share.sshAlias + " is not in ~/.ssh/config"
  }

  function removeHost(host) {
    if (!host || !host.alias || !host.managed) return
    enqueue({ kind: "remove-host", args: ["hosts", "remove", "--alias", String(host.alias)] })
  }

  // ----------------------------------------------------------------- setup
  function openSetupTerminal(item) {
    if (!item || !(item.packages instanceof Array) || item.packages.length === 0) return
    // Package names come from the helper (validated there) and are passed as
    // positional arguments, never spliced into the script text.
    var script = "echo 'OmaRemote one-time setup'; echo; sudo /usr/bin/pacman -S --needed -- \"$@\"; "
      + "echo; printf 'Press Enter to close... '; read -r _omaremote_done || true"
    setupFeedback = ""
    termProc.setupId = String(item.protocol || "")
    termProc.command = ["omarchy-launch-terminal", "/usr/bin/bash", "-c", script, "omaremote-setup"].concat(item.packages)
    termProc.running = true
  }

  function recheckSetup(item) {
    setupFeedback = "recheck:" + String(item && item.protocol || "")
    refresh()
  }

  function copySetup(item) {
    if (!item || !item.command) return
    if (!tools.wlCopy) return
    copyProc.pendingKey = "setup:" + item.protocol
    copyProc.pendingLabel = "copied"
    copyProc.command = ["/usr/bin/wl-copy", "--", String(item.command)]
    copyProc.running = true
  }

  // ---------------------------------------------------------------- sheets
  function openShareSheet(share) {
    menuKey = ""
    confirmKey = ""
    confirmDelete = false
    formError = ""
    formErrorField = ""
    fShowPassword = false
    fClearPassword = false
    fPassword = ""
    if (share) {
      editingShare = String(share.name)
      editingShareRow = share
      fType = String(share.type || "sshfs")
      fName = String(share.name)
      fAlias = String(share.sshAlias || "")
      fRemote = String(share.remotePath || ".")
      fHost = String(share.host || "")
      fSmb = String(share.share || "")
      fUser = String(share.username || "")
      fDomain = String(share.domain || "")
      fMount = Model.compactPath(share.mountPoint, home)
      fAdvanced = fDomain !== ""
    } else {
      editingShare = ""
      editingShareRow = null
      fType = setupSshfs && !setupSmb ? "smb" : "sshfs"
      fName = ""
      fAlias = ""
      fRemote = "."
      fHost = ""
      fSmb = ""
      fUser = ""
      fDomain = ""
      fMount = ""
      fAdvanced = false
    }
    view = "share"
    Qt.callLater(function() {
      shareSheet.syncFields()
      if (sheetFlick) sheetFlick.contentY = 0
      shareSheet.focusFirst()
    })
  }

  function openHostSheet(host) {
    menuKey = ""
    confirmKey = ""
    confirmDelete = false
    formError = ""
    formErrorField = ""
    if (host) {
      if (!host.managed) return
      editingHost = String(host.alias)
      hAlias = String(host.alias)
      hHostname = String(host.hostname || "")
      hUser = String(host.user || "")
      hIdentity = Model.compactPath(host.identityFile, home) || "~/.ssh/id_ed25519"
    } else {
      editingHost = ""
      hAlias = ""
      hHostname = ""
      hUser = ""
      hIdentity = "~/.ssh/id_ed25519"
    }
    hGenerate = false
    view = "host"
    Qt.callLater(function() {
      hostSheet.syncFields()
      if (hostFlick) hostFlick.contentY = 0
      hostSheet.focusFirst()
    })
  }

  function clearPasswordField() {
    // Drop the typed password from the form state and from the input widget itself.
    fPassword = ""
    if (shareSheet && shareSheet.passInput)
      shareSheet.passInput.text = ""
  }

  function closeSheet() {
    view = "list"
    editingShare = ""
    editingShareRow = null
    editingHost = ""
    clearPasswordField()
    fShowPassword = false
    confirmDelete = false
    formError = ""
    formErrorField = ""
    Qt.callLater(root.focusList)
  }

  function setFormError(field, message) {
    formErrorField = field
    formError = message
  }

  function resolvedShareName() {
    var n = String(fName || "").trim()
    if (n !== "") return n
    if (fType === "sshfs") return String(fAlias || "").trim()
    return ""
  }

  function saveShare() {
    if (currentJob && currentJob.kind === "save-share") return
    var name = resolvedShareName()
    var mount = String(fMount || "").trim()
    var args
    formError = ""
    formErrorField = ""
    if (fType === "sshfs") {
      if (hosts.length === 0) { setFormError("alias", "Add a host first, then pick it here."); return }
      if (fAlias === "") { setFormError("alias", "Pick a host"); return }
      if (name === "") { setFormError("name", "Share name is required"); return }
    } else {
      if (name === "") { setFormError("name", "Share name is required"); return }
      if (String(fHost).trim() === "" || String(fSmb).trim() === "") { setFormError("host", "SMB host and share are required"); return }
    }
    if (editingShare !== "") {
      args = ["shares", "update", "--name", editingShare, "--type", fType]
      if (name !== editingShare) args.push("--new-name", name)
    } else {
      args = ["shares", "add", "--name", name, "--type", fType]
    }
    if (fType === "sshfs") {
      args.push("--ssh-alias", fAlias, "--remote-path", String(fRemote).trim() === "" ? "." : String(fRemote).trim())
    } else {
      args.push("--host", String(fHost).trim(), "--share", String(fSmb).trim())
      args.push("--username", String(fUser).trim())
      args.push("--domain", String(fDomain).trim())
    }
    if (mount !== "") args.push("--mount-point", mount)
    var stdin = ""
    if (fType === "smb" && fPassword !== "") {
      // The password goes over stdin, never argv (argv is visible in /proc).
      args.push("--password-stdin")
      stdin = fPassword
    } else if (fType === "smb" && fClearPassword && editingShare !== "") {
      args.push("--clear-password")
    }
    enqueue({ kind: "save-share", args: args, stdin: stdin })
    // The password now lives only on the queued job until it is written to stdin.
    clearPasswordField()
  }

  function saveHost() {
    if (currentJob && currentJob.kind === "save-host") return
    formError = ""
    formErrorField = ""
    if (String(hAlias).trim() === "" || String(hHostname).trim() === "" || String(hUser).trim() === "") {
      setFormError("host", "Name, hostname, and user are required")
      return
    }
    var identity = String(hIdentity).trim() === "" ? "~/.ssh/id_ed25519" : String(hIdentity).trim()
    var args
    if (editingHost !== "") {
      args = ["hosts", "update", "--alias", editingHost, "--hostname", String(hHostname).trim(),
              "--user", String(hUser).trim(), "--identity", identity]
      if (String(hAlias).trim() !== editingHost) args.push("--new-alias", String(hAlias).trim())
    } else {
      args = ["hosts", "add", "--alias", String(hAlias).trim(), "--hostname", String(hHostname).trim(),
              "--user", String(hUser).trim(), "--identity", identity]
    }
    if (hGenerate) args.push("--generate-key")
    enqueue({ kind: "save-host", args: args })
  }

  function deleteFromSheet() {
    if (!confirmDelete) {
      confirmDelete = true
      return
    }
    confirmDelete = false
    if (view === "share" && editingShare !== "")
      enqueue({ kind: "remove-share", args: ["shares", "remove", "--name", editingShare] })
    else if (view === "host" && editingHost !== "")
      enqueue({ kind: "remove-host", args: ["hosts", "remove", "--alias", editingHost] })
  }

  // -------------------------------------------------------------- keyboard
  function ensureSelection() {
    if (currentList.length === 0) selectedIndex = 0
    else selectedIndex = Math.max(0, Math.min(selectedIndex, currentList.length - 1))
  }

  function select(index) {
    if (currentList.length === 0) return
    selectedIndex = Math.max(0, Math.min(currentList.length - 1, index))
  }

  function selectedItem() {
    if (currentList.length === 0) return null
    return currentList[Math.max(0, Math.min(selectedIndex, currentList.length - 1))]
  }

  function moveSelection(delta) {
    if (currentList.length === 0) return
    select(selectedIndex + delta)
    var column = tab === 0 ? shareColumn : hostColumn
    if (column && column.children[selectedIndex]) scrollIntoView(column.children[selectedIndex])
  }

  function scrollIntoView(item) {
    if (!item || !listFlick) return
    var point = item.mapToItem(listFlick.contentItem, 0, 0)
    var top = point.y
    var bottom = top + item.height
    var margin = Style.space(4)
    var maxY = Math.max(0, listFlick.contentHeight - listFlick.height)
    if (top < listFlick.contentY + margin) listFlick.contentY = Math.max(0, top - margin)
    else if (bottom > listFlick.contentY + listFlick.height - margin)
      listFlick.contentY = Math.min(maxY, bottom + margin - listFlick.height)
  }

  function setTab(index) {
    if (index === tab) return
    tabChosen = true
    tab = index
  }

  function enterAction(modifiers) {
    var item = selectedItem()
    if (!item) return
    if (tab === 1) {
      if (modifiers & Qt.ControlModifier) browseHost(item)
      else if (modifiers & Qt.ShiftModifier) openHostSheet(item)
      else connectHost(item)
      return
    }
    if (modifiers & Qt.ShiftModifier) openShareSheet(item)
    else if (item.state === "error") expandedShare = expandedShare === item.name ? "" : String(item.name)
    else openShare(item)
  }

  function handleEscape() {
    if (view !== "list") { closeSheet(); return }
    if (confirmKey !== "" || menuKey !== "") { confirmKey = ""; menuKey = ""; return }
    if (query !== "") { query = ""; if (searchField) searchField.text = ""; return }
    close()
  }

  function focusList() {
    if (!opened) return
    if (tab === 1 && view === "list" && searchField) searchField.forceActiveFocus()
    else keyCatcher.forceActiveFocus()
  }

  function sheetKey(event) {
    if (event.key === Qt.Key_Escape) {
      closeSheet()
      event.accepted = true
    }
  }

  function sheetAccept() {
    if (view === "share") saveShare()
    else if (view === "host") saveHost()
  }

  function headerSubtitle() {
    if (loading && !loaded) return "Reading…"
    if (tab === 1) return hosts.length === 0 ? "No SSH hosts found" : Model.plural(hosts.length, "SSH host")
    if (shares.length === 0) return "No shares yet"
    var text = mountedCount + " of " + shares.length + " mounted"
    if (errorCount > 0) return text + " · " + Model.plural(errorCount, "error")
    if (visibleSetup.length > 0)
      return "Setup needed for " + visibleSetup.map(function(s) { return s.protocol === "smb" ? "SMB" : "SSHFS" }).join(" + ") + " shares"
    return text
  }

  function headerAttention() {
    return tab === 0 && (errorCount > 0 || visibleSetup.length > 0)
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onTabChanged: {
    selectedIndex = 0
    menuKey = ""
    confirmKey = ""
    if (listFlick) listFlick.contentY = 0
    Qt.callLater(root.focusList)
  }
  onFilteredHostsChanged: if (tab === 1) selectedIndex = 0
  onOpenedChanged: {
    if (opened) {
      query = ""
      if (searchField) searchField.text = ""
      selectedIndex = 0
      menuKey = ""
      confirmKey = ""
      globalError = ""
      setupFeedback = ""
      tabChosen = false
      view = "list"
      if (loaded) tab = defaultTab()
      refresh()
      refreshFolio()
      Qt.callLater(root.focusList)
    } else {
      if (view !== "list") closeSheet()
      clearPasswordField()
      // Forget passwords still waiting in queued jobs when the popup closes.
      queue = queue.map(function(job) {
        if (job && job.stdin !== undefined) job.stdin = ""
        return job
      })
      // Also forget the running job's password (already handed to the helper
      // over stdin, but not kept in the popup afterwards).
      if (currentJob && currentJob.stdin !== undefined) currentJob.stdin = ""
      pendingStdin = ""
    }
  }

  Component.onCompleted: {
    refresh()
    refreshFolio()
  }

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { root.refresh(); return "ok" }
    function count(): int { return root.mountedCount }
  }

  Process {
    id: statusProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatus(text)
    }
    stderr: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      root.loading = false
      if (root.refreshQueued) {
        root.refreshQueued = false
        Qt.callLater(root.refresh)
      }
    }
  }

  Process {
    id: actionProc
    property string out: ""
    property bool gotOut: false
    property bool gotExit: false
    property int exitStatus: 0
    function maybeFinish() {
      if (!gotOut || !gotExit) return
      var raw = out
      out = ""
      gotOut = false
      gotExit = false
      root.finishJob(raw, exitStatus)
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        actionProc.out = text
        actionProc.gotOut = true
        actionProc.maybeFinish()
      }
    }
    stderr: StdioCollector { waitForEnd: true }
    onStarted: {
      if (root.pendingStdin !== "") {
        write(root.pendingStdin + "\n")
        root.pendingStdin = ""
        stdinEnabled = false
      }
    }
    onExited: function(exitCode) {
      root.pendingStdin = ""
      actionProc.exitStatus = exitCode
      actionProc.gotExit = true
      actionProc.maybeFinish()
    }
  }

  Process {
    id: folioProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          root.applyFolio(JSON.parse(String(text || "{}")))
        } catch (error) {
          root.folioError = "Could not read Folio settings"
        }
      }
    }
    stderr: StdioCollector { waitForEnd: true }
  }

  Process {
    id: copyProc
    property string pendingKey: ""
    property string pendingLabel: ""
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.globalError = "Could not copy to the clipboard"
        return
      }
      if (copyProc.pendingKey.indexOf("setup:") === 0) {
        root.setupFeedback = "copied:" + copyProc.pendingKey.slice(6)
        setupFeedbackTimer.restart()
      } else {
        root.flash(copyProc.pendingKey, copyProc.pendingLabel)
      }
    }
  }

  // omarchy-launch-terminal execs the terminal, so this exits when the setup
  // window closes; then the tools are checked again.
  Process {
    id: termProc
    property string setupId: ""
    onExited: root.recheckSetup({ protocol: termProc.setupId })
  }

  Timer {
    id: flashTimer
    interval: 1500
    onTriggered: { root.flashKey = ""; root.flashText = "" }
  }

  Timer {
    id: setupFeedbackTimer
    interval: 2000
    onTriggered: if (root.setupFeedback.indexOf("copied:") === 0) root.setupFeedback = ""
  }

  // ================================================================ parts
  component Glyph: Text {
    textFormat: Text.PlainText
    font.family: root.fontFamily
    font.pixelSize: root.fsBody
    color: root.cSub
    verticalAlignment: Text.AlignVCenter
    horizontalAlignment: Text.AlignHCenter
  }

  // Static perched "Last used" pill: straddles the row's top border, 14 px in
  // from the right edge. No animation.
  component LastUsedPill: Rectangle {
    height: 16
    width: lastUsedLabel.implicitWidth + 14
    radius: 8
    color: root.lastUsedPillFill
    border.width: 1
    border.color: root.lastUsedPillBorder
    anchors.right: parent.right
    anchors.rightMargin: 14
    anchors.verticalCenter: parent.top
    z: 5
    Text {
      id: lastUsedLabel
      anchors.centerIn: parent
      text: "Last used"
      textFormat: Text.PlainText
      color: root.lastUsedPillText
      font.family: root.fontFamily
      font.pixelSize: 9.5
      font.weight: Font.DemiBold
    }
  }

  component TextLine: Text {
    textFormat: Text.PlainText
    font.family: root.fontFamily
    font.pixelSize: root.fsBody
    color: root.cText
    elide: Text.ElideRight
  }

  component Btn: Rectangle {
    id: btn
    property string label: ""
    property string icon: ""
    property string tip: ""
    property string kind: "outline"   // primary | outline | ghost | danger
    property bool compact: false
    property bool spinning: false
    signal clicked()
    readonly property bool hot: btnMouse.containsMouse && enabled
    property color textColor: kind === "primary" ? root.cOnAccent
      : (kind === "danger" ? root.cRedText : root.cText)
    implicitHeight: compact ? Style.space(26) : Style.space(30)
    implicitWidth: btnRow.implicitWidth + (compact ? Style.space(16) : Style.space(24))
    radius: 6
    opacity: enabled ? 1 : 0.45
    color: kind === "primary" ? (hot ? Qt.lighter(root.cAccent, 1.08) : root.cAccent)
      : kind === "danger" ? root.alpha(root.cRed, hot ? 0.22 : 0.12)
      : kind === "ghost" ? (hot ? root.cButton : "transparent")
      : (hot ? root.cButtonHot : root.cCard)
    border.width: (kind === "outline" || kind === "danger") ? 1 : 0
    border.color: kind === "danger" ? root.alpha(root.cRed, 0.45) : (hot ? root.cBorderStrong : root.cBorderStrong)
    Behavior on color { ColorAnimation { duration: root.motion(120) } }
    Accessible.role: Accessible.Button
    Accessible.name: label !== "" ? label : tip
    Row {
      id: btnRow
      anchors.centerIn: parent
      spacing: Style.space(6)
      Glyph {
        id: btnIcon
        visible: btn.icon !== ""
        text: btn.spinning && root.reduceMotion ? "…" : btn.icon
        color: btn.textColor
        font.pixelSize: root.fsSub
        anchors.verticalCenter: parent.verticalCenter
        RotationAnimator on rotation {
          running: btn.spinning && !root.reduceMotion
          from: 0; to: 360; duration: 900; loops: Animation.Infinite
        }
        onVisibleChanged: if (!visible) rotation = 0
      }
      TextLine {
        visible: btn.label !== ""
        text: btn.label
        color: btn.textColor
        font.weight: btn.kind === "primary" ? Font.DemiBold : Font.Medium
        anchors.verticalCenter: parent.verticalCenter
      }
    }
    MouseArea {
      id: btnMouse
      anchors.fill: parent
      hoverEnabled: true
      enabled: btn.enabled
      cursorShape: Qt.PointingHandCursor
      onClicked: btn.clicked()
    }
    PanelToolTip {
      visible: btnMouse.containsMouse && btn.tip !== ""
      text: btn.tip
    }
  }

  component IconBtn: Rectangle {
    id: ib
    property string icon: ""
    property string tip: ""
    property color tone: root.cSub
    property bool spinning: false
    property bool boxed: false
    signal clicked()
    readonly property bool hot: ibMouse.containsMouse && enabled
    implicitWidth: Style.space(30)
    implicitHeight: Style.space(30)
    radius: 6
    opacity: enabled ? 1 : 0.4
    color: hot ? root.cButtonHot : (boxed ? root.cButton : "transparent")
    border.width: boxed ? 1 : 0
    border.color: root.cBorderStrong
    Behavior on color { ColorAnimation { duration: root.motion(120) } }
    Accessible.role: Accessible.Button
    Accessible.name: tip
    Glyph {
      id: ibGlyph
      anchors.centerIn: parent
      text: ib.spinning && root.reduceMotion ? "…" : ib.icon
      color: ib.hot ? root.cText : ib.tone
      font.pixelSize: root.fsTitle
      RotationAnimator on rotation {
        running: ib.spinning && !root.reduceMotion
        from: 0; to: 360; duration: 900; loops: Animation.Infinite
      }
      onTextChanged: if (!ib.spinning) rotation = 0
    }
    MouseArea {
      id: ibMouse
      anchors.fill: parent
      hoverEnabled: true
      enabled: ib.enabled
      cursorShape: Qt.PointingHandCursor
      onClicked: ib.clicked()
    }
    PanelToolTip {
      visible: ibMouse.containsMouse && ib.tip !== ""
      text: ib.tip
    }
  }

  component Chip: Rectangle {
    id: chip
    property string label: ""
    property color tone: root.cSub
    property bool tinted: false
    implicitHeight: Style.space(18)
    implicitWidth: chipText.implicitWidth + Style.space(12)
    radius: 4
    color: tinted ? root.alpha(tone, 0.14) : root.cButton
    border.width: 1
    border.color: tinted ? root.alpha(tone, 0.45) : root.cBorderStrong
    Text {
      id: chipText
      anchors.centerIn: parent
      text: chip.label
      textFormat: Text.PlainText
      color: chip.tone
      font.family: root.fontFamily
      font.pixelSize: root.fsCaption
      font.weight: Font.DemiBold
    }
  }

  component Dot: Item {
    id: dot
    property string mode: "off"   // mounted | off | error | busy | waiting
    readonly property color tone: state === "mounted" ? root.cGreen
      : state === "error" ? root.cRed
      : state === "busy" ? root.cAccent
      : state === "waiting" ? root.cAmber
      : root.cFaint
    implicitWidth: Style.space(14)
    implicitHeight: Style.space(14)
    Rectangle {
      anchors.centerIn: parent
      width: parent.width
      height: width
      radius: width / 2
      visible: dot.mode === "mounted" || dot.mode === "busy"
      color: root.alpha(dot.tone, 0.18)
    }
    Rectangle {
      anchors.centerIn: parent
      width: Style.space(8)
      height: width
      radius: width / 2
      color: dot.tone
      Behavior on color { ColorAnimation { duration: root.motion(150) } }
    }
  }

  component Segmented: Rectangle {
    id: seg
    property var options: []
    property var icons: []
    property int current: 0
    signal picked(int index)
    implicitHeight: Style.space(36)
    radius: 8
    color: root.cCard
    border.width: 1
    border.color: root.cBorder
    RowLayout {
      anchors.fill: parent
      anchors.margins: Style.space(3)
      spacing: Style.space(3)
      uniformCellSizes: true
      Repeater {
        model: seg.options
        delegate: Rectangle {
          id: segItem
          required property int index
          required property var modelData
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.preferredWidth: 1
          implicitHeight: Style.space(30)
          radius: 6
          readonly property bool isOn: seg.current === index
          color: isOn ? root.cButton : (segMouse.containsMouse ? root.alpha(root.cButton, 0.5) : "transparent")
          border.width: isOn ? 1 : 0
          border.color: root.cBorderStrong
          Behavior on color { ColorAnimation { duration: root.motion(120) } }
          Accessible.role: Accessible.PageTab
          Accessible.name: String(segItem.modelData)
          Row {
            anchors.centerIn: parent
            spacing: Style.space(6)
            Glyph {
              visible: seg.icons.length > segItem.index && String(seg.icons[segItem.index]) !== ""
              text: seg.icons.length > segItem.index ? String(seg.icons[segItem.index]) : ""
              color: segItem.isOn ? root.cText : root.cSub
              anchors.verticalCenter: parent.verticalCenter
            }
            TextLine {
              text: String(segItem.modelData)
              color: segItem.isOn ? root.cText : root.cSub
              font.weight: segItem.isOn ? Font.DemiBold : Font.Normal
              anchors.verticalCenter: parent.verticalCenter
            }
          }
          MouseArea {
            id: segMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: seg.picked(segItem.index)
          }
        }
      }
    }
  }

  component Field: Item {
    id: field
    property string label: ""
    property string labelNote: ""
    property string hint: ""
    property string error: ""
    property string placeholder: ""
    property bool password: false
    property bool revealed: false
    property bool showEye: false
    property alias input: fieldInput
    property alias text: fieldInput.text
    signal edited(string value)
    signal eyeClicked()
    implicitWidth: Style.space(120)
    implicitHeight: fieldCol.implicitHeight
    Column {
    id: fieldCol
    width: field.width
    spacing: Style.space(6)
    Row {
      visible: field.label !== ""
      spacing: Style.space(6)
      TextLine { text: field.label; color: root.cSub; font.pixelSize: root.fsSmall }
      TextLine { visible: field.labelNote !== ""; text: field.labelNote; color: root.cFaint; font.pixelSize: root.fsSmall }
    }
    Item {
      width: parent.width
      height: fieldInput.implicitHeight
      TextField {
        id: fieldInput
        anchors.fill: parent
        foreground: root.foreground
        accent: root.cAccent
        password: field.password
        revealed: field.revealed
        trailingPadding: field.showEye ? Style.space(32) : 0
        placeholderText: field.placeholder
        onTextEdited: field.edited(text)
        onAccepted: root.sheetAccept()
        Keys.onPressed: function(event) { root.sheetKey(event) }
      }
      IconBtn {
        visible: field.showEye
        anchors.right: parent.right
        anchors.rightMargin: Style.space(2)
        anchors.verticalCenter: parent.verticalCenter
        implicitWidth: Style.space(26)
        implicitHeight: Style.space(26)
        icon: field.revealed ? "󰈉" : "󰈈"
        tip: field.revealed ? "Hide password" : "Show password"
        onClicked: field.eyeClicked()
      }
    }
    TextLine {
      visible: field.error !== ""
      width: parent.width
      text: field.error
      color: root.cRedText
      font.pixelSize: root.fsSmall
      wrapMode: Text.WordWrap
      elide: Text.ElideNone
    }
    TextLine {
      visible: field.hint !== "" && field.error === ""
      width: parent.width
      text: field.hint
      color: root.cFaint
      font.pixelSize: root.fsCaption
      wrapMode: Text.WordWrap
      elide: Text.ElideNone
    }
    }
  }

  component SetupCard: Rectangle {
    id: sc
    property var item: null
    readonly property string pid: String(item && item.protocol || "")
    readonly property bool stillMissing: root.setupFeedback === "missing:" + pid
    width: parent ? parent.width : 0
    implicitHeight: scCol.implicitHeight + Style.space(24)
    radius: 8
    color: root.cCard
    border.width: 1
    border.color: stillMissing ? root.alpha(root.cRedText, 0.65) : root.alpha(root.cAmber, 0.45)
    Column {
      id: scCol
      x: Style.space(12)
      y: Style.space(12)
      width: parent.width - Style.space(24)
      spacing: Style.space(8)
      RowLayout {
        width: parent.width
        spacing: Style.space(8)
        Glyph { text: "󰏗"; color: root.cAmberText; font.pixelSize: root.fsSub }
        TextLine { Layout.fillWidth: true; text: "One-time setup"; font.weight: Font.DemiBold }
        Chip { label: "Needs setup"; tone: root.cAmberText; tinted: true }
      }
      TextLine {
        width: parent.width
        text: String(sc.item && sc.item.reason || "")
        color: root.cSub
        font.pixelSize: root.fsSmall
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
      }
      Rectangle {
        width: parent.width
        height: Style.space(32)
        radius: 6
        color: root.cInput
        border.width: 1
        border.color: root.cBorder
        TextLine {
          anchors.fill: parent
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          verticalAlignment: Text.AlignVCenter
          text: "$ " + String(sc.item && sc.item.command || "")
          font.pixelSize: root.fsSmall
        }
      }
      TextLine {
        visible: sc.stillMissing
        width: parent.width
        text: "Still missing. Run the setup, then Recheck."
        color: root.cRedText
        font.pixelSize: root.fsSmall
        wrapMode: Text.WordWrap
      }
      RowLayout {
        width: parent.width
        spacing: Style.space(8)
        Btn {
          Layout.fillWidth: true
          kind: "primary"
          icon: "󰆍"
          label: "Install in terminal"
          enabled: !termProc.running
          onClicked: root.openSetupTerminal(sc.item)
        }
        Btn {
          icon: "󰆏"
          label: root.setupFeedback === "copied:" + sc.pid ? "Copied" : "Copy"
          tip: "Copy the install command"
          enabled: !!root.tools.wlCopy
          onClicked: root.copySetup(sc.item)
        }
        Btn {
          kind: "ghost"
          icon: "󰑐"
          label: "Recheck"
          spinning: root.loading && root.setupFeedback.indexOf("recheck:") === 0
          onClicked: root.recheckSetup(sc.item)
        }
      }
    }
  }

  component MenuAction: Btn {
    kind: "ghost"
    compact: true
  }

  // ============================================================== bar pill
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.pill === "busy" ? (root.reduceMotion ? "󰋊" : "󰦖") : "󰋊"
    labelText: root.pill === "attention" ? "!" : (root.pill === "busy" ? "…" : String(root.mountedCount))
    useActiveColor: false
    active: root.opened
    foreground: root.pill === "attention" ? root.cRedText
      : root.pill === "busy" ? root.cAccent
      : root.pill === "active" ? root.cGreenText
      : root.barForeground
    dimmed: root.pill === "idle" && !root.opened
    tooltipText: Model.pillTooltip(root.pill, root.shares, root.hosts, root.busyText)
    Accessible.name: tooltipText
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) root.refresh()
      else root.toggle()
    }

    NumberAnimation on textRotation {
      running: root.pill === "busy" && !root.reduceMotion
      from: 0; to: 360; duration: 900; loops: Animation.Infinite
      onRunningChanged: if (!running) button.textRotation = 0
    }

    Rectangle {
      z: -1
      visible: root.pill !== "idle"
      anchors.centerIn: parent
      width: parent.width - Style.space(4)
      height: Math.min(parent.height - Style.space(6), Style.space(22))
      radius: 5
      readonly property color tone: root.pill === "attention" ? root.cRed : (root.pill === "busy" ? root.cAccent : root.cGreen)
      color: root.alpha(tone, 0.14)
      border.width: 1
      border.color: root.alpha(tone, 0.45)
    }

    Rectangle {
      visible: root.pill === "active"
      width: Style.space(5)
      height: width
      radius: width / 2
      color: root.cGreen
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.rightMargin: Style.space(3)
      anchors.topMargin: Math.max(Style.space(2), (parent.height - Style.space(22)) / 2 - Style.space(1))
    }
  }

  // ================================================================= popup
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: root.tab === 1 && root.view === "list" ? searchField : keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(layout.implicitHeight, Style.space(620))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: root.view !== "list" || (root.tab === 1 && searchField.activeFocus)
      onMoveRequested: function(dx, dy) { if (dy !== 0) root.moveSelection(dy) }
      onReturnRequested: root.enterPressed = true
      onActivateRequested: function(modifiers) {
        var enter = root.enterPressed
        root.enterPressed = false
        if (enter) root.enterAction(modifiers)
        else if (root.tab === 0) root.toggleShare(root.selectedItem())
        else root.connectHost(root.selectedItem())
      }
      onCloseRequested: root.handleEscape()
      onTabRequested: function(direction) { root.setTab(root.tab === 0 ? 1 : 0) }
      onTextKey: function(text, modifiers) {
        if ((modifiers & Qt.ControlModifier) && root.tab === 1) {
          if (text === "\u000b" || text.toLowerCase() === "k") root.copyKey(root.selectedItem())
          return
        }
        if (root.tab !== 1 || (modifiers & Qt.ControlModifier)) return
        root.query += text
        searchField.text = root.query
        searchField.forceActiveFocus()
      }

      ColumnLayout {
        id: layout
        anchors.fill: parent
        spacing: Style.space(12)

        // ------------------------------------------------------ list header
        RowLayout {
          visible: root.view === "list"
          Layout.fillWidth: true
          spacing: Style.space(10)
          Glyph {
            text: "󰋊"
            color: root.cText
            font.pixelSize: root.fsDisplay
          }
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(2)
            TextLine {
              Layout.fillWidth: true
              text: "OmaRemote"
              font.pixelSize: root.fsTitle
              font.weight: Font.Bold
            }
            TextLine {
              Layout.fillWidth: true
              text: root.headerSubtitle()
              color: root.headerAttention() ? root.cAmberText : root.cSub
              font.pixelSize: root.fsSmall
            }
          }
          IconBtn {
            boxed: true
            icon: "󰑐"
            tip: "Refresh"
            spinning: root.loading || root.busy
            onClicked: root.refresh()
          }
          Btn {
            visible: !(root.tab === 0 && root.loaded && root.shares.length === 0)
            kind: "primary"
            icon: "󰐕"
            label: "Add"
            tip: root.tab === 0 ? "Add a share" : "Add an SSH host"
            onClicked: root.tab === 0 ? root.openShareSheet(null) : root.openHostSheet(null)
          }
        }

        Rectangle {
          visible: root.view === "list"
          Layout.fillWidth: true
          Layout.preferredHeight: 1
          color: root.cBorder
        }

        // Global errors (config unreadable, helper failures not tied to a card).
        Rectangle {
          id: banner
          readonly property string message: root.globalError !== "" ? root.globalError
            : (root.tab === 0 ? root.sharesError : (root.hostErrors.length > 0 ? String(root.hostErrors[0]) : ""))
          visible: root.view === "list" && message !== ""
          Layout.fillWidth: true
          implicitHeight: bannerRow.implicitHeight + Style.space(16)
          radius: 6
          color: root.alpha(root.cRed, 0.1)
          border.width: 1
          border.color: root.alpha(root.cRed, 0.45)
          RowLayout {
            id: bannerRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Style.space(10)
            anchors.rightMargin: Style.space(4)
            spacing: Style.space(8)
            Glyph { text: "󰀨"; color: root.cRedText }
            TextLine {
              Layout.fillWidth: true
              text: banner.message
              color: root.cRedText
              font.pixelSize: root.fsSmall
              wrapMode: Text.WordWrap
              elide: Text.ElideNone
              maximumLineCount: 4
            }
            IconBtn {
              implicitWidth: Style.space(24)
              implicitHeight: Style.space(24)
              icon: "󰅖"
              tip: "Dismiss"
              visible: root.globalError !== ""
              onClicked: root.globalError = ""
            }
          }
        }

        Segmented {
          visible: root.view === "list"
          Layout.fillWidth: true
          options: ["Shares (" + root.shares.length + ")", "SSH Hosts (" + root.hosts.length + ")"]
          current: root.tab
          onPicked: function(index) { root.setTab(index) }
        }

        // Search (SSH Hosts tab)
        Rectangle {
          visible: root.view === "list" && root.tab === 1
          Layout.fillWidth: true
          implicitHeight: Style.space(36)
          radius: 6
          color: root.cInput
          border.width: 1
          border.color: searchField.activeFocus ? root.alpha(root.cAccent, 0.7) : root.cBorder
          Glyph {
            id: searchIcon
            anchors.left: parent.left
            anchors.leftMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            text: "󰍉"
            color: root.cSub
            font.pixelSize: root.fsSub
          }
          TextInput {
            id: searchField
            anchors.left: searchIcon.right
            anchors.right: parent.right
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            color: root.cText
            selectionColor: root.alpha(root.cAccent, 0.4)
            font.family: root.fontFamily
            font.pixelSize: root.fsBody
            clip: true
            onTextEdited: root.query = text
            Accessible.role: Accessible.EditableText
            Accessible.name: "Search hosts"
            TextLine {
              visible: searchField.text === ""
              anchors.verticalCenter: parent.verticalCenter
              text: "Search hosts…"
              color: root.cFaint
            }
            Keys.onPressed: function(event) {
              var ctrl = event.modifiers & Qt.ControlModifier
              if (event.key === Qt.Key_Escape) { root.handleEscape(); event.accepted = true }
              else if (event.key === Qt.Key_Down) { root.moveSelection(1); event.accepted = true }
              else if (event.key === Qt.Key_Up) { root.moveSelection(-1); event.accepted = true }
              else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { root.enterAction(event.modifiers); event.accepted = true }
              else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) { root.setTab(0); event.accepted = true }
              else if (ctrl && event.key === Qt.Key_K) { root.copyKey(root.selectedItem()); event.accepted = true }
            }
          }
        }

        // -------------------------------------------------------- list body
        Flickable {
          id: listFlick
          visible: root.view === "list"
          Layout.fillWidth: true
          Layout.fillHeight: true
          implicitHeight: Math.min(listBody.implicitHeight, root.maxBodyHeight)
          Layout.preferredHeight: Math.max(1, Math.min(listBody.implicitHeight, root.maxBodyHeight))
          Layout.minimumHeight: Math.min(listBody.implicitHeight, Style.space(140))
          contentWidth: width
          contentHeight: listBody.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          interactive: contentHeight > height
          ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

          Column {
            id: listBody
            width: listFlick.width
            // Room for a perched pill on the very first row (the Flickable clips).
            topPadding: ((root.tab === 0 && root.shares.length > 0 && root.visibleSetup.length === 0
                          && root.isLastUsedShare(root.shares[0]))
                         || (root.tab === 1 && root.filteredHosts.length > 0 && !root.setupClipboard
                          && root.isLastUsedHost(root.filteredHosts[0]))) ? 8 : 0
            spacing: Style.space(10)

            // ---- Shares tab: setup cards
            Repeater {
              model: root.tab === 0 ? root.visibleSetup : (root.setupClipboard ? [root.setupClipboard] : [])
              delegate: SetupCard {
                required property var modelData
                item: modelData
              }
            }

            // ---- Shares tab: empty state
            Rectangle {
              visible: root.tab === 0 && root.loaded && root.shares.length === 0
              width: parent.width
              implicitHeight: emptyCol.implicitHeight + Style.space(40)
              radius: 8
              color: root.cCard
              border.width: 1
              border.color: root.cBorder
              Column {
                id: emptyCol
                anchors.centerIn: parent
                width: parent.width - Style.space(40)
                spacing: Style.space(10)
                Rectangle {
                  anchors.horizontalCenter: parent.horizontalCenter
                  width: Style.space(40)
                  height: width
                  radius: 8
                  color: root.cButton
                  border.width: 1
                  border.color: root.cBorderStrong
                  Glyph { anchors.centerIn: parent; text: "󰋊"; color: root.cAccent; font.pixelSize: root.fsHeading }
                }
                TextLine {
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  text: "No remote shares yet"
                  font.weight: Font.Bold
                  font.pixelSize: root.fsSub
                }
                TextLine {
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  text: "Mount an SMB folder or an SSHFS path and open it in your file manager."
                  color: root.cSub
                  font.pixelSize: root.fsSmall
                  wrapMode: Text.WordWrap
                  elide: Text.ElideNone
                }
                Btn {
                  anchors.horizontalCenter: parent.horizontalCenter
                  kind: "primary"
                  icon: "󰐕"
                  label: "Add your first share"
                  onClicked: root.openShareSheet(null)
                }
              }
            }

            // ---- Shares tab: cards
            Column {
              id: shareColumn
              visible: root.tab === 0
              width: parent.width
              spacing: Style.space(10)
              Repeater {
                model: root.tab === 0 ? root.shares : []
                delegate: Item {
                  id: cardSlot
                  required property int index
                  required property var modelData
                  readonly property bool lastUsed: root.isLastUsedShare(modelData)
                  width: shareColumn.width
                  // ~6 px extra space above the badged row for the perched pill.
                  implicitHeight: card.implicitHeight + (lastUsed && index > 0 ? 6 : 0)
                  Rectangle {
                  id: card
                  anchors.bottom: parent.bottom
                  required property int index
                  required property var modelData
                  readonly property var share: modelData
                  readonly property string key: root.shareKey(share)
                  readonly property bool selected: root.selectedIndex === index
                  readonly property bool cardBusy: root.isBusyShare(share)
                  readonly property bool opening: root.currentJob !== null && root.currentJob.kind === "open" && root.busyShare === share.name
                  readonly property string st: cardBusy ? "busy" : String(share.state || "off")
                  readonly property bool isError: share.state === "error"
                  readonly property bool isWaiting: share.state === "waiting"
                  readonly property var problem: share.problem || null
                  readonly property bool expanded: isError && root.expandedShare === share.name
                  readonly property bool menuOpen: root.menuKey === key
                  readonly property bool confirming: root.confirmKey === key
                  readonly property bool flashing: root.flashKey === key
                  readonly property bool lastUsed: cardSlot.lastUsed
                  width: shareColumn.width
                  implicitHeight: cardCol.implicitHeight + Style.space(24)
                  radius: 8
                  color: lastUsed ? root.lastUsedFill : root.cCard
                  border.width: lastUsed ? 1.5 : 1
                  border.color: lastUsed ? root.lastUsedBorder
                    : selected ? root.alpha(root.cAccent, 0.75)
                    : (share.mounted ? root.alpha(root.cGreen, 0.45)
                    : (isError ? root.alpha(root.cRed, 0.45) : root.cBorder))
                  LastUsedPill { visible: card.lastUsed }
                  Behavior on border.color { ColorAnimation { duration: root.motion(150) } }

                  HoverHandler { onHoveredChanged: if (hovered) root.select(card.index) }

                  Column {
                    id: cardCol
                    x: Style.space(12)
                    y: Style.space(12)
                    width: parent.width - Style.space(20)
                    spacing: Style.space(10)

                    RowLayout {
                      width: parent.width
                      spacing: Style.space(10)
                      Dot { mode: card.st }
                      ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Style.space(4)
                        RowLayout {
                          Layout.fillWidth: true
                          spacing: Style.space(8)
                          TextLine {
                            Layout.fillWidth: false
                            Layout.maximumWidth: Style.space(170)
                            text: String(card.share.name)
                            font.pixelSize: root.fsSub
                            font.weight: Font.DemiBold
                          }
                          Chip { label: Model.protocolLabel(card.share.type) }
                          Item { Layout.fillWidth: true }
                        }
                        TextLine {
                          Layout.fillWidth: true
                          text: card.flashing ? root.flashText
                            : card.cardBusy ? (card.share.mounted ? "Unmounting…" : "Mounting…")
                            : card.opening ? "Opening…"
                            : card.isError && card.problem ? String(card.problem.title)
                            : card.isWaiting && card.problem ? String(card.problem.title)
                            : Model.shareSource(card.share)
                          color: card.flashing ? root.cGreenText
                            : card.isError ? root.cRedText
                            : card.isWaiting ? root.cAmberText
                            : root.cSub
                          font.pixelSize: root.fsSmall
                          MouseArea {
                            anchors.fill: parent
                            enabled: card.isError
                            cursorShape: card.isError ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.expandedShare = card.expanded ? "" : String(card.share.name)
                          }
                        }
                      }
                      ToggleSwitch {
                        checked: !!card.share.mounted
                        busy: card.cardBusy
                        interactive: !card.cardBusy && !card.isWaiting
                        enabled: !card.isWaiting
                        opacity: card.isWaiting ? 0.45 : 1
                        cursorRing: false
                        trackHeight: Style.space(22)
                        foreground: root.foreground
                        accent: root.cGreen
                        Accessible.name: (card.share.mounted ? "Unmount " : "Mount ") + card.share.name
                        onToggled: root.toggleShare(card.share)
                      }
                      IconBtn {
                        icon: card.isError ? "󰑓" : (card.share.mounted ? "󰉋" : "󰏫")
                        tone: card.isError ? root.cRedText : root.cSub
                        tip: card.isError ? "Retry" : (card.share.mounted ? "Open folder" : "Edit share")
                        enabled: !card.cardBusy
                        onClicked: {
                          if (card.isError) root.retryShare(card.share)
                          else if (card.share.mounted) root.openShare(card.share)
                          else root.openShareSheet(card.share)
                        }
                      }
                      IconBtn {
                        icon: "󰇙"
                        tip: "More actions"
                        onClicked: {
                          root.confirmKey = ""
                          root.menuKey = card.menuOpen ? "" : card.key
                        }
                      }
                    }

                    // Expanded error: plain-language reason, Retry, Details.
                    Column {
                      visible: card.expanded
                      width: parent.width
                      spacing: Style.space(8)
                      RowLayout {
                        width: parent.width
                        spacing: Style.space(6)
                        Glyph { Layout.alignment: Qt.AlignTop; text: "󰀨"; color: root.cRedText }
                        TextLine {
                          Layout.fillWidth: true
                          text: card.problem ? String(card.problem.text) : ""
                          color: root.cRedText
                          font.pixelSize: root.fsSmall
                          wrapMode: Text.WordWrap
                          elide: Text.ElideNone
                        }
                      }
                      Flow {
                        width: parent.width
                        spacing: Style.space(8)
                        Btn {
                          compact: true
                          icon: "󰑓"
                          label: "Retry"
                          enabled: !card.cardBusy
                          onClicked: root.retryShare(card.share)
                        }
                        Btn {
                          visible: !!card.problem && card.problem.kind === "auth"
                          compact: true
                          icon: "󰌆"
                          label: "Copy public key"
                          onClicked: root.copyShareKey(card.share)
                        }
                        Btn {
                          visible: !!card.problem && (card.problem.kind === "password" || card.problem.kind === "key")
                          compact: true
                          icon: "󰏫"
                          label: "Edit"
                          onClicked: root.openShareSheet(card.share)
                        }
                        MenuAction {
                          label: root.detailsShare === card.share.name ? "Hide details" : "Details"
                          onClicked: root.detailsShare = root.detailsShare === card.share.name ? "" : String(card.share.name)
                        }
                      }
                      Rectangle {
                        visible: root.detailsShare === card.share.name
                        width: parent.width
                        implicitHeight: detailsText.implicitHeight + Style.space(16)
                        radius: 6
                        color: root.cInput
                        border.width: 1
                        border.color: root.cBorder
                        TextLine {
                          id: detailsText
                          anchors.left: parent.left
                          anchors.right: copyDetails.left
                          anchors.top: parent.top
                          anchors.margins: Style.space(8)
                          text: card.problem ? String(card.problem.details || card.share.error || "") : ""
                          color: root.cSub
                          font.pixelSize: root.fsCaption
                          wrapMode: Text.WrapAnywhere
                          elide: Text.ElideNone
                        }
                        IconBtn {
                          id: copyDetails
                          anchors.right: parent.right
                          anchors.top: parent.top
                          anchors.margins: Style.space(3)
                          implicitWidth: Style.space(26)
                          implicitHeight: Style.space(26)
                          icon: "󰆏"
                          tip: "Copy details"
                          onClicked: root.copyText(detailsText.text, card.key, "Details copied")
                        }
                      }
                    }

                    // ⋮ menu
                    Flow {
                      visible: card.menuOpen && !card.confirming
                      width: parent.width
                      spacing: Style.space(4)
                      MenuAction {
                        visible: !!card.share.mounted
                        icon: "󰉋"
                        label: "Open folder"
                        onClicked: { root.menuKey = ""; root.openShare(card.share) }
                      }
                      MenuAction {
                        icon: "󰆏"
                        label: "Copy mount path"
                        onClicked: { root.menuKey = ""; root.copyText(card.share.mountPoint, card.key, "Mount path copied") }
                      }
                      MenuAction {
                        icon: "󰏫"
                        label: "Edit"
                        onClicked: root.openShareSheet(card.share)
                      }
                      MenuAction {
                        icon: "󰩹"
                        label: "Remove"
                        textColor: root.cRedText
                        onClicked: root.confirmKey = card.key
                      }
                    }
                    RowLayout {
                      visible: card.confirming
                      width: parent.width
                      spacing: Style.space(8)
                      TextLine {
                        Layout.fillWidth: true
                        text: "Remove " + card.share.name + "?"
                        color: root.cRedText
                        font.pixelSize: root.fsSmall
                      }
                      Btn { compact: true; kind: "danger"; label: "Remove"; onClicked: root.removeShare(card.share) }
                      Btn { compact: true; label: "Keep"; onClicked: { root.confirmKey = ""; root.menuKey = "" } }
                    }
                  }
                }
                }
              }
            }

            // ---- SSH Hosts tab: cards
            TextLine {
              visible: root.tab === 1 && root.loaded && root.filteredHosts.length === 0
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              topPadding: Style.space(16)
              bottomPadding: Style.space(16)
              text: root.hosts.length === 0 ? "No SSH hosts found" : "No matching SSH hosts"
              color: root.cSub
            }
            Column {
              id: hostColumn
              visible: root.tab === 1
              width: parent.width
              spacing: Style.space(10)
              Repeater {
                model: root.tab === 1 ? root.filteredHosts : []
                delegate: Item {
                  id: hcardSlot
                  required property int index
                  required property var modelData
                  readonly property bool lastUsed: root.isLastUsedHost(modelData)
                  width: hostColumn.width
                  implicitHeight: hcard.implicitHeight + (lastUsed && index > 0 ? 6 : 0)
                  Rectangle {
                  id: hcard
                  anchors.bottom: parent.bottom
                  required property int index
                  required property var modelData
                  readonly property var host: modelData
                  readonly property string key: root.hostKey(host)
                  readonly property bool selected: root.selectedIndex === index
                  readonly property bool menuOpen: root.menuKey === key
                  readonly property bool confirming: root.confirmKey === key
                  readonly property bool flashing: root.flashKey === key
                  readonly property bool pinned: root.isPinned(host)
                  readonly property bool lastUsed: hcardSlot.lastUsed
                  width: hostColumn.width
                  implicitHeight: hcol.implicitHeight + Style.space(24)
                  radius: 8
                  color: lastUsed ? root.lastUsedFill : root.cCard
                  border.width: lastUsed ? 1.5 : 1
                  border.color: lastUsed ? root.lastUsedBorder
                    : (selected ? root.alpha(root.cAccent, 0.75) : root.cBorder)
                  LastUsedPill { visible: hcard.lastUsed }
                  Behavior on border.color { ColorAnimation { duration: root.motion(150) } }

                  HoverHandler { onHoveredChanged: if (hovered) root.select(hcard.index) }

                  Column {
                    id: hcol
                    x: Style.space(14)
                    y: Style.space(12)
                    width: parent.width - Style.space(22)
                    spacing: Style.space(10)
                    RowLayout {
                      width: parent.width
                      spacing: Style.space(10)
                      ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Style.space(4)
                        RowLayout {
                          Layout.fillWidth: true
                          spacing: Style.space(8)
                          TextLine {
                            Layout.maximumWidth: Style.space(150)
                            text: String(hcard.host.alias)
                            font.pixelSize: root.fsSub
                            font.weight: Font.DemiBold
                          }
                          Chip {
                            label: hcard.host.managed ? "Managed" : "SSH config"
                            tone: hcard.host.managed ? root.cAccent : root.cSub
                            tinted: !!hcard.host.managed
                          }
                          Item { Layout.fillWidth: true }
                        }
                        TextLine {
                          Layout.fillWidth: true
                          text: hcard.flashing ? root.flashText : Model.hostTarget(hcard.host)
                          color: hcard.flashing ? root.cGreenText : root.cSub
                          font.pixelSize: root.fsSmall
                        }
                      }
                      IconBtn {
                        visible: root.showPinStars
                        icon: hcard.pinned ? "★" : "☆"
                        tone: hcard.pinned ? root.cAmberText : root.cFaint
                        tip: hcard.pinned ? "Unpin from Folio" : "Pin to Folio"
                        enabled: !root.folioBusy
                        onClicked: root.togglePin(hcard.host)
                      }
                      Btn {
                        icon: "󰆍"
                        label: "Terminal"
                        tip: "ssh " + hcard.host.alias
                        onClicked: root.connectHost(hcard.host)
                      }
                      IconBtn {
                        icon: "󰇙"
                        tip: "More actions"
                        onClicked: {
                          root.confirmKey = ""
                          root.menuKey = hcard.menuOpen ? "" : hcard.key
                        }
                      }
                    }
                    Flow {
                      visible: hcard.menuOpen && !hcard.confirming
                      width: parent.width
                      spacing: Style.space(4)
                      MenuAction { icon: "󰉌"; label: "Open files"; tip: "Files over SFTP (Ctrl+Enter)"; onClicked: root.browseHost(hcard.host) }
                      MenuAction { icon: "󰌆"; label: "Copy public key"; tip: "Ctrl+K"; onClicked: root.copyKey(hcard.host) }
                      MenuAction {
                        visible: root.showPinStars
                        icon: hcard.pinned ? "★" : "☆"
                        label: hcard.pinned ? "Unpin from Folio" : "Pin to Folio"
                        onClicked: { root.menuKey = ""; root.togglePin(hcard.host) }
                      }
                      MenuAction { visible: !!hcard.host.managed; icon: "󰏫"; label: "Edit"; tip: "Shift+Enter"; onClicked: root.openHostSheet(hcard.host) }
                      MenuAction { visible: !!hcard.host.managed; icon: "󰩹"; label: "Remove"; textColor: root.cRedText; onClicked: root.confirmKey = hcard.key }
                      TextLine {
                        visible: !hcard.host.managed
                        topPadding: Style.space(6)
                        text: "Read-only: from " + Model.compactPath(hcard.host.source, root.home)
                        color: root.cFaint
                        font.pixelSize: root.fsCaption
                      }
                    }
                    RowLayout {
                      visible: hcard.confirming
                      width: parent.width
                      spacing: Style.space(8)
                      TextLine {
                        Layout.fillWidth: true
                        text: "Remove " + hcard.host.alias + " from ~/.ssh/config?"
                        color: root.cRedText
                        font.pixelSize: root.fsSmall
                      }
                      Btn { compact: true; kind: "danger"; label: "Remove"; onClicked: root.removeHost(hcard.host) }
                      Btn { compact: true; label: "Keep"; onClicked: { root.confirmKey = ""; root.menuKey = "" } }
                    }
                  }
                }
                }
              }
            }
          }
        }

        // ------------------------------------------------------ list footer
        Rectangle {
          visible: root.view === "list"
          Layout.fillWidth: true
          Layout.preferredHeight: 1
          color: root.cBorder
        }
        RowLayout {
          visible: root.view === "list" && !(root.tab === 0 && root.shares.length === 0)
          Layout.fillWidth: true
          spacing: Style.space(8)
          TextLine {
            Layout.fillWidth: true
            text: root.tab === 0 ? Model.footerStatus(root.shares) : Model.plural(root.hosts.length, "host")
            color: root.tab === 0 && root.errorCount > 0 ? root.cRedText : root.cSub
            font.pixelSize: root.fsSmall
          }
          Btn {
            id: folioFooterBtn
            visible: root.tab === 1 || root.tab === 0
            icon: "󰒓"
            kind: "outline"
            label: !root.folioInstalled ? "Folio" : (root.folioEnabled ? "Folio · On" : "Folio · Off")
            tip: "Settings → Integrations"
            onClicked: root.openSettings()
            Rectangle {
              visible: root.folioInstalled
              width: Style.space(6)
              height: width
              radius: width / 2
              anchors.right: parent.right
              anchors.rightMargin: Style.space(6)
              anchors.top: parent.top
              anchors.topMargin: Style.space(5)
              color: root.folioEnabled ? root.cGreen : root.cFaint
            }
          }
          Btn {
            visible: root.tab === 0 && Model.canMountCount(root.shares) > 0
            label: "Mount all"
            spinning: root.busyAll && root.busyAllKind === "mount"
            icon: root.busyAll && root.busyAllKind === "mount" ? "󰦖" : ""
            enabled: !root.busyAll
            onClicked: root.mountAll(true)
          }
          Btn {
            visible: root.tab === 0 && root.mountedCount > 0
            label: "Unmount all"
            spinning: root.busyAll && root.busyAllKind === "unmount"
            icon: root.busyAll && root.busyAllKind === "unmount" ? "󰦖" : ""
            enabled: !root.busyAll
            onClicked: root.mountAll(false)
          }
          Btn {
            visible: root.tab === 1
            icon: "󰐕"
            label: "Add host"
            onClicked: root.openHostSheet(null)
          }
        }
        TextLine {
          visible: root.view === "list"
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter
          text: root.tab === 0
            ? (root.shares.length === 0 ? "Shares mount only when you turn them on" : "↑↓ select   Enter open   Space toggle   Esc close")
            : "↑↓ select   Enter terminal   Ctrl+Enter files   Esc close"
          color: root.cFaint
          font.pixelSize: root.fsCaption
        }

        // ======================================================= share sheet
        ColumnLayout {
          id: shareSheet
          visible: root.view === "share"
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: Style.space(12)
          readonly property bool saving: root.currentJob !== null && root.currentJob.kind === "save-share"
          readonly property var row: root.editingShareRow
          readonly property bool protocolReady: root.fType === "smb" ? !root.setupSmb : !root.setupSshfs
          property alias passInput: passField.input
          // Editing an SMB share and changing its host, share, user or domain means the
          // saved password (bound to the old target) will be dropped unless a new one is typed.
          readonly property bool targetChanged: {
            var row = root.editingShareRow
            if (root.editingShare === "" || !row || String(row.type || "") !== "smb" || root.fType !== "smb") return false
            return String(root.fHost).trim() !== String(row.host || "").trim()
                || String(root.fSmb).trim() !== String(row.share || "").trim()
                || String(root.fUser).trim() !== String(row.username || "").trim()
                || String(root.fDomain).trim() !== String(row.domain || "").trim()
          }
          readonly property bool savedPasswordUsable: row !== null && !!row.hasPassword && !targetChanged

          function syncFields() {
            nameField.text = root.fName
            remoteField.text = root.fRemote
            hostField.text = root.fHost
            smbField.text = root.fSmb
            mountField.text = root.fMount
            userField.text = root.fUser
            passField.text = ""
            domainField.text = root.fDomain
          }
          function focusFirst() {
            nameField.input.forceActiveFocus()
          }

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(10)
            IconBtn { icon: "󰁍"; tip: "Back (Esc)"; onClicked: root.closeSheet() }
            ColumnLayout {
              Layout.fillWidth: true
              spacing: Style.space(2)
              TextLine {
                Layout.fillWidth: true
                text: root.editingShare !== "" ? "Edit share" : "Add share"
                font.pixelSize: root.fsTitle
                font.weight: Font.Bold
              }
              TextLine {
                Layout.fillWidth: true
                text: (root.resolvedShareName() || "New share") + " · " + Model.protocolLabel(root.fType)
                color: root.cSub
                font.pixelSize: root.fsSmall
              }
            }
            Chip {
              visible: root.editingShare !== "" && shareSheet.row !== null
              readonly property string st: shareSheet.row ? String(shareSheet.row.state || "off") : "off"
              label: st === "mounted" ? "Mounted" : (st === "error" ? "Error" : (st === "waiting" ? "Needs setup" : "Off"))
              tone: st === "mounted" ? root.cGreenText : (st === "error" ? root.cRedText : (st === "waiting" ? root.cAmberText : root.cSub))
              tinted: st !== "off"
            }
          }

          Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: root.cBorder }

          Flickable {
            id: sheetFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            implicitHeight: Math.min(shareForm.implicitHeight, root.maxSheetHeight)
            Layout.preferredHeight: Math.max(1, Math.min(shareForm.implicitHeight, root.maxSheetHeight))
            Layout.minimumHeight: Math.min(shareForm.implicitHeight, Style.space(200))
            contentWidth: width
            contentHeight: shareForm.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Column {
              id: shareForm
              width: sheetFlick.width
              spacing: Style.space(12)

              Column {
                width: parent.width
                spacing: Style.space(6)
                TextLine { text: "Protocol"; color: root.cSub; font.pixelSize: root.fsSmall }
                Segmented {
                  width: parent.width
                  options: ["SSHFS", "SMB"]
                  icons: ["󰆍", "󰋊"]
                  current: root.fType === "smb" ? 1 : 0
                  onPicked: function(index) {
                    root.fType = index === 1 ? "smb" : "sshfs"
                    root.formError = ""
                    root.formErrorField = ""
                  }
                }
                TextLine {
                  visible: !shareSheet.protocolReady
                  width: parent.width
                  text: Model.protocolLabel(root.fType) + " support isn't installed yet. You can save now and finish setup from the Shares tab."
                  color: root.cAmberText
                  font.pixelSize: root.fsCaption
                  wrapMode: Text.WordWrap
                  elide: Text.ElideNone
                }
              }

              Field {
                id: nameField
                width: parent.width
                label: "Name"
                placeholder: root.fType === "sshfs" ? "Defaults to the host name" : "e.g. Studio NAS"
                error: root.formErrorField === "name" ? root.formError : ""
                onEdited: function(value) { root.fName = value }
              }

              // SSHFS: host picker + remote path
              Column {
                visible: root.fType === "sshfs"
                width: parent.width
                spacing: Style.space(6)
                TextLine { text: "SSH host"; color: root.cSub; font.pixelSize: root.fsSmall }
                SearchableDropdown {
                  id: shareHostPicker
                  visible: root.hosts.length > 0
                  width: parent.width
                  showLabel: false
                  placeholderText: "Search hosts"
                  emptyText: "No matching hosts"
                  triggerLabel: root.fAlias === "" ? "Pick a host" : ""
                  fontFamily: root.fontFamily
                  foreground: root.foreground
                  options: root.hostOptions
                  value: root.fAlias
                  onChanged: function(v) {
                    var prev = root.fAlias
                    root.fAlias = v
                    if (root.editingShare === "" && (root.fName === "" || root.fName === prev)) {
                      root.fName = v
                      nameField.text = v
                    }
                  }
                }
                TextLine {
                  visible: root.formErrorField === "alias" || root.hosts.length === 0
                  width: parent.width
                  text: root.formErrorField === "alias" ? root.formError : "Add a host first, then pick it here."
                  color: root.formErrorField === "alias" ? root.cRedText : root.cFaint
                  font.pixelSize: root.fsSmall
                  wrapMode: Text.WordWrap
                  elide: Text.ElideNone
                }
              }
              Field {
                id: remoteField
                visible: root.fType === "sshfs"
                width: parent.width
                label: "Remote path"
                placeholder: "."
                hint: "Folder on the host. A dot is your home folder there."
                onEdited: function(value) { root.fRemote = value }
              }

              // SMB: host + share
              Column {
                visible: root.fType === "smb"
                width: parent.width
                spacing: Style.space(6)
                RowLayout {
                  width: parent.width
                  spacing: Style.space(10)
                  Field {
                    id: hostField
                    Layout.fillWidth: true
                    label: "Host / Address"
                    placeholder: "nas.local"
                    onEdited: function(value) { root.fHost = value }
                  }
                  Field {
                    id: smbField
                    Layout.preferredWidth: Style.space(120)
                    label: "Share"
                    placeholder: "projects"
                    onEdited: function(value) { root.fSmb = value }
                  }
                }
                TextLine {
                  visible: root.formErrorField === "host"
                  width: parent.width
                  text: root.formError
                  color: root.cRedText
                  font.pixelSize: root.fsSmall
                }
              }

              Field {
                id: mountField
                width: parent.width
                label: "Mount folder"
                placeholder: "~/mnt/" + (root.resolvedShareName() || "<name>")
                hint: "Must be inside ~/mnt. Leave blank for ~/mnt/<name>."
                onEdited: function(value) { root.fMount = value }
              }

              // SMB auth
              Column {
                visible: root.fType === "smb"
                width: parent.width
                spacing: Style.space(6)
                Row {
                  spacing: Style.space(6)
                  TextLine { text: "User / Auth"; color: root.cSub; font.pixelSize: root.fsSmall }
                  TextLine { text: "optional"; color: root.cFaint; font.pixelSize: root.fsSmall }
                }
                RowLayout {
                  width: parent.width
                  spacing: Style.space(10)
                  Field {
                    id: userField
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    placeholder: "User"
                    onEdited: function(value) { root.fUser = value }
                  }
                  Field {
                    id: passField
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    password: true
                    revealed: root.fShowPassword
                    showEye: true
                    placeholder: shareSheet.savedPasswordUsable && !root.fClearPassword ? "Saved · unchanged" : "Password"
                    onEdited: function(value) { root.fPassword = value; if (value !== "") root.fClearPassword = false }
                    onEyeClicked: root.fShowPassword = !root.fShowPassword
                  }
                }
                TextLine {
                  width: parent.width
                  text: root.fClearPassword ? "The saved password will be removed when you save."
                        : (shareSheet.targetChanged && shareSheet.row !== null && !!shareSheet.row.hasPassword && root.fPassword === ""
                           ? "Host, share, user or domain changed: the saved password will be removed. Type it again to keep one."
                           : "Password saved only for this share (file mode 0600) and tied to its host, share, user and domain.")
                  color: root.fClearPassword || (shareSheet.targetChanged && root.fPassword === "") ? root.cAmberText : root.cFaint
                  font.pixelSize: root.fsCaption
                  wrapMode: Text.WordWrap
                  elide: Text.ElideNone
                }
                MenuAction {
                  visible: root.editingShare !== "" && shareSheet.savedPasswordUsable && root.fPassword === ""
                  label: root.fClearPassword ? "Keep saved password" : "Forget saved password"
                  onClicked: root.fClearPassword = !root.fClearPassword
                }
                MenuAction {
                  icon: root.fAdvanced ? "󰅀" : "󰅂"
                  label: "Advanced"
                  onClicked: root.fAdvanced = !root.fAdvanced
                }
                Field {
                  id: domainField
                  visible: root.fAdvanced
                  width: parent.width
                  label: "Domain"
                  labelNote: "optional"
                  placeholder: "WORKGROUP"
                  onEdited: function(value) { root.fDomain = value }
                }
              }

              Rectangle {
                width: parent.width
                height: Style.space(34)
                radius: 6
                color: root.cInput
                border.width: 1
                border.color: root.cBorder
                RowLayout {
                  anchors.fill: parent
                  anchors.leftMargin: Style.space(10)
                  anchors.rightMargin: Style.space(10)
                  spacing: Style.space(8)
                  Glyph { text: "󰌷"; color: root.cSub }
                  TextLine {
                    Layout.fillWidth: true
                    text: root.fType === "smb"
                      ? Model.smbPreview(root.fHost, root.fSmb, root.fUser, root.fDomain)
                      : Model.sshfsPreview(root.fAlias, root.fRemote, root.hosts)
                    color: root.cSub
                    font.pixelSize: root.fsSmall
                  }
                }
              }

              TextLine {
                visible: root.formError !== "" && root.formErrorField === ""
                width: parent.width
                text: root.formError
                color: root.cRedText
                font.pixelSize: root.fsSmall
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
              }
            }
          }

          Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: root.cBorder }

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)
            Btn {
              visible: root.editingShare !== ""
              kind: "danger"
              icon: "󰩹"
              label: root.confirmDelete ? "Confirm delete" : "Delete"
              tip: root.confirmDelete ? "Click again to delete " + root.editingShare : "Delete this share"
              onClicked: root.deleteFromSheet()
            }
            Item { Layout.fillWidth: true }
            Btn { label: "Cancel"; onClicked: root.closeSheet() }
            Btn {
              kind: "primary"
              label: "Save share"
              icon: shareSheet.saving ? "󰦖" : ""
              spinning: shareSheet.saving
              enabled: !shareSheet.saving
              onClicked: root.saveShare()
            }
          }
        }


        // ============================================ settings → integrations
        ColumnLayout {
          id: settingsSheet
          visible: root.view === "settings"
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: Style.space(12)

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(10)
            IconBtn { icon: "󰁍"; tip: "Back (Esc)"; onClicked: root.closeSheet() }
            ColumnLayout {
              Layout.fillWidth: true
              spacing: Style.space(2)
              TextLine {
                Layout.fillWidth: true
                text: "Settings"
                font.pixelSize: root.fsTitle
                font.weight: Font.Bold
              }
              TextLine {
                Layout.fillWidth: true
                text: "Integrations"
                color: root.cSub
                font.pixelSize: root.fsSmall
              }
            }
            TextLine {
              text: "Esc back"
              color: root.cFaint
              font.pixelSize: root.fsCaption
            }
          }

          Flickable {
            id: settingsFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.maximumHeight: root.maxSheetHeight
            contentWidth: width
            contentHeight: settingsCard.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Rectangle {
              id: settingsCard
              width: settingsFlick.width
              implicitHeight: settingsCol.implicitHeight + Style.space(28)
              radius: 8
              color: root.cCard
              border.width: 1
              border.color: root.cBorder

              ColumnLayout {
                id: settingsCol
                x: Style.space(14)
                y: Style.space(14)
                width: parent.width - Style.space(28)
                spacing: Style.space(12)

                TextLine {
                  text: "FILE MANAGER"
                  color: root.cFaint
                  font.pixelSize: root.fsCaption
                  font.weight: Font.DemiBold
                  font.letterSpacing: 0.8
                }

                // Folio not installed: one muted row, toggle disabled.
                RowLayout {
                  visible: !root.folioInstalled
                  Layout.fillWidth: true
                  spacing: Style.space(10)
                  opacity: 0.6
                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(3)
                    TextLine {
                      Layout.fillWidth: true
                      text: "Folio sidebar integration"
                      color: root.cSub
                      font.weight: Font.Medium
                    }
                    TextLine {
                      Layout.fillWidth: true
                      text: "Folio not installed — install Folio to browse remotes in its sidebar"
                      color: root.cFaint
                      font.pixelSize: root.fsSmall
                      wrapMode: Text.WordWrap
                    }
                  }
                  ToggleSwitch {
                    checked: false
                    interactive: false
                    enabled: false
                    cursorRing: false
                    trackHeight: Style.space(22)
                    foreground: root.foreground
                    accent: root.cGreen
                    Accessible.name: "Folio sidebar integration (Folio not installed)"
                  }
                }

                RowLayout {
                  visible: root.folioInstalled
                  Layout.fillWidth: true
                  spacing: Style.space(10)
                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(3)
                    TextLine {
                      Layout.fillWidth: true
                      text: "Folio sidebar integration"
                      font.weight: Font.Medium
                    }
                    TextLine {
                      Layout.fillWidth: true
                      text: "Show remotes in Folio's sidebar"
                      color: root.cSub
                      font.pixelSize: root.fsSmall
                    }
                  }
                  ToggleSwitch {
                    checked: root.folioEnabled
                    interactive: !root.folioBusy
                    enabled: !root.folioBusy
                    cursorRing: false
                    trackHeight: Style.space(22)
                    foreground: root.foreground
                    accent: root.cGreen
                    Accessible.name: "Folio sidebar integration"
                    onToggled: root.setFolioEnabled(!root.folioEnabled)
                  }
                }

                RowLayout {
                  visible: root.folioInstalled && root.folioEnabled
                  Layout.fillWidth: true
                  spacing: Style.space(6)
                  Rectangle {
                    implicitWidth: Style.space(7)
                    implicitHeight: Style.space(7)
                    radius: width / 2
                    color: root.folioInstalledOk ? root.cGreen : root.cAmber
                  }
                  TextLine {
                    text: root.folioInstalledOk ? "Installed" : "Needs attention"
                    color: root.folioInstalledOk ? root.cGreenText : root.cAmberText
                    font.pixelSize: root.fsSmall
                  }
                  TextLine {
                    Layout.fillWidth: true
                    text: root.folioPluginPath
                    color: root.cFaint
                    font.pixelSize: root.fsSmall
                  }
                }

                Rectangle {
                  visible: root.folioInstalled && root.folioEnabled
                  Layout.fillWidth: true
                  Layout.preferredHeight: 1
                  color: root.cBorder
                }

                RowLayout {
                  visible: root.folioInstalled && root.folioEnabled
                  Layout.fillWidth: true
                  spacing: Style.space(10)
                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(3)
                    TextLine {
                      Layout.fillWidth: true
                      text: "SMB shares in Folio"
                      font.weight: Font.Medium
                    }
                    TextLine {
                      Layout.fillWidth: true
                      text: "Remote Shares section · " + Model.plural(root.folioShareCount, "share")
                      color: root.cSub
                      font.pixelSize: root.fsSmall
                    }
                  }
                  ToggleSwitch {
                    checked: root.folioSharesEnabled
                    interactive: !root.folioBusy
                    enabled: !root.folioBusy
                    cursorRing: false
                    trackHeight: Style.space(22)
                    foreground: root.foreground
                    accent: root.cGreen
                    Accessible.name: "SMB shares in Folio"
                    onToggled: root.setFolioShares(!root.folioSharesEnabled)
                  }
                }

                ColumnLayout {
                  visible: root.folioInstalled && root.folioEnabled
                  Layout.fillWidth: true
                  spacing: Style.space(6)
                  TextLine {
                    Layout.fillWidth: true
                    text: "SSH hosts in Folio"
                    font.weight: Font.Medium
                  }
                  TextLine {
                    Layout.fillWidth: true
                    text: "SSH Hosts section · " + root.folioHostCount + " hosts in ~/.ssh/config"
                    color: root.cSub
                    font.pixelSize: root.fsSmall
                  }
                  Repeater {
                    model: [
                      { mode: "pinned-recent", label: "Pinned + Recent (max 8)", recommended: true },
                      { mode: "pinned", label: "Pinned only", recommended: false },
                      { mode: "all", label: "All hosts", recommended: false }
                    ]
                    delegate: Rectangle {
                      id: modeRow
                      required property var modelData
                      readonly property bool isOn: root.folioSshMode === modelData.mode
                      Layout.fillWidth: true
                      implicitHeight: Style.space(32)
                      radius: 6
                      color: modeRow.isOn ? root.cButton : (modeMouse.containsMouse ? root.alpha(root.cButton, 0.5) : "transparent")
                      border.width: 1
                      border.color: modeRow.isOn ? root.cBorderStrong : "transparent"
                      Accessible.role: Accessible.RadioButton
                      Accessible.name: modeRow.modelData.label
                      Accessible.checked: modeRow.isOn
                      RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Style.space(10)
                        anchors.rightMargin: Style.space(10)
                        spacing: Style.space(8)
                        Rectangle {
                          implicitWidth: Style.space(14)
                          implicitHeight: Style.space(14)
                          radius: width / 2
                          color: "transparent"
                          border.width: modeRow.isOn ? Style.space(4) : 1
                          border.color: modeRow.isOn ? root.cAccent : root.cBorderStrong
                        }
                        TextLine {
                          Layout.fillWidth: true
                          text: modeRow.modelData.label
                          font.pixelSize: root.fsSmall
                        }
                        Chip {
                          visible: !!modeRow.modelData.recommended
                          label: "Recommended"
                          tone: root.cAccent
                          tinted: true
                        }
                      }
                      MouseArea {
                        id: modeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.setFolioSshMode(modeRow.modelData.mode)
                      }
                    }
                  }
                }

                RowLayout {
                  visible: root.folioInstalled && root.folioEnabled
                  Layout.fillWidth: true
                  spacing: Style.space(10)
                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(3)
                    TextLine {
                      Layout.fillWidth: true
                      text: "Highlight same host across sections"
                      font.weight: Font.Medium
                    }
                    TextLine {
                      Layout.fillWidth: true
                      text: "Local SSH, SMB & Tailscale targets only · no DNS or network probes"
                      color: root.cSub
                      font.pixelSize: root.fsSmall
                      wrapMode: Text.WordWrap
                    }
                  }
                  ToggleSwitch {
                    checked: root.sameHostBadges
                    interactive: !root.folioBusy
                    enabled: !root.folioBusy
                    cursorRing: false
                    trackHeight: Style.space(22)
                    foreground: root.foreground
                    accent: root.cGreen
                    Accessible.name: "Highlight same host across sections"
                    onToggled: root.setSameHostBadges(!root.sameHostBadges)
                  }
                }

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(10)
                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(3)
                    TextLine {
                      Layout.fillWidth: true
                      text: "Show \"Last used\" badge & highlight"
                      font.weight: Font.Medium
                    }
                    TextLine {
                      Layout.fillWidth: true
                      text: "Perched pill badge + border on your most recently opened remote"
                      color: root.cSub
                      font.pixelSize: root.fsSmall
                      wrapMode: Text.WordWrap
                    }
                  }
                  ToggleSwitch {
                    checked: root.lastUsedHighlight
                    interactive: !root.folioBusy
                    enabled: !root.folioBusy
                    cursorRing: false
                    trackHeight: Style.space(22)
                    foreground: root.foreground
                    accent: root.cGreen
                    Accessible.name: "Show Last used badge and highlight"
                    onToggled: root.setLastUsedHighlight(!root.lastUsedHighlight)
                  }
                }

                TextLine {
                  visible: root.folioError !== ""
                  Layout.fillWidth: true
                  text: root.folioError
                  color: root.cRedText
                  font.pixelSize: root.fsSmall
                  wrapMode: Text.WordWrap
                }

                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(3)
                  TextLine {
                    visible: root.folioInstalled && root.folioEnabled
                    Layout.fillWidth: true
                    text: "Press F5 in Folio to reload immediately"
                    color: root.cFaint
                    font.pixelSize: root.fsCaption
                  }
                  TextLine {
                    visible: root.folioInstalled && root.folioEnabled
                    Layout.fillWidth: true
                    text: "Pin hosts with the star on each SSH host row"
                    color: root.cFaint
                    font.pixelSize: root.fsCaption
                  }
                  TextLine {
                    visible: !root.folioInstalled
                    Layout.fillWidth: true
                    text: "OmaRemote works the same without Folio"
                    color: root.cFaint
                    font.pixelSize: root.fsCaption
                  }
                }
              }
            }
          }
        }

        // ======================================================== host sheet
        ColumnLayout {
          id: hostSheet
          visible: root.view === "host"
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: Style.space(12)
          readonly property bool saving: root.currentJob !== null && root.currentJob.kind === "save-host"

          function syncFields() {
            aliasField.text = root.hAlias
            hostnameField.text = root.hHostname
            hostUserField.text = root.hUser
            identityField.text = root.hIdentity
          }
          function focusFirst() {
            if (root.editingHost !== "") hostnameField.input.forceActiveFocus()
            else aliasField.input.forceActiveFocus()
          }

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(10)
            IconBtn { icon: "󰁍"; tip: "Back (Esc)"; onClicked: root.closeSheet() }
            ColumnLayout {
              Layout.fillWidth: true
              spacing: Style.space(2)
              TextLine {
                Layout.fillWidth: true
                text: root.editingHost !== "" ? "Edit host" : "Add host"
                font.pixelSize: root.fsTitle
                font.weight: Font.Bold
              }
              TextLine {
                Layout.fillWidth: true
                text: (root.hAlias || "New host") + " · SSH"
                color: root.cSub
                font.pixelSize: root.fsSmall
              }
            }
            Chip { label: "Managed"; tone: root.cAccent; tinted: true }
          }

          Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: root.cBorder }

          Flickable {
            id: hostFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            implicitHeight: Math.min(hostForm.implicitHeight, root.maxSheetHeight)
            Layout.preferredHeight: Math.max(1, Math.min(hostForm.implicitHeight, root.maxSheetHeight))
            Layout.minimumHeight: Math.min(hostForm.implicitHeight, Style.space(200))
            contentWidth: width
            contentHeight: hostForm.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Column {
              id: hostForm
              width: hostFlick.width
              spacing: Style.space(12)
              Field {
                id: aliasField
                width: parent.width
                label: "Name"
                placeholder: "dev-box"
                hint: "The alias you type after ssh."
                onEdited: function(value) { root.hAlias = value }
              }
              Field {
                id: hostnameField
                width: parent.width
                label: "Hostname"
                placeholder: "192.0.2.12 or dev-box.local"
                onEdited: function(value) { root.hHostname = value }
              }
              Field {
                id: hostUserField
                width: parent.width
                label: "User"
                placeholder: "user"
                onEdited: function(value) { root.hUser = value }
              }
              Field {
                id: identityField
                width: parent.width
                label: "Identity file"
                placeholder: "~/.ssh/id_ed25519"
                onEdited: function(value) { root.hIdentity = value }
              }
              Item {
                implicitWidth: genRow.implicitWidth
                implicitHeight: genRow.implicitHeight
                Row {
                id: genRow
                spacing: Style.space(8)
                Rectangle {
                  width: Style.space(18)
                  height: width
                  radius: 4
                  anchors.verticalCenter: parent.verticalCenter
                  color: root.hGenerate ? root.cAccent : root.cInput
                  border.width: 1
                  border.color: root.hGenerate ? root.cAccent : root.cBorderStrong
                  Glyph { anchors.centerIn: parent; visible: root.hGenerate; text: "󰄬"; color: root.cOnAccent; font.pixelSize: root.fsSmall }
                  Accessible.role: Accessible.CheckBox
                  Accessible.name: "Generate new key"
                  Accessible.checked: root.hGenerate
                }
                TextLine { text: "Generate new key"; anchors.verticalCenter: parent.verticalCenter }
                }
                // Sibling of the Row (not a child) so it never feeds back into the Row's width.
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.hGenerate = !root.hGenerate
                }
              }
              TextLine {
                visible: root.hGenerate
                width: parent.width
                text: "Creates ~/.ssh/omaremote_" + (Model.slug(root.hAlias) || "<name>") + "_ed25519 if it doesn't exist."
                color: root.cFaint
                font.pixelSize: root.fsCaption
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
              }
              TextLine {
                visible: root.formError !== ""
                width: parent.width
                text: root.formError
                color: root.cRedText
                font.pixelSize: root.fsSmall
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
              }
            }
          }

          Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: root.cBorder }

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)
            Btn {
              visible: root.editingHost !== ""
              kind: "danger"
              icon: "󰩹"
              label: root.confirmDelete ? "Confirm remove" : "Remove"
              tip: root.confirmDelete ? "Click again to remove " + root.editingHost : "Remove this host from ~/.ssh/config"
              onClicked: root.deleteFromSheet()
            }
            Item { Layout.fillWidth: true }
            Btn { label: "Cancel"; onClicked: root.closeSheet() }
            Btn {
              kind: "primary"
              label: "Save host"
              icon: hostSheet.saving ? "󰦖" : ""
              spinning: hostSheet.saving
              enabled: !hostSheet.saving
              onClicked: root.saveHost()
            }
          }
        }
      }
    }
  }
}
