import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// Talks to chezmoi through bin/pantoufles. One snapshot process and one
// action process; an action always refreshes the snapshot when it ends, and
// only one action runs at a time so chezmoi's state lock never races itself.
Item {
  id: root

  property var settings: ({})
  property url pluginDir: Qt.resolvedUrl(".")
  readonly property string helper: String(pluginDir).replace(/^file:\/\//, "").replace(/\/$/, "") + "/bin/pantoufles"

  property bool loaded: false
  property bool installed: true
  property var files: []
  property int moreFiles: 0
  property var git: null
  property string sourceDir: ""
  property string backupDir: ""
  property string lastError: ""

  // Last action outcome for the status line: {ok, text}. Cleared after a while.
  property var lastResult: null
  property string runningAction: ""
  property string runningTarget: ""

  readonly property bool refreshing: snapshotProcess.running
  readonly property bool busy: actionProcess.running
  readonly property int count: files.length + moreFiles
  readonly property int gitDirty: git ? Number(git.total || (git.dirty ? git.dirty.length : 0)) : 0
  readonly property string gitOperation: git ? String(git.operation || "") : ""
  // What Apply all / Keep all mine will act on (the helper decides again).
  readonly property int applyCount: files.filter(function(f) { return f.kind !== "script" }).length + moreFiles
  readonly property int keepCount: files.filter(function(f) {
    return String(f.status || "").charAt(0) !== " " && f.kind !== "missing" && f.kind !== "script"
  }).length
  readonly property int ahead: git ? Number(git.ahead || 0) : 0
  readonly property int behind: git ? Number(git.behind || 0) : 0
  // Where Commit & push sends commits, as git resolves it (pushRemote,
  // pushDefault, push.default); the token binds the action to it.
  readonly property var push: git && git.push ? git.push : ({})
  readonly property bool canPush: String(push.token || "") !== ""
  readonly property int pushAhead: Number(push.ahead || 0)

  readonly property int refreshIntervalSec: intSetting("refreshIntervalSec", 120, 15, 3600)
  readonly property int maxDiffLines: intSetting("maxDiffLines", 400, 20, 5000)

  signal actionFinished(string verb, string target, bool ok, string message)

  function setting(name, fallback) {
    var value = settings ? settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function intSetting(name, fallback, min, max) {
    var n = parseInt(String(setting(name, fallback)), 10)
    if (!isFinite(n)) n = fallback
    return Math.max(min, Math.min(max, n))
  }

  function refresh() {
    if (snapshotProcess.running) { pendingRefresh = true; return }
    snapshotProcess.command = ["python3", "-I", helper, "snapshot", String(maxDiffLines)]
    snapshotProcess.running = true
  }
  property bool pendingRefresh: false

  function applySnapshot(raw) {
    var data
    try { data = JSON.parse(raw) } catch (e) { lastError = "Unreadable helper output"; return }  // i18n: ignore
    loaded = true
    installed = data.installed !== false
    if (!data.ok) { lastError = String(data.error || "chezmoi failed"); return }  // i18n: ignore
    lastError = ""
    files = data.files instanceof Array ? data.files : []
    moreFiles = Number(data.moreFiles || 0)
    git = data.git || null
    sourceDir = String(data.sourceDir || "")
    backupDir = String(data.backupDir || "")
  }

  // verb: apply | readd | forget | apply-all | readd-all | pull | commit-push
  function run(verb, target, extra, extra2) {
    if (actionProcess.running) return false
    runningAction = verb
    runningTarget = target || ""
    var cmd = ["python3", "-I", helper, verb]
    if (target !== undefined && target !== null) cmd.push(String(target))
    if (extra !== undefined && extra !== null) cmd.push(String(extra))
    if (extra2 !== undefined && extra2 !== null) cmd.push(String(extra2))
    actionProcess.command = cmd
    actionProcess.running = true
    return true
  }

  function finishAction(raw, exitCode) {
    var verb = runningAction, target = runningTarget
    var result = { ok: false, message: "" }
    try { result = JSON.parse(raw) } catch (e) { result = { ok: false, message: exitCode === 0 ? "" : "helper exited " + exitCode } }  // i18n: ignore
    runningAction = ""
    runningTarget = ""
    lastResult = { ok: result.ok === true, verb: verb, target: target, message: String(result.message || "") }
    resultTimer.restart()
    actionFinished(verb, target, result.ok === true, String(result.message || ""))
    refresh()
  }

  function openTerminal(appId, args) {
    Quickshell.execDetached(["omarchy-launch-tui", "--app-id=" + appId].concat(args))
  }

  // Interactive chezmoi commands get a real terminal. The helper checks the
  // path, supplies a merge tool when chezmoi's default (vimdiff) is missing,
  // keeps the terminal open on failure, and refreshes the panel at the end.
  function merge(path) { openTerminal("org.omarchy.pantoufles-merge", ["python3", "-I", helper, "term", "merge", String(path)]) }
  function editSource(path) { openTerminal("org.omarchy.pantoufles-edit", ["python3", "-I", helper, "term", "edit", String(path)]) }
  function openLazygit() { if (sourceDir !== "") openTerminal("org.omarchy.lazygit", ["lazygit", "-p", sourceDir]) }
  // The helper creates the backup tree privately (0700, no symlinks) before
  // opening it, instead of a plain mkdir -p with default permissions.
  function openBackups() { Quickshell.execDetached(["python3", "-I", helper, "open-backups"]) }

  Timer {
    interval: root.refreshIntervalSec * 1000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Timer {
    id: resultTimer
    interval: 6000
    onTriggered: root.lastResult = null
  }

  // Watchdogs: the helper enforces its own time budget (150 s for a
  // snapshot, at most 900 s for an action) and kills what it started; if it
  // still hasn't exited a minute later, stop it so the widget never stays
  // stuck refreshing or busy.
  Timer {
    interval: 210 * 1000
    running: snapshotProcess.running
    onTriggered: snapshotProcess.running = false
  }

  Timer {
    interval: 960 * 1000
    running: actionProcess.running
    onTriggered: actionProcess.running = false
  }

  Process {
    id: snapshotProcess
    stdout: StdioCollector { id: snapshotOut; waitForEnd: true }
    stderr: StdioCollector { id: snapshotErr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) root.applySnapshot(String(snapshotOut.text || ""))
      else root.lastError = String(snapshotErr.text || "").trim().split("\n").pop() || ("helper exited " + exitCode)  // i18n: ignore
      if (root.pendingRefresh) { root.pendingRefresh = false; Qt.callLater(root.refresh) }
    }
  }

  Process {
    id: actionProcess
    stdout: StdioCollector { id: actionOut; waitForEnd: true }
    stderr: StdioCollector { id: actionErr; waitForEnd: true }
    onExited: function(exitCode) { root.finishAction(String(actionOut.text || ""), exitCode) }
  }
}
