import QtQuick
import "."

// A full-width row whose whole surface is the target. Buttons inside it sit on top.
Item {
    id: root
    property bool current: false
    property bool pressable: true
    property string name: ""
    default property alias content: holder.data
    signal clicked()

    implicitHeight: Theme.rowHeight
    activeFocusOnTab: false
    Accessible.role: Accessible.ListItem
    Accessible.name: name

    Rectangle {
        anchors.fill: parent
        radius: Theme.radius(height)
        color: root.current || (mouse.containsMouse && root.pressable) ? Theme.hover : "transparent"
        border.width: root.current ? 1 : 0
        border.color: Theme.dim
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.pressable
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
    Item {
        id: holder
        anchors.fill: parent
        anchors.leftMargin: Theme.sp(8)
        anchors.rightMargin: Theme.sp(4)
    }
}
