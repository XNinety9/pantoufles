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

// Paths a successful action resolved. The panel hides them at once and the
// next snapshot confirms it, so a review never waits on chezmoi status.
// Mirrors what the helper acts on: scripts are never applied, and re-add
// leaves files changed only in chezmoi, and templates, as they are.
function settledBy(verb, target, files) {
  var list = files || []
  if (verb === "apply" || verb === "readd" || verb === "forget") return target ? [String(target)] : []
  var out = []
  for (var i = 0; i < list.length; i++) {
    var f = list[i]
    if (f.kind === "script") continue
    if (verb === "apply-all") out.push(f.path)
    else if (verb === "readd-all" && String(f.status || "").charAt(0) !== " " && f.kind !== "missing" && !f.template) out.push(f.path)
  }
  return out
}

// settled maps path -> the generation it was marked at; a snapshot started
// at a later generation has seen the action's result.
function withoutSettled(files, settled) {
  var list = files || []
  var s = settled || {}
  return list.filter(function(f) { return !Object.prototype.hasOwnProperty.call(s, f.path) })
}

// {settled, back}: the marks a snapshot of generation `gen` supersedes are
// dropped, and `back` lists the dropped paths it still shows as differing.
function confirmSettled(settled, gen, files) {
  var keep = {}, back = []
  var present = {}
  var list = files || []
  for (var i = 0; i < list.length; i++) present[list[i].path] = true
  for (var p in settled) {
    if (!Object.prototype.hasOwnProperty.call(settled, p)) continue
    if (settled[p] >= gen) keep[p] = settled[p]
    else if (present[p]) back.push(p)
  }
  return { settled: keep, back: back }
}

// The stages each action reports (bin/pantoufles, `@progress` lines on
// stderr), in order. "undo" can follow a pull that conflicted.
var STAGES = {
  "apply": ["backup", "apply"],
  "readd": ["backup", "readd"],
  "forget": ["backup", "forget"],
  "apply-all": ["check", "backup", "apply"],
  "readd-all": ["check", "backup", "readd"],
  "pull": ["pull"],
  "commit-push": ["check", "commit", "contact", "push"],
  "undo": ["check", "backup", "restore"]
}

function stagesFor(verb) {
  return Object.prototype.hasOwnProperty.call(STAGES, verb) ? STAGES[verb] : []
}

// {stage, n} from one stderr line of the running `verb`, or null: anything
// that isn't a well-formed progress line for a stage that verb has.
function parseProgress(line, verb) {
  var s = String(line || "")
  var prefix = "@progress "
  if (s.length > 200 || s.indexOf(prefix) !== 0) return null
  var data
  try { data = JSON.parse(s.substring(prefix.length)) } catch (e) { return null }
  if (!data || typeof data !== "object") return null
  var stage = data.stage
  var known = stagesFor(verb).indexOf(stage) !== -1 || (verb === "pull" && stage === "undo")
  if (typeof stage !== "string" || !known) return null
  var n = data.n
  if (n !== undefined && !(typeof n === "number" && n === Math.floor(n) && n >= 0 && n <= 1000000)) return null
  return { stage: stage, n: n === undefined ? -1 : n }
}

// Text for a notification body. Omarchy's daemon reads markup there and
// decodes entities up to three times before putting back the tags it allows
// (bold, links…), so escaping would be undone: no character that can start
// a tag or an entity is left at all. A git error can carry a remote's text.
function notificationText(text) {
  return String(text === undefined || text === null ? "" : text)
    .replace(/&/g, "＆").replace(/</g, "‹").replace(/>/g, "›")
}

// The files a bulk action acts on, as the helper picks them: Apply all
// leaves scripts out; Keep all mine takes only files changed here, and
// re-add leaves templates as they are.
function bulkTargets(verb, files) {
  var list = files || []
  return list.filter(function(f) {
    if (f.kind === "script") return false
    if (verb === "apply-all") return true
    if (verb === "readd-all") return String(f.status || "").charAt(0) !== " " && f.kind !== "missing" && !f.template
    return false
  })
}

// The list a confirmation shows: up to `max` paths, then how many more.
function confirmList(paths, extra, max) {
  var limit = max || 8
  var shown = (paths || []).slice(0, limit)
  return { lines: shown, more: Math.max(0, (paths || []).length - shown.length) + Math.max(0, extra || 0) }
}

// What the file list shows: the files whose path contains `query` (any
// case), and, when there are enough of them in several folders, grouped by
// folder (folders in order of first appearance, files keeping their order).
function arrange(files, query, minToGroup) {
  var q = String(query || "").toLowerCase()
  var list = (files || []).filter(function(f) { return q === "" || String(f.path).toLowerCase().indexOf(q) !== -1 })
  var order = [], groups = {}
  for (var i = 0; i < list.length; i++) {
    var dir = splitPath(list[i].path).dir
    if (!Object.prototype.hasOwnProperty.call(groups, dir)) { groups[dir] = []; order.push(dir) }
    groups[dir].push(list[i])
  }
  var grouped = list.length >= (minToGroup || 6) && order.length >= 2
  if (!grouped) return { files: list, grouped: false, counts: {} }
  var out = [], counts = {}
  for (var g = 0; g < order.length; g++) {
    counts[order[g]] = groups[order[g]].length
    out = out.concat(groups[order[g]])
  }
  return { files: out, grouped: true, counts: counts }
}
