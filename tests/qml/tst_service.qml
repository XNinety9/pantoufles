// Service.qml under qmltestrunner, with stand-ins for Quickshell (imports/):
// files an action resolved leave at once, and a Merge/Edit terminal is
// followed from the moment its window shows up until it closes.
//
//   QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner -import tests/qml/imports -input tests/qml/tst_service.qml
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../.."

Item {
  Service { id: cz }

  Component {
    id: windowComponent
    QtObject { property string appId: ""; property int activations: 0; function activate() { activations++ } }
  }

  TestCase {
    name: "Service"

    function snapshot(files) {
      FakeClip.text = JSON.stringify({ ok: true, files: files, git: null })
      var before = FakeClip.runs
      cz.refresh()
      tryVerify(function() { return FakeClip.runs > before && !cz.refreshing })
    }

    function init() {
      ToplevelManager.toplevels.values = []
      cz.terminal = null
      cz.terminalCheck = null
      cz.lastResult = null
      snapshot([{ path: ".a", status: "MM", kind: "modified" }, { path: ".b", status: " M", kind: "modified" }])
    }

    function test_a_successful_action_hides_its_file_until_confirmed() {
      FakeClip.text = JSON.stringify({ ok: true, message: "" })
      cz.run("apply", ".a")
      tryVerify(function() { return cz.files.length === 1 })
      compare(cz.files[0].path, ".b")
      compare(cz.lastResult.ok, true)
    }

    function test_undo_is_offered_until_the_next_action() {
      FakeClip.text = JSON.stringify({ ok: true, message: "", undo: "20261209-101010-000001" })
      cz.run("apply", ".a")
      tryCompare(cz, "undoToken", "20261209-101010-000001")
      compare(cz.undoVerb, "apply")
      compare(cz.files.length, 1)

      // The undo runs against that set, and the file is listed again.
      FakeClip.text = JSON.stringify({ ok: true, message: "" })
      verify(cz.undo())
      tryVerify(function() { return FakeClip.lastCommand[3] === "undo" })
      compare(FakeClip.lastCommand[4], "20261209-101010-000001")
      tryVerify(function() { return !cz.busy })
      compare(cz.undoToken, "")
      compare(Object.keys(cz.settled).length, 0)
      verify(!cz.undo())
    }

    function test_any_other_action_drops_the_undo() {
      FakeClip.text = JSON.stringify({ ok: true, message: "", undo: "20261209-101010-000002" })
      cz.run("apply", ".a")
      tryCompare(cz, "undoToken", "20261209-101010-000002")
      FakeClip.text = JSON.stringify({ ok: false, message: "nope" })
      cz.run("pull")
      compare(cz.undoToken, "")
      tryVerify(function() { return !cz.busy })
      compare(cz.undoToken, "")
    }

    function test_a_malformed_undo_token_is_ignored() {
      FakeClip.text = JSON.stringify({ ok: true, message: "", undo: "../../etc" })
      cz.run("apply", ".a")
      tryVerify(function() { return !cz.busy && cz.lastResult !== null })
      compare(cz.undoToken, "")
    }

    function test_merge_terminal_round_trip() {
      cz.merge(".a")
      verify(cz.terminal !== null)
      compare(cz.terminal.seen, false)
      var argv = Quickshell.detached[Quickshell.detached.length - 1]
      verify(argv.indexOf("--app-id=org.omarchy.pantoufles-merge") !== -1)

      var w = windowComponent.createObject(null, { appId: "org.omarchy.pantoufles-merge" })
      ToplevelManager.toplevels.values = [w]
      tryVerify(function() { return cz.terminal.seen })
      cz.showTerminal()
      compare(w.activations, 1)

      // Closed with the file still differing.
      FakeClip.text = JSON.stringify({ ok: true, files: [{ path: ".a", status: "MM", kind: "modified" }], git: null })
      ToplevelManager.toplevels.values = []
      tryCompare(cz, "terminal", null)
      tryVerify(function() { return cz.lastResult !== null && cz.lastResult.verb === "term-merge" })
      compare(cz.lastResult.target, ".a")
      compare(cz.lastResult.info, true)
    }

    function test_merged_file_is_reported_done() {
      cz.editSource(".b")
      ToplevelManager.toplevels.values = [windowComponent.createObject(null, { appId: "org.omarchy.pantoufles-edit" })]
      tryVerify(function() { return cz.terminal.seen })
      FakeClip.text = JSON.stringify({ ok: true, files: [], git: null })
      ToplevelManager.toplevels.values = []
      tryVerify(function() { return cz.lastResult !== null && cz.lastResult.verb === "term-edit" })
      compare(cz.lastResult.info, false)
    }

    function test_other_windows_do_not_count() {
      cz.merge(".a")
      ToplevelManager.toplevels.values = [windowComponent.createObject(null, { appId: "org.omarchy.lazygit" })]
      wait(20)
      compare(cz.terminal.seen, false)
      ToplevelManager.toplevels.values = []
      wait(20)
      verify(cz.terminal !== null)
    }
  }
}
