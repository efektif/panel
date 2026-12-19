import QtQuick
import QtQuick.Layouts

Item {
    property var store
    property color fg: "#e8e8e8"
    property string mono: "monospace"
    property var popup

    function openTasks() {
        if (!store) return 0
        let n = 0
        const list = store.recordsOf("task")
        for (const t of list) if (!t.data.done) n++
        return n
    }
    function todayFocusMinutes() {
        if (!store) return 0
        const dayStart = new Date().setHours(0, 0, 0, 0)
        let m = 0
        for (const r of store.recordsOf("focus_session")) {
            if ((r.data.startedAt || 0) >= dayStart && r.data.completed) m += Math.floor((r.data.duration || 0) / 60)
        }
        return m
    }
    function fmt(seconds) {
        const m = Math.floor(seconds / 60)
        if (m < 60) return m + "m"
        return Math.floor(m / 60) + "h " + (m % 60) + "m"
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 10

        Text {
            text: new Date().toLocaleDateString(Qt.locale(), "dddd, d MMMM")
            color: fg
            font.family: mono
            font.pixelSize: 15
            font.weight: Font.DemiBold
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Repeater {
                model: [
                    { label: "Open tasks", value: openTasks() },
                    { label: "Active today", value: store ? fmt(store.usageToday.activeSeconds) : "0m" },
                    { label: "Focus today", value: fmt(todayFocusMinutes() * 60) }
                ]
                delegate: Rectangle {
                    required property var modelData
                    Layout.fillWidth: true
                    height: 58
                    radius: 10
                    color: Qt.rgba(fg.r, fg.g, fg.b, 0.06)
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 9
                        spacing: 2
                        Text { text: modelData.value; color: fg; font.family: mono; font.pixelSize: 15; font.weight: Font.DemiBold }
                        Text { text: modelData.label; color: Qt.rgba(fg.r, fg.g, fg.b, 0.5); font.family: mono; font.pixelSize: 9 }
                    }
                }
            }
        }

        Text { text: "Open tasks"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.6); font.family: mono; font.pixelSize: 11; font.weight: Font.DemiBold }
        Repeater {
            model: {
                if (!store) return []
                return store.recordsOf("task").filter(t => !t.data.done).slice(0, 4)
            }
            delegate: Text {
                required property var modelData
                text: "○  " + (modelData.data.title || "Untitled")
                color: Qt.rgba(fg.r, fg.g, fg.b, 0.85)
                font.family: mono
                font.pixelSize: 12
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
        }

        Text { text: "Server notices"; color: Qt.rgba(fg.r, fg.g, fg.b, 0.6); font.family: mono; font.pixelSize: 11; font.weight: Font.DemiBold }
        Repeater {
            model: store ? store.notices.slice(0, 4) : []
            delegate: ColumnLayout {
                required property var modelData
                spacing: 1
                Layout.fillWidth: true
                Text {
                    text: (modelData.level === "alert" ? "● " : "○ ") + modelData.title
                    color: modelData.level === "alert" ? "#ef4444" : fg
                    font.family: mono
                    font.pixelSize: 11
                }
                Text { text: modelData.body; color: Qt.rgba(fg.r, fg.g, fg.b, 0.55); font.family: mono; font.pixelSize: 10; wrapMode: Text.Wrap; Layout.fillWidth: true }
            }
        }
        Text {
            visible: !store || store.notices.length === 0
            text: "Quiet."
            color: Qt.rgba(fg.r, fg.g, fg.b, 0.4)
            font.family: mono
            font.pixelSize: 10
        }

        Item { Layout.fillHeight: true }
    }
}
