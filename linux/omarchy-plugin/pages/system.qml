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

        Text { text: "This machine"; color: fg; font.family: mono; font.pixelSize: 13; font.weight: Font.DemiBold }

        Repeater {
            model: store ? [
                { label: "CPU", value: store.hostStats.cpu || 0 },
                { label: "Memory", value: store.hostStats.mem || 0 },
                { label: "Disk", value: store.hostStats.disk || 0 }
            ] : []
            delegate: ColumnLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: 4
                RowLayout {
                    Layout.fillWidth: true
                    Text { text: modelData.label; color: Qt.rgba(fg.r, fg.g, fg.b, 0.8); font.family: mono; font.pixelSize: 11; Layout.fillWidth: true }
                    Text { text: Math.round(modelData.value) + "%"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.7); font.family: mono; font.pixelSize: 11 }
                }
                Rectangle {
                    Layout.fillWidth: true; height: 5; radius: 3
                    color: Qt.rgba(fg.r, fg.g, fg.b, 0.12)
                    Rectangle { width: parent.width * Math.min(100, modelData.value || 0) / 100; height: parent.height; radius: 3; color: fg }
                }
            }
        }

        Text {
            text: store && store.activeClass ? ("Foreground: " + store.activeClass) : "Foreground: —"
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.5)
            font.family: mono; font.pixelSize: 10
        }
        Text {
            text: "Read from /proc, sampled every 10s."
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.35)
            font.family: mono; font.pixelSize: 9
        }
        Item { Layout.fillHeight: true }
    }
}
