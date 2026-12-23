.pragma library

// OmaRemote 0.2.0 view model helpers (pure functions, no QML state).

function list(value) {
  return value instanceof Array ? value : []
}

function countWhere(items, test) {
  var source = list(items)
  var count = 0
  for (var i = 0; i < source.length; i++) {
    if (source[i] && test(source[i])) count++
  }
  return count
}

function mountedCount(shares) {
  return countWhere(shares, function(s) { return !!s.mounted })
}

function errorCount(shares) {
  return countWhere(shares, function(s) { return s.state === "error" })
}

function waitingCount(shares) {
  return countWhere(shares, function(s) { return s.state === "waiting" })
}

function canMountCount(shares) {
  return countWhere(shares, function(s) { return !s.mounted && s.ready !== false })
}

function plural(n, one, many) {
  return n + " " + (n === 1 ? one : (many || one + "s"))
}

// "2 mounted · 1 error" (footer) — empty string when nothing to say.
function footerStatus(shares) {
  var mounted = mountedCount(shares)
  var errors = errorCount(shares)
  var parts = []
  if (mounted > 0 || errors === 0) parts.push(mounted + " mounted")
  if (errors > 0) parts.push(plural(errors, "error"))
  return parts.join(" · ")
}

// Bar pill: attention > busy > active > idle.
function pillState(shares, busy) {
  if (errorCount(shares) > 0) return "attention"
  if (busy) return "busy"
  if (mountedCount(shares) > 0) return "active"
  return "idle"
}

function pillTooltip(state, shares, hosts, busyText) {
  if (state === "attention") {
    var e = errorCount(shares)
    return "OmaRemote · " + plural(e, "share") + (e === 1 ? " needs" : " need") + " attention"
  }
  if (state === "busy") return "OmaRemote · " + (busyText || "Working…")
  if (state === "active") return "OmaRemote · " + mountedCount(shares) + " mounted"
  var h = list(hosts).length
  return h > 0 ? "OmaRemote · " + plural(h, "SSH host") : "OmaRemote"
}

function protocolLabel(type) {
  return type === "smb" ? "SMB" : "SSHFS"
}

function shareSource(share) {
  if (!share) return ""
  if (share.type === "smb") {
    var user = String(share.username || "")
    var host = String(share.host || "")
    var name = String(share.share || "")
    return "//" + (user ? user + "@" : "") + host + "/" + name
  }
  if (share.type === "sshfs")
    return String(share.sshAlias || "") + ":" + String(share.remotePath || ".")
  return String(share.source || "")
}

// Live URI preview for the share sheet.
function smbPreview(host, share, user, domain) {
  var h = String(host || "").trim()
  var s = String(share || "").trim()
  var u = String(user || "").trim()
  var d = String(domain || "").trim()
  if (h === "" && s === "") return "smb://host/share"
  var auth = u ? ((d ? d + ";" : "") + u + "@") : ""
  return "smb://" + auth + (h || "host") + "/" + (s || "share")
}

function sshfsPreview(alias, remote, hosts) {
  var a = String(alias || "").trim()
  var r = String(remote || "").trim() || "."
  if (a === "") return "sshfs  <host>:" + r
  var src = list(hosts)
  for (var i = 0; i < src.length; i++) {
    if (src[i] && src[i].alias === a) {
      var target = (src[i].user ? src[i].user + "@" : "") + (src[i].hostname || a)
      return "sshfs  " + target + ":" + r
    }
  }
  return "sshfs  " + a + ":" + r
}

function hostTarget(host) {
  if (!host) return ""
  if (host.details) return String(host.details)
  var target = String(host.hostname || host.alias || "")
  if (host.user) target = host.user + "@" + target
  return target
}

function setupFor(setup, protocol) {
  var source = list(setup)
  for (var i = 0; i < source.length; i++) {
    if (source[i] && source[i].protocol === protocol) return source[i]
  }
  return null
}

function compactPath(path, home) {
  var p = String(path || "").trim()
  var h = String(home || "")
  if (p === "") return ""
  if (h && p.indexOf(h + "/") === 0) return "~" + p.slice(h.length)
  if (h && p === h) return "~"
  return p
}

function slug(name) {
  return String(name || "").trim().toLowerCase().replace(/[^a-z0-9._-]+/g, "-").replace(/^-+|-+$/g, "")
}

function fuzzyScore(text, query) {
  var haystack = String(text || "").toLowerCase()
  var needle = String(query || "").trim().toLowerCase()
  if (needle === "") return 0
  var direct = haystack.indexOf(needle)
  if (direct !== -1) return 1000 - direct
  var score = 0
  var position = -1
  var previous = -2
  for (var i = 0; i < needle.length; i++) {
    position = haystack.indexOf(needle.charAt(i), position + 1)
    if (position === -1) return -1
    score += position === previous + 1 ? 12 : 3
    score -= Math.min(position, 30) * 0.05
    previous = position
  }
  return score
}

function hostSearchText(host) {
  if (!host) return ""
  if (host.searchText) return String(host.searchText)
  return [host.alias, host.hostname, host.user, host.details, host.identityFile]
    .map(function(part) { return String(part || "") })
    .join(" ")
}

function filterHosts(hosts, query) {
  var source = list(hosts)
  var terms = String(query || "").trim().toLowerCase().split(/\s+/).filter(function(term) {
    return term !== ""
  })
  if (terms.length === 0) return source
  var matches = []
  for (var i = 0; i < source.length; i++) {
    var host = source[i]
    var text = hostSearchText(host)
    var score = 0
    var matched = true
    for (var j = 0; j < terms.length; j++) {
      var termScore = fuzzyScore(text, terms[j])
      if (termScore < 0) { matched = false; break }
      score += termScore
    }
    if (matched) matches.push({ host: host, score: score, index: i })
  }
  matches.sort(function(a, b) {
    if (a.score !== b.score) return b.score - a.score
    return a.index - b.index
  })
  return matches.map(function(match) { return match.host })
}
