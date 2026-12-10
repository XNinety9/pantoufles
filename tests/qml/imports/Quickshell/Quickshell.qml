pragma Singleton
import QtQml
QtObject {
  property var detached: []
  function execDetached(argv) { detached = detached.concat([argv]) }
}
