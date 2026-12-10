import QtQml
QtObject {
  id: p
  property var command: []
  property bool running: false
  property var stdout: null
  property var stderr: null
  signal exited(int exitCode, int exitStatus)
  onRunningChanged: if (running) Qt.callLater(function() {
    FakeClip.lastCommand = p.command; FakeClip.runs++
    p.stdout.text = FakeClip.text; p.running = false; p.exited(FakeClip.exitCode, 0)
  })
}
