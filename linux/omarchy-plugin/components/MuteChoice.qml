import QtQuick
import QtQuick.Layouts
import ".."
import "."

// How long to mute for. Takes the keyboard when it opens.
RowLayout {
    id: root
    property string rule: "all"
    signal closed()
    spacing: Theme.sp(6)
    onVisibleChanged: if (visible) first.forceActiveFocus()

    Action { id: first; text: "Mute for 30 minutes"; onClicked: { Store.mute(root.rule, 1800); root.closed() } }
    Action { text: "Mute for 2 hours"; onClicked: { Store.mute(root.rule, 7200); root.closed() } }
    Action { text: "Cancel"; onClicked: root.closed() }
}
