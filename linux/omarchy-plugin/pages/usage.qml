import QtQuick
import QtQuick.Layouts

Item {
    property var store
    property color fg: "#e8e8e8"
    property string mono: "monospace"
    property var popup

    function sortedDays() {
        const out = []
        if (!store) return out
        const h = store.summary.activeHours || {}
        for (const k in h) out.push({ day: k, hours: h[k] })
        out.sort((a, b) => a.day < b.day ? -1 : 1)
        return out
    }
    function fmtSec(s) {
        const m = Math.floor(s / 60)
        return m < 60 ? m + "m" : Math.floor(m / 60) + "h " + (m % 60) + "m"
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 9

        Text {
            text: store ? ("Today active: " + fmtSec(store.usageToday.activeSeconds)) : ""
            color: fg
            font.family: mono
            font.pixelSize: 13
            font.weight: Font.DemiBold
        }

        Text { text: "Active hours · 7 days · all devices"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.55); font.family: mono; font.pixelSize: 10 }
        Rectangle {
            Layout.fillWidth: true
            height: 96
            radius: 10
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.06)
            Row {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 8
                Repeater {
                    model: sortedDays()
                    delegate: Item {
                        required property var modelData
                        width: (parent.width - 8 * 6) / Math.max(1, sortedDays().length)
                        height: parent.height
                        Rectangle {
                            anchors.bottom: parent.bottom
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Math.min(parent.width - 6, 26)
                            height: Math.max(3, parent.height * Math.min(1, modelData.hours / 8))
                            radius: 3
                            color: Qt.rgba(fg.r, fg.g, fg.b, 0.65)
                        }
                    }
                }
            }
        }

        Text { text: "AI plans"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.55); font.family: mono; font.pixelSize: 10 }
        Repeater {
            model: store && store.summary.ai ? store.summary.ai : []
            delegate: Rectangle {
                required property var modelData
                Layout.fillWidth: true
                height: 44
                radius: 9
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.06)
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 4
                    RowLayout {
                        Layout.fillWidth: true
                        Text { text: modelData.provider || "ai"; color: fg; font.family: mono; font.pixelSize: 11; font.weight: Font.Medium }
                        Text { text: modelData.plan || ""; color: Qt.rgba(fg.r, fg.g, fg.b, 0.45); font.family: mono; font.pixelSize: 9 }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: modelData.percentUsed !== undefined && modelData.percentUsed !== null
                                ? Math.round(modelData.percentUsed) + "%"
                                : (modelData.balance !== undefined && modelData.balance !== null ? "$" + Number(modelData.balance).toFixed(2) : "")
                            color: (modelData.percentUsed || 0) >= 90 ? "#ef4444" : fg
                            font.family: mono; font.pixelSize: 11
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 4; radius: 2
                        color: Qt.rgba(fg.r, fg.g, fg.b, 0.12)
                        Rectangle {
                            width: parent.width * Math.min(100, modelData.percentUsed || 0) / 100
                            height: parent.height; radius: 2
                            color: (modelData.percentUsed || 0) >= 90 ? "#ef4444" : fg
                        }
                    }
                }
            }
        }
        Text {
            visible: !store || !store.summary.ai || store.summary.ai.length === 0
            text: "No AI usage files found (~/.codex, ~/.claude, ~/.local/share/opencode)."
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.4)
            font.family: mono; font.pixelSize: 10; wrapMode: Text.Wrap; Layout.fillWidth: true
        }

        Text { text: "Games"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.55); font.family: mono; font.pixelSize: 10 }
        Repeater {
            model: {
                const out = []
                if (store && store.summary.games) for (const k in store.summary.games) out.push({ name: k, seconds: store.summary.games[k] })
                out.sort((a, b) => b.seconds - a.seconds)
                return out.slice(0, 4)
            }
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Text { text: modelData.name; color: Qt.rgba(fg.r, fg.g, fg.b, 0.85); font.family: mono; font.pixelSize: 11; Layout.fillWidth: true; elide: Text.ElideRight }
                Text { text: fmtSec(modelData.seconds); color: Qt.rgba(fg.r, fg.g, fg.b, 0.5); font.family: mono; font.pixelSize: 10 }
            }
        }
        Item { Layout.fillHeight: true }
    }
}
