import QtQuick
import QtQuick.Layouts

Item {
    property var store
    property color fg: "#e8e8e8"
    property string mono: "monospace"
    property var popup

    ColumnLayout {
        anchors.fill: parent
        spacing: 10

        Item { Layout.fillHeight: true }

        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            width: 120; height: 120; radius: 14
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.08)
            Text { anchors.centerIn: parent; text: "♪"; font.pixelSize: 44; color: Qt.rgba(fg.r, fg.g, fg.b, 0.45) }
        }

        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: store && store.nowTitle ? store.nowTitle : "Nothing playing"
            color: fg
            font.family: mono
            font.pixelSize: 15
            font.weight: Font.DemiBold
            elide: Text.ElideRight
        }
        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: store && store.nowArtist ? store.nowArtist : (store && store.nowStatus === "Playing" ? "" : "Spotify, YouTube in a browser, mpv — whatever plays")
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.6)
            font.family: mono
            font.pixelSize: 11
            elide: Text.ElideRight
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: 18
            Repeater {
                model: [
                    { glyph: "⏮", cmd: "previous" },
                    { glyph: "", cmd: "play-pause" },
                    { glyph: "⏭", cmd: "next" }
                ]
                delegate: Rectangle {
                    required property var modelData
                    width: modelData.glyph === "" ? 46 : 34
                    height: width
                    radius: width / 2
                    color: Qt.rgba(fg.r, fg.g, fg.b, modelData.glyph === "" ? 0.16 : 0.08)
                    Text {
                        anchors.centerIn: parent
                        text: modelData.glyph !== "" ? modelData.glyph
                            : (store && store.nowStatus === "Playing" ? "⏸" : "▶")
                        color: fg
                        font.pixelSize: modelData.glyph === "" ? 18 : 15
                    }
                    MouseArea { anchors.fill: parent; onClicked: if (store) store.mediaCommand(modelData.cmd) }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: store ? store.nowStatus : ""
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.4)
            font.family: mono
            font.pixelSize: 10
        }

        Item { Layout.fillHeight: true }
    }
}
