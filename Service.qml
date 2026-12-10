import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import "Model.js" as Model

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
  // What chezmoi status said, and what the panel shows: files an action just
  // resolved leave at once, before the snapshot that confirms it.
  property var allFiles: []
  property var settled: ({})
  readonly property var files: Model.withoutSettled(allFiles, settled)
  property int moreFiles: 0
  property var git: null
  property string sourceDir: ""
  property string backupDir: ""
  property string lastError: ""

  // Last action outcome for the status line: {ok, text}. Cleared after a while.
  property var lastResult: null
  property string runningAction: ""
  property string runningTarget: ""
  // The stage the running action reported (Model.STAGES) and its count
  // (files backed up or committed), or ""/-1 before it reports one.
  property string runningStage: ""
  property int runningStageCount: -1
  // The backup set the last action can be undone from (bin/pantoufles
  // `undo`), and what that action was. Only until the next action.
  property string undoToken: ""
  property string undoVerb: ""
  property string undoTarget: ""
  // Seconds the running action has taken, for the status bar.
  property int elapsed: 0
  property double startedAt: 0
  // Bumped when an action ends and when a snapshot starts: a snapshot
  // confirms the settled marks made before it started, not after.
  property int generation: 0
  property int snapshotGeneration: 0

  readonly property bool refreshing: snapshotProcess.running
  readonly property bool busy: actionProcess.running
  readonly property int count: files.length + moreFiles
  readonly property int gitDirty: git ? Number(git.total || (git.dirty ? git.dirty.length : 0)) : 0
  readonly property string gitOperation: git ? String(git.operation || "") : ""
  // What Apply all / Keep all mine will act on (the helper decides again).
  readonly property int applyCount: Model.bulkTargets("apply-all", files).length + moreFiles
  readonly property int keepCount: Model.bulkTargets("readd-all", files).length
  readonly property int ahead: git ? Number(git.ahead || 0) : 0
  readonly property int behind: git ? Number(git.behind || 0) : 0
  // Where Commit & push sends commits, as git resolves it (pushRemote,
  // pushDefault, push.default); the token binds the action to it.
  readonly property var push: git && git.push ? git.push : ({})
  readonly property bool canPush: String(push.token || "") !== ""
  readonly property int pushAhead: Number(push.ahead || 0)

  readonly property int refreshIntervalSec: intSetting("refreshIntervalSec", 120, 15, 3600)
  readonly property int maxDiffLines: intSetting("maxDiffLines", 400, 20, 5000)

  // When the last snapshot came in (ms since epoch), 0 before the first.
  property double lastUpdated: 0

  // A Merge or Edit terminal the panel opened: {verb, path, appId, seen}.
  // It is found among the open windows by its app id; once it has been seen
  // and is gone, the panel refreshes and says how it went.
  property var terminal: null
  property var terminalCheck: null
  readonly property string terminalAppId: terminal ? terminal.appId : ""
  readonly property int terminalWindows: countWindows(terminalAppId, ToplevelManager.toplevels.values)
  // Later, not inside the change: checkTerminal() changes what this counts.
  onTerminalWindowsChanged: Qt.callLater(checkTerminal)

  signal actionFinished(string verb, string target, bool ok, string message)
  // Something asked for an action while another one runs.
  signal refused()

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
    snapshotGeneration = ++generation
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
    lastUpdated = Date.now()
    var fresh = data.files instanceof Array ? data.files : []
    var checked = Model.confirmSettled(settled, snapshotGeneration, fresh)
    settled = checked.settled
    allFiles = fresh
    // An action said it worked but chezmoi still shows the file: say so
    // rather than let it reappear silently.
    if (checked.back.length > 0 && !busy) {
      lastResult = { ok: false, verb: "", target: checked.back[0], message: "", back: checked.back.length }
      resultTimer.stop()
    }
    // Back from a Merge/Edit terminal: did the file come back in line?
    if (terminalCheck && snapshotGeneration > terminalCheck.gen) {
      var t = terminalCheck
      terminalCheck = null
      var present = fresh.some(function(f) { return f.path === t.path })
      if (!busy) {
        lastResult = { ok: true, verb: "term-" + t.verb, target: t.path, message: "", info: present }
        resultTimer.restart()
      }
    }
    moreFiles = Number(data.moreFiles || 0)
    git = data.git || null
    sourceDir = String(data.sourceDir || "")
    backupDir = String(data.backupDir || "")
  }

  // verb: apply | readd | forget | apply-all | readd-all | pull | commit-push
  function run(verb, target, extra, extra2) {
    if (actionProcess.running) { refused(); return false }
    lastResult = null
    resultTimer.stop()
    undoToken = ""
    startedAt = Date.now()
    elapsed = 0
    runningAction = verb
    runningStage = ""
    runningStageCount = -1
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
    runningStage = ""
    runningStageCount = -1
    var ok = result.ok === true
    var token = ok && typeof result.undo === "string" && /^\d{8}-\d{6}-\d{6}$/.test(result.undo) ? result.undo : ""
    undoToken = token
    undoVerb = token !== "" ? verb : ""
    undoTarget = token !== "" ? target : ""
    // The files an undo put back are back in the list: forget what earlier
    // actions marked as resolved.
    if (verb === "undo" && ok) settled = ({})
    else if (ok) {
      var marks = Object.assign({}, settled)
      var paths = Model.settledBy(verb, target, allFiles)
      generation++
      for (var i = 0; i < paths.length; i++) marks[paths[i]] = generation
      settled = marks
    }
    lastResult = { ok: ok, verb: verb, target: target, message: String(result.message || "") }
    // Successes fade; a failure stays until dismissed or the next action.
    if (ok) resultTimer.restart()
    else resultTimer.stop()
    actionFinished(verb, target, result.ok === true, String(result.message || ""))
    refresh()
  }

  function dismissResult() { resultTimer.stop(); lastResult = null }

  function undo() {
    if (undoToken === "") return false
    return run("undo", undoToken)
  }

  function openTerminal(appId, args) {
    Quickshell.execDetached(["omarchy-launch-tui", "--app-id=" + appId].concat(args))
  }

  // Interactive chezmoi commands get a real terminal. The helper checks the
  // path, supplies a merge tool when chezmoi's default (vimdiff) is missing,
  // keeps the terminal open on failure, and refreshes the panel at the end.
  function countWindows(appId, list) {
    if (appId === "") return 0
    var n = 0
    for (var i = 0; i < list.length; i++) if (list[i] && list[i].appId === appId) n++
    return n
  }

  function trackTerminal(verb, path, appId) {
    terminal = { verb: verb, path: String(path), appId: appId, seen: countWindows(appId, ToplevelManager.toplevels.values) > 0 }
    terminalGrace.restart()
  }

  function checkTerminal() {
    if (!terminal) return
    if (terminalWindows > 0) {
      if (!terminal.seen) terminal = Object.assign({}, terminal, { seen: true })
      return
    }
    if (!terminal.seen) return
    var t = terminal
    terminal = null
    terminalCheck = { verb: t.verb, path: t.path, gen: generation }
    refresh()
  }

  // Brings the Merge/Edit terminal back to the front.
  function showTerminal() {
    if (!terminal) return
    var list = ToplevelManager.toplevels.values
    for (var i = 0; i < list.length; i++) if (list[i] && list[i].appId === terminal.appId) { list[i].activate(); return }
  }

  function merge(path) { trackTerminal("merge", path, "org.omarchy.pantoufles-merge"); openTerminal("org.omarchy.pantoufles-merge", ["python3", "-I", helper, "term", "merge", String(path)]) }
  function editSource(path) { trackTerminal("edit", path, "org.omarchy.pantoufles-edit"); openTerminal("org.omarchy.pantoufles-edit", ["python3", "-I", helper, "term", "edit", String(path)]) }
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
    interval: 1000
    repeat: true
    running: actionProcess.running
    onTriggered: root.elapsed = Math.round((Date.now() - root.startedAt) / 1000)
  }

  // A terminal that never showed up (the launch failed) stops being waited for.
  Timer {
    id: terminalGrace
    interval: 20000
    onTriggered: if (root.terminal && !root.terminal.seen) root.terminal = null
  }

  // A success fades; one that can be undone stays longer, so its Undo
  // button can be reached (the u key works until the next action anyway).
  Timer {
    id: resultTimer
    interval: root.undoToken !== "" ? 20000 : 6000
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
    // Progress lines as they come; anything else the helper writes to
    // stderr is dropped (its result and errors come on stdout).
    stderr: SplitParser {
      onRead: function(line) {
        var p = Model.parseProgress(line, root.runningAction)
        if (!p) return
        root.runningStage = p.stage
        root.runningStageCount = p.n
      }
    }
    onExited: function(exitCode) { root.finishAction(String(actionOut.text || ""), exitCode) }
  }
}
