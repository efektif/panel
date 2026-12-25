import QtQuick
import QtQuick.Layouts
import qs.Ui
import "."

// The whole row flips it.
ListRow {
    id: root
    property string label: ""
    property string detail: ""
    property bool checked: false
    signal toggled()

    name: label
    implicitHeight: Math.max(Theme.rowHeight, words.implicitHeight + Theme.sp(10))
    activeFocusOnTab: true
    current: activeFocus
    onClicked: toggled()
    Keys.onSpacePressed: toggled()
    Keys.onReturnPressed: toggled()
    Accessible.role: Accessible.CheckBox
    Accessible.checkable: true
    Accessible.checked: checked

    RowLayout {
        anchors.fill: parent
        spacing: Theme.sp(10)
        ColumnLayout {
            id: words
            Layout.fillWidth: true
            spacing: 0
            Label { text: root.label; Layout.fillWidth: true }
            Label { visible: text !== ""; dim: true; text: root.detail; font.pixelSize: Theme.font.bodySmall; wrapMode: Text.Wrap; Layout.fillWidth: true }
        }
        ToggleSwitch { checked: root.checked; interactive: false; foreground: Theme.fg }
    }
}
