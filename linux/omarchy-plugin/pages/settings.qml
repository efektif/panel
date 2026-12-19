import Quickshell.Io
import QtQuick
import QtQuick.Layouts

Item {
    property var store
    property color fg: "#e8e8e8"
    property string mono: "monospace"
    property var popup
    property string updateStatus: ""

    ColumnLayout {
        anchors.fill: parent
        spacing: 9

        Text { text: "Settings"; color: fg; font.family: mono; font.pixelSize: 13; font.weight: Font.DemiBold }

        Repeater {
            model: store ? [
                { k: "Server", v: store.serverUrl },
                { k: "Device", v: store.deviceId },
                { k: "State", v: store.connected ? "Connected" : (store.lastError || "offline") },
                { k: "Token", v: store.token ? "loaded from ~/.config/panel/token" : "missing — create it" }
            ] : []
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Text { text: modelData.k; color: Qt.rgba(fg.r, fg.g, fg.b, 0.5); font.family: mono; font.pixelSize: 10 }
                Item { Layout.fillWidth: true }
                Text { text: modelData.v; color: Qt.rgba(fg.r, fg.g, fg.b, 0.85); font.family: mono; font.pixelSize: 10; elide: Text.ElideMiddle; Layout.maximumWidth: 230 }
            }
        }

        Text {
            Layout.fillWidth: true
            text: "Set the server in ~/.config/panel/config.json {\"server\":\"http://<tailscale-ip>:8787\"} and the bearer token in ~/.config/panel/token, then restart the shell (omarchy-restart-shell)."
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.45)
            font.family: mono; font.pixelSize: 9; wrapMode: Text.Wrap
        }

        RowLayout {
            spacing: 8
            Rectangle {
                width: 110; height: 28; radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.16)
                Text { anchors.centerIn: parent; text: "Send test notice"; color: fg; font.family: mono; font.pixelSize: 10 }
                MouseArea { anchors.fill: parent; onClicked: if (store) store.pushNotice("info", "Panel test", "Hello from Omarchy") }
            }
            Rectangle {
                width: 110; height: 28; radius: 8
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.1)
                Text { anchors.centerIn: parent; text: "Check updates"; color: fg; font.family: mono; font.pixelSize: 10 }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        updateProc.command = ["sh", "-c", "\"$HOME/.local/bin/panel-update\" 2>&1 | tail -1"]
                        updateProc.running = true
                    }
                }
            }
        }
        Text { text: updateStatus; color: Qt.rgba(fg.r, fg.g, fg.b, 0.6); font.family: mono; font.pixelSize: 9; wrapMode: Text.Wrap; Layout.fillWidth: true }
        Item { Layout.fillHeight: true }
    }

    Process {
        id: updateProc
        stdout: StdioCollector {
            onStreamFinished: updateStatus = text.trim()
        }
    }
}
