// SafeTextField.qml under qmltestrunner, with stand-ins for qs.Ui and
// Quickshell.Io (imports/): every native paste path must go through the
// bounded wl-paste read, and caller key handlers must keep working.
//
//   QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner -import tests/qml/imports -input tests/qml/tst_safe_text_field.qml
import QtQuick
import QtQuick.Controls
import QtTest
import Quickshell.Io
import "../.."
Item {
  width: 400; height: 100
  TextEdit { id: src; visible: false }
  SafeTextField {
    id: f; width: 300; height: 40; maximumLength: 10
    property int returns: 0
    property int edits: 0
    onTextEdited: edits++
    Keys.onPressed: function(e) { if (e.key === Qt.Key_Return) { returns++; e.accepted = true } }
  }
  TestCase {
    name: "SafeTextField"; when: windowShown
    function init() { f.text = ""; f.edits = 0; FakeClip.runs = 0; FakeClip.text = ""; FakeClip.exitCode = 0 }
    function test_ctrl_v_goes_through_wl_paste_not_qt() {
      src.text = "NATIVE"; src.selectAll(); src.copy()
      FakeClip.text = "abc\n"
      f.forceActiveFocus()
      keyClick(Qt.Key_V, Qt.ControlModifier)
      tryCompare(FakeClip, "runs", 1)
      tryCompare(f, "text", "abc")
      compare(FakeClip.lastCommand[5], "41")    // 10 chars * 4 bytes + 1
      verify(f.edits >= 1)
    }
    function test_shift_insert_and_selection_replace() {
      f.text = "hello"; f.forceActiveFocus(); f.select(1, 4)
      FakeClip.text = "XY"
      keyClick(Qt.Key_Insert, Qt.ShiftModifier)
      tryCompare(f, "text", "hXYo")
    }
    function test_over_cap_is_dropped_and_maxlength_holds() {
      f.forceActiveFocus()
      FakeClip.text = "a".repeat(41)
      keyClick(Qt.Key_V, Qt.ControlModifier)
      tryCompare(FakeClip, "runs", 1); wait(20)
      compare(f.text, "")
      FakeClip.text = "0123456789ABCDEF"
      keyClick(Qt.Key_V, Qt.ControlModifier)
      tryCompare(f, "text", "0123456789")
    }
    function test_failed_or_timed_out_read_inserts_nothing() {
      f.forceActiveFocus()
      FakeClip.text = "part"; FakeClip.exitCode = 124       // timeout
      keyClick(Qt.Key_V, Qt.ControlModifier)
      tryCompare(FakeClip, "runs", 1); wait(20)
      compare(f.text, "")
      FakeClip.exitCode = 0
      keyClick(Qt.Key_V, Qt.ControlModifier)
      tryCompare(f, "text", "part")
    }
    function test_upper_case_and_punctuation_survive() {
      f.maximumLength = 40; f.forceActiveFocus()
      FakeClip.text = "Fix: ABC @[\\]^_`{}~ xyz"
      keyClick(Qt.Key_V, Qt.ControlModifier)
      tryCompare(f, "text", "Fix: ABC @[\\]^_`{}~ xyz")
      f.maximumLength = 10
    }
    function test_middle_click_uses_primary() {
      FakeClip.text = "prim"
      mouseClick(f, 20, 20, Qt.MiddleButton)
      tryCompare(f, "text", "prim")
      verify(FakeClip.lastCommand[2].indexOf("--primary") >= 0)
    }
    function test_caller_keys_still_work_and_no_context_menu() {
      f.forceActiveFocus(); keyClick(Qt.Key_Return); compare(f.returns, 1)
      compare(f.ContextMenu.menu, null)
    }
  }
}
