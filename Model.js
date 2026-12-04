.pragma library

// Pure helpers for the chezmoi panel; tests/model.test.mjs loads this file.

function splitPath(path) {
  var p = String(path || "")
  var i = p.lastIndexOf("/")
  return i < 0 ? { dir: "", name: p } : { dir: p.substring(0, i + 1), name: p.substring(i + 1) }
}

// Shorten the directory part: ~/.config/hypr/ stays readable, deep paths
// keep their first and last folders.
function shortDir(dir, max) {
  var d = String(dir || "")
  var limit = max || 42
  if (d.length <= limit) return d
  var parts = d.replace(/\/$/, "").split("/")
  if (parts.length <= 2) return d.substring(0, limit - 1) + "…"
  return parts[0] + "/…/" + parts[parts.length - 1] + "/"
}

function statusGlyph(kind) {
  if (kind === "missing") return "󰐕"   // in chezmoi, not here
  if (kind === "removed") return "󰍴"   // chezmoi would delete it
  if (kind === "script") return "󰜎"
  return "󰏫"                            // modified
}

// Which per-file actions make sense, in display order.
function actionsFor(file) {
  if (!file) return []
  var kind = file.kind
  if (kind === "script") return []
  if (kind === "missing") return ["apply", "forget", "edit"]
  if (kind === "removed") return ["apply"]
  var list = []
  // Keep mine only when this machine's copy changed (status column 1):
  // otherwise the difference comes from chezmoi and re-add would undo it.
  if (!file.template && String(file.status || "").charAt(0) !== " ") list.push("readd")
  list.push("apply", "merge", "edit")
  return list
}

function canDo(file, verb) {
  return actionsFor(file).indexOf(verb) !== -1
}

// Keep the cursor on the same file across refreshes when it still exists;
// otherwise stay at the same position so the next file slides under it.
function nextCursor(files, previousPath, previousIndex) {
  var list = files || []
  if (list.length === 0) return -1
  for (var i = 0; i < list.length; i++) if (list[i].path === previousPath) return i
  return Math.max(0, Math.min(list.length - 1, previousIndex))
}

// "#rrggbb" for key (or its alias) from a theme colors.toml, or "".
function themeColor(raw, keys) {
  var lines = String(raw || "").split("\n")
  var found = {}
  for (var i = 0; i < lines.length; i++) {
    var m = lines[i].match(/^\s*([A-Za-z0-9_-]+)\s*=\s*["']?(#[0-9A-Fa-f]{6})/)
    if (m) found[m[1]] = m[2]
  }
  for (var k = 0; k < keys.length; k++) if (found[keys[k]]) return found[keys[k]]
  return ""
}
