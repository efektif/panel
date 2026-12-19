import QtQuick
import QtQuick.Layouts

Item {
    property var store
    property color fg: "#e8e8e8"
    property string mono: "monospace"
    property var popup

    ColumnLayout {
        anchors.fill: parent
        spacing: 12

        Item { Layout.fillHeight: true }

        Text {
            Layout.alignment: Qt.AlignHCenter
            text: store ? (Math.floor(store.focusRemaining / 60) + ":" + String(store.focusRemaining % 60).padStart(2, "0")) : "0:00"
            color: fg
            font.family: mono
            font.pixelSize: 52
            font.weight: Font.DemiBold
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            text: store && store.focusRunning ? "Running — stays in the bar when closed" : (store && store.focusRemaining > 0 ? "Paused" : "Pick a length and start")
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.5)
            font.family: mono
            font.pixelSize: 11
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: 8
            Repeater {
                model: [15, 25, 50]
                delegate: Rectangle {
                    required property var modelData
                    width: 58; height: 28; radius: 8
                    color: Qt.rgba(fg.r, fg.g, fg.b, 0.1)
                    Text { anchors.centerIn: parent; text: modelData + " min"; color: fg; font.family: mono; font.pixelSize: 11 }
                    MouseArea { anchors.fill: parent; onClicked: if (store) store.startFocus(modelData) }
                }
            }
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: 8
            Rectangle {
                visible: store && store.focusRunning
                width: 74; height: 28; radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.16)
                Text { anchors.centerIn: parent; text: "Pause"; color: fg; font.family: mono; font.pixelSize: 11 }
                MouseArea { anchors.fill: parent; onClicked: if (store) store.pauseFocus() }
            }
            Rectangle {
                visible: store && !store.focusRunning && store.focusRemaining > 0
                width: 74; height: 28; radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.22)
                Text { anchors.centerIn: parent; text: "Resume"; color: fg; font.family: mono; font.pixelSize: 11 }
                MouseArea { anchors.fill: parent; onClicked: if (store) store.resumeFocus() }
            }
            Rectangle {
                visible: store && (store.focusRemaining > 0 || store.focusRunning)
                width: 60; height: 28; radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.08)
                Text { anchors.centerIn: parent; text: "Reset"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.8); font.family: mono; font.pixelSize: 11 }
                MouseArea {
                    anchors.fill: parent
                    onClicked: if (store) { store.focusRunning = false; store.focusRemaining = 0; store.saveFocusState() }
                }
            }
        }

        Item { Layout.fillHeight: true }
    }
}
