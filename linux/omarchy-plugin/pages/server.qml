import QtQuick
import QtQuick.Layouts

Item {
    property var store
    property color fg: "#e8e8e8"
    property string mono: "monospace"
    property var popup

    function n(key) { return store && store.serverState ? Number(store.serverState[key] || 0) : 0 }
    function bytes(v) {
        const u = ["B", "KB", "MB", "GB"]
        let x = v, i = 0
        while (x >= 1024 && i < 3) { x /= 1024; i++ }
        return x.toFixed(1) + " " + u[i]
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 10

        Text {
            text: store && store.serverState.hostname ? store.serverState.hostname : "Server"
            color: fg; font.family: mono; font.pixelSize: 13; font.weight: Font.DemiBold
        }

        Repeater {
            model: [
                { label: "CPU", value: n("cpuPercent"), detail: "load " + n("load1").toFixed(2) },
                { label: "Memory", value: n("memPercent") },
                { label: "Disk", value: n("diskPercent") }
            ]
            delegate: ColumnLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: 4
                RowLayout {
                    Layout.fillWidth: true
                    Text { text: modelData.label; color: Qt.rgba(fg.r, fg.g, fg.b, 0.8); font.family: mono; font.pixelSize: 11; Layout.fillWidth: true }
                    Text { text: Math.round(modelData.value) + "%" + (modelData.detail ? " · " + modelData.detail : ""); color: Qt.rgba(fg.r, fg.g, fg.b, 0.7); font.family: mono; font.pixelSize: 11 }
                }
                Rectangle {
                    Layout.fillWidth: true; height: 5; radius: 3
                    color: Qt.rgba(fg.r, fg.g, fg.b, 0.12)
                    Rectangle { width: parent.width * Math.min(100, modelData.value || 0) / 100; height: parent.height; radius: 3; color: fg }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: store ? [
                    { label: "Inbound", value: bytes(n("netRxBytesPerSec")) + "/s" },
                    { label: "Outbound", value: bytes(n("netTxBytesPerSec")) + "/s" },
                    { label: "SSH fails/min", value: String(n("sshFailuresLastMinute")) }
                ] : []
                delegate: Rectangle {
                    required property var modelData
                    Layout.fillWidth: true
                    height: 48
                    radius: 9
                    color: Qt.rgba(fg.r, fg.g, fg.b, 0.06)
                    ColumnLayout {
                        anchors.fill: parent; anchors.margins: 8; spacing: 2
                        Text { text: modelData.value; color: fg; font.family: mono; font.pixelSize: 11; font.weight: Font.Medium }
                        Text { text: modelData.label; color: Qt.rgba(fg.r, fg.g, fg.b, 0.5); font.family: mono; font.pixelSize: 9 }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: store ? [
                    { label: "TCP est.", value: String(n("tcpEstablished")) },
                    { label: "SYN recv", value: String(n("tcpSynRecv")) },
                    { label: "Sockets", value: String(n("sockets")) }
                ] : []
                delegate: Rectangle {
                    required property var modelData
                    Layout.fillWidth: true
                    height: 48
                    radius: 9
                    color: Qt.rgba(fg.r, fg.g, fg.b, 0.06)
                    ColumnLayout {
                        anchors.fill: parent; anchors.margins: 8; spacing: 2
                        Text { text: modelData.value; color: fg; font.family: mono; font.pixelSize: 11; font.weight: Font.Medium }
                        Text { text: modelData.label; color: Qt.rgba(fg.r, fg.g, fg.b, 0.5); font.family: mono; font.pixelSize: 9 }
                    }
                }
            }
        }

        Text { text: "Connections by source IP"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.55); font.family: mono; font.pixelSize: 10 }
        Repeater {
            model: {
                const out = []
                if (store && store.serverState.connByIp) for (const k in store.serverState.connByIp) out.push({ ip: k, count: store.serverState.connByIp[k] })
                out.sort((a, b) => b.count - a.count)
                return out.slice(0, 5)
            }
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Text { text: modelData.ip; color: Qt.rgba(fg.r, fg.g, fg.b, 0.85); font.family: mono; font.pixelSize: 11; Layout.fillWidth: true }
                Text { text: String(modelData.count); color: Qt.rgba(fg.r, fg.g, fg.b, 0.6); font.family: mono; font.pixelSize: 11 }
            }
        }
        Text {
            visible: !store || Object.keys((store && store.serverState.connByIp) || {}).length === 0
            text: "No remote connections right now."
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.4)
            font.family: mono; font.pixelSize: 10
        }
        Item { Layout.fillHeight: true }
    }
}
