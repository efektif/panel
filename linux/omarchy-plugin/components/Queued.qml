import QtQuick
import ".."
import "."

// Said of a new task or note only while the server cannot be reached.
Label {
    property var record: null
    visible: !!record && !!record._capture && !Store.online
    dim: true
    font.pixelSize: Theme.font.bodySmall
    text: Store.keptHere
}
