import QtQuick
import QtQuick.Layouts

Item {
    property var store
    property color fg: "#e8e8e8"
    property string mono: "monospace"
    property var popup
    property string selectedId: ""
    property string draftTitle: ""
    property string draftBody: ""

    function selectNote(r) {
        selectedId = r.id
        draftTitle = r.data.title || ""
        draftBody = r.data.body || ""
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        RowLayout {
            visible: !selectedId
            Layout.fillWidth: true
            spacing: 6
            Text { text: "Notes"; color: fg; font.family: mono; font.pixelSize: 14; font.weight: Font.DemiBold; Layout.fillWidth: true }
            Rectangle {
                width: 30; height: 26; radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.18)
                Text { anchors.centerIn: parent; text: "+"; color: fg; font.pixelSize: 17 }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        const rec = store.saveRecord("note", null, { title: "", body: "" })
                        selectedId = rec.id
                        draftTitle = ""
                        draftBody = ""
                    }
                }
            }
        }

        // Editor
        ColumnLayout {
            visible: selectedId !== ""
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 6
            RowLayout {
                Layout.fillWidth: true
                Text {
                    text: "‹ Back"
                    color: Qt.rgba(fg.r, fg.g, fg.b, 0.7)
                    font.family: mono; font.pixelSize: 11
                    MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: { saveNote(); selectedId = "" } }
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: "Delete"
                    color: "#f87171"
                    font.family: mono; font.pixelSize: 11
                    MouseArea {
                        anchors.fill: parent; anchors.margins: -4
                        onClicked: { store.deleteRecord("note", selectedId); selectedId = "" }
                    }
                }
            }
            Rectangle {
                Layout.fillWidth: true; height: 30; radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.1)
                TextInput {
                    anchors.fill: parent; anchors.leftMargin: 9
                    verticalAlignment: TextInput.AlignVCenter
                    text: draftTitle
                    onTextEdited: draftTitle = text
                    color: fg; font.family: mono; font.pixelSize: 13; font.weight: Font.DemiBold
                }
            }
            Rectangle {
                Layout.fillWidth: true; Layout.fillHeight: true; radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.08)
                TextEdit {
                    anchors.fill: parent; anchors.margins: 8
                    text: draftBody
                    onTextChanged: draftBody = text
                    color: fg; font.family: mono; font.pixelSize: 12
                    wrapMode: TextEdit.Wrap
                }
            }
            Rectangle {
                Layout.fillWidth: true; height: 28; radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.18)
                Text { anchors.centerIn: parent; text: "Save"; color: fg; font.family: mono; font.pixelSize: 11 }
                MouseArea { anchors.fill: parent; onClicked: saveNote() }
            }
        }

        // List
        ListView {
            visible: selectedId === ""
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 5
            model: store ? store.recordsOf("note") : []
            delegate: Rectangle {
                required property var modelData
                width: ListView.view.width
                height: 48
                radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.06)
                ColumnLayout {
                    anchors.fill: parent; anchors.margins: 8
                    spacing: 2
                    Text { text: modelData.data.title || "Untitled"; color: fg; font.family: mono; font.pixelSize: 12; font.weight: Font.Medium; elide: Text.ElideRight; Layout.fillWidth: true }
                    Text { text: modelData.data.body || ""; color: Qt.rgba(fg.r, fg.g, fg.b, 0.5); font.family: mono; font.pixelSize: 10; elide: Text.ElideRight; Layout.fillWidth: true }
                }
                MouseArea { anchors.fill: parent; onClicked: selectNote(modelData) }
            }
        }
    }

    function saveNote() {
        if (!selectedId || !store) return
        store.saveRecord("note", selectedId, { title: draftTitle, body: draftBody })
    }
}
