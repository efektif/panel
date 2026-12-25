import QtQuick
import QtQuick.Layouts
import "."

RowLayout {
    property string label: ""
    property string value: ""
    property bool raised: false
    spacing: Theme.sp(8)
    Label { dim: true; text: parent.label; Layout.fillWidth: true }
    Label { text: parent.value; color: parent.raised ? Theme.alert : Theme.fg; font.bold: parent.raised }
}
