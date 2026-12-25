import QtQuick
import QtQuick.Layouts
import "."

// A quiet bar until the value passes its limit, which then says so in words too.
ColumnLayout {
    id: root
    property string label: ""
    property real value: 0
    property string detail: ""
    property real limit: 90
    readonly property bool over: value >= limit
    spacing: Theme.sp(4)

    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.sp(8)
        Label { text: root.label; Layout.fillWidth: true }
        Label { dim: true; text: root.detail; visible: text !== ""; font.pixelSize: Theme.font.bodySmall }
        Label {
            text: (root.over ? "High " : "") + Math.round(root.value) + "%"
            color: root.over ? Theme.alert : Theme.fg
            font.bold: root.over
            horizontalAlignment: Text.AlignRight
            Layout.minimumWidth: Theme.sp(34)
        }
    }
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: Theme.sp(4)
        radius: height / 2
        color: Theme.track
        Rectangle {
            width: parent.width * Math.max(0, Math.min(100, root.value)) / 100
            height: parent.height
            radius: parent.radius
            color: root.over ? Theme.alert : Theme.fg
            Behavior on width { NumberAnimation { duration: Theme.ms(200); easing.type: Easing.OutCubic } }
        }
    }
}
