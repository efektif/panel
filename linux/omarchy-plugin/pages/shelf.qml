import QtQuick
import QtQuick.Layouts

Item {
    property var store
    property color fg: "#e8e8e8"
    property string mono: "monospace"
    property var popup

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        Text { text: "Clipboard"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.6); font.family: mono; font.pixelSize: 11; font.weight: Font.DemiBold }
        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 5
            model: store ? store.recordsOf("clip").slice(0, 8) : []
            delegate: Rectangle {
                required property var modelData
                width: ListView.view.width
                height: 44
                radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.06)
                ColumnLayout {
                    anchors.fill: parent; anchors.margins: 8; spacing: 2
                    Text { text: modelData.data.text || ""; color: Qt.rgba(fg.r, fg.g, fg.b, 0.85); font.family: mono; font.pixelSize: 10; elide: Text.ElideRight; Layout.fillWidth: true }
                    Text { text: (modelData.data.source || "wayland") + " · " + modelData.deviceId.slice(0, 8); color: Qt.rgba(fg.r, fg.g, fg.b, 0.4); font.family: mono; font.pixelSize: 9 }
                }
                MouseArea { anchors.fill: parent; onClicked: if (store) store.copyText(modelData.data.text || "") }
            }
        }
        Text {
            visible: !store || store.recordsOf("clip").length === 0
            text: "Copy some text — plain text history syncs between machines."
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.4)
            font.family: mono; font.pixelSize: 10; wrapMode: Text.Wrap; Layout.fillWidth: true
        }

        Text { text: "Files on the shelf (metadata)"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.6); font.family: mono; font.pixelSize: 11; font.weight: Font.DemiBold }
        Repeater {
            model: store ? store.recordsOf("shelf_item").slice(0, 4) : []
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Text { text: modelData.data.name || "file"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.85); font.family: mono; font.pixelSize: 11; Layout.fillWidth: true; elide: Text.ElideRight }
                Text { text: modelData.deviceId.slice(0, 8); color: Qt.rgba(fg.r, fg.g, fg.b, 0.45); font.family: mono; font.pixelSize: 9 }
            }
        }
        Text {
            visible: !store || store.recordsOf("shelf_item").length === 0
            text: "Files stay on the machine they were dropped on."
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.4)
            font.family: mono; font.pixelSize: 10
        }
    }
}
