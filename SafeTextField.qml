import QtQuick
import QtQuick.Controls
import Quickshell.Io
import qs.Ui as Ui
import "Paste.js" as Paste

// qs.Ui's TextField with a bounded paste. Qt's own paste reads the whole
// clipboard on the UI thread before maximumLength applies, so a huge or slow
// offer could stall the shell. Every way Qt pastes (Ctrl+V, Shift+Insert, the
// Paste key, middle click, the context menu) goes instead through wl-paste in
// a child process, capped in time and bytes (Paste.js); an offer over the cap
// is dropped whole rather than cut.
Ui.TextField {
  id: field

  // Its Paste entry would read the clipboard the native way.
  ContextMenu.menu: null

  // Runs before TextInput's own key handling, alongside any Keys handler the
  // caller adds.
  Keys.onPressed: function(event) {
    if (event.matches(StandardKey.Paste)) {
      event.accepted = true
      field.boundedPaste(false)
    }
  }

  function boundedPaste(primary) {
    if (field.readOnly || pasteProcess.running) return
    pasteProcess.command = Paste.command(Paste.byteLimit(field.maximumLength), primary)
    pasteProcess.running = true
  }

  function insertPasted(text) {
    if (text === null || text === "") return
    if (field.selectedText.length > 0) field.remove(field.selectionStart, field.selectionEnd)
    field.insert(field.cursorPosition, text)
  }

  // Middle click pastes the primary selection natively: take it over.
  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.MiddleButton
    onPressed: function(mouse) {
      field.forceActiveFocus()
      field.cursorPosition = field.positionAt(mouse.x, mouse.y)
      field.boundedPaste(true)
    }
  }

  Process {
    id: pasteProcess
    running: false
    stdout: StdioCollector { id: pasteOut; waitForEnd: true }
    // Only a clean exit: a failed or timed-out read leaves a prefix.
    onExited: function(exitCode, exitStatus) {
      field.insertPasted(Paste.accept(exitCode, exitStatus, pasteOut.text, Paste.byteLimit(field.maximumLength)))
    }
  }
}
