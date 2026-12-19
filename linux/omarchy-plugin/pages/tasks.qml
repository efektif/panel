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

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Rectangle {
                Layout.fillWidth: true
                height: 30
                radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.1)
                TextInput {
                    id: newTask
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    verticalAlignment: TextInput.AlignVCenter
                    color: fg
                    font.family: mono
                    font.pixelSize: 12
                    selectionColor: Qt.rgba(fg.r, fg.g, fg.b, 0.3)
                    onAccepted: addTask()
                }
                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 9
                    anchors.verticalCenter: parent.verticalCenter
                    visible: newTask.text === ""
                    text: "Add a task…"
                    color: Qt.rgba(fg.r, fg.g, fg.b, 0.4)
                    font.family: mono
                    font.pixelSize: 12
                }
            }
            Rectangle {
                width: 30; height: 30; radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.18)
                Text { anchors.centerIn: parent; text: "+"; color: fg; font.pixelSize: 17 }
                MouseArea { anchors.fill: parent; onClicked: addTask() }
            }
        }

        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 5
            model: store ? store.recordsOf("task") : []
            delegate: Rectangle {
                required property var modelData
                width: ListView.view.width
                height: 34
                radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.06)
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Rectangle {
                        width: 16; height: 16; radius: 8
                        color: modelData.data.done ? Qt.rgba(fg.r, fg.g, fg.b, 0.8) : "transparent"
                        border.width: 1
                        border.color: Qt.rgba(fg.r, fg.g, fg.b, 0.6)
                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                const d = Object.assign({}, modelData.data)
                                d.done = !d.done
                                store.saveRecord("task", modelData.id, d)
                            }
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        text: modelData.data.title || "Untitled"
                        color: modelData.data.done ? Qt.rgba(fg.r, fg.g, fg.b, 0.4) : fg
                        font.family: mono
                        font.pixelSize: 12
                        font.strikeout: !!modelData.data.done
                        elide: Text.ElideRight
                    }
                    Text {
                        text: "✕"
                        color: Qt.rgba(fg.r, fg.g, fg.b, 0.35)
                        font.pixelSize: 11
                        MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: store.deleteRecord("task", modelData.id) }
                    }
                }
            }
        }
        Text {
            visible: !store || store.recordsOf("task").length === 0
            Layout.alignment: Qt.AlignHCenter
            text: "No tasks yet."
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.4)
            font.family: mono
            font.pixelSize: 11
        }
    }

    function addTask() {
        const title = newTask.text.trim()
        if (!title || !store) return
        store.saveRecord("task", null, { title: title, done: false, priority: "normal", due: null })
        newTask.text = ""
    }
}
