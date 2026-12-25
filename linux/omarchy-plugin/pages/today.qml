import QtQuick
import QtQuick.Layouts
import qs.Commons as Commons
import "../components"
import "../lib/format.js" as Format
import ".."

Page {
    id: page
    hint: "s start or pause focus"

    function key(text) {
        if (text !== "s") return false
        Store.toggleFocus()
        return true
    }

    readonly property var next: Store.nextPrayer
    readonly property var open: Store.tasks.filter(t => !t.data.done)
    readonly property var alerts: Store.unseen.filter(n => n.level !== "info").slice(0, 2)

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.sp(8)

        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: { Store.minute; return new Date().toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), "dddd, d MMMM") }
                font.pixelSize: Theme.font.heading
                font.bold: true
                Accessible.role: Accessible.Heading
            }
            Label {
                visible: !!page.next
                text: page.next ? Format.prayerName(page.next.name) + " in " + Format.until(page.next.at - Store.minute) : ""
            }
        }

        // Prayer times
        RowLayout {
            Layout.fillWidth: true
            visible: !!Store.prayer
            spacing: 0
            Repeater {
                model: Store.prayer ? Store.prayer.times.filter(t => Format.FIVE.indexOf(t.name) !== -1) : []
                delegate: ColumnLayout {
                    id: slot
                    required property var modelData
                    readonly property bool isNext: !!page.next && page.next.at === modelData.at
                    readonly property bool past: modelData.at <= Store.minute
                    Layout.fillWidth: true
                    Layout.horizontalStretchFactor: 1
                    Layout.preferredWidth: 1
                    Layout.maximumWidth: Infinity
                    spacing: 0
                    Label { Layout.fillWidth: true; text: Format.prayerName(slot.modelData.name); dim: !slot.isNext; font.bold: slot.isNext; font.pixelSize: Theme.font.bodySmall }
                    Label { text: Store.prayerTime(slot.modelData.at) + (slot.modelData.estimated ? "*" : ""); dim: slot.past && !slot.isNext; font.bold: slot.isNext }
                }
            }
        }
        Label {
            visible: !!Store.prayer && !page.next
            dim: true
            text: "These times have passed. New ones load once the server is reachable."
            wrapMode: Text.Wrap
            Layout.fillWidth: true
        }
        Action {
            visible: Store.prayerKnown && !Store.prayer
            text: "Set prayer location"
            onClicked: page.panel.go("settings", "prayer")
        }

        Rule { Layout.fillWidth: true }

        // What needs attention
        Repeater {
            model: page.alerts
            delegate: ListRow {
                id: alertRow
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: alertWords.implicitHeight + Theme.sp(10)
                name: modelData.title
                onClicked: page.panel.go("server")
                RowLayout {
                    anchors.fill: parent
                    spacing: Theme.sp(8)
                    Label { text: "\u{f05d6}"; color: alertRow.modelData.level === "alert" ? Theme.alert : Theme.warn; font.pixelSize: Theme.font.icon }
                    ColumnLayout {
                        id: alertWords
                        Layout.fillWidth: true
                        spacing: 0
                        Label { text: alertRow.modelData.title; font.bold: true; Layout.fillWidth: true }
                        Label { text: alertRow.modelData.body; dim: true; font.pixelSize: Theme.font.bodySmall; Layout.fillWidth: true }
                    }
                }
            }
        }

        // Focus
        ListRow {
            Layout.fillWidth: true
            name: "Focus"
            onClicked: page.panel.go("focus")
            RowLayout {
                anchors.fill: parent
                spacing: Theme.sp(8)
                Label { text: "\u{f051b}"; font.pixelSize: Theme.font.icon }
                Label { text: Store.focusActive ? Format.modeLabel(Store.focus.mode) : "Focus" }
                Label {
                    visible: Store.focusActive
                    text: Format.clock(Store.focusSeconds) + (Store.focusRunning ? "" : " paused")
                    font.bold: true
                }
                Label { Layout.fillWidth: true; dim: true; text: Store.focus.sessionsToday + " of " + Store.focus.dailyGoal + " today" }
                Action {
                    text: Store.focusRunning ? "Pause" : Store.focusActive ? "Resume" : "Start focus"
                    onClicked: Store.toggleFocus()
                }
            }
        }

        // Now playing
        ListRow {
            Layout.fillWidth: true
            visible: Store.trackTitle !== ""
            name: "Now playing"
            onClicked: page.panel.go("music")
            RowLayout {
                anchors.fill: parent
                spacing: Theme.sp(8)
                Label { text: "\u{f0387}"; font.pixelSize: Theme.font.icon }
                Label { text: Store.trackTitle; Layout.fillWidth: true; Layout.preferredWidth: 3 }
                Label { text: Store.trackArtist; dim: true; Layout.fillWidth: true; Layout.preferredWidth: 2; horizontalAlignment: Text.AlignRight }
                Action {
                    visible: !Store.remoteActive
                    iconText: Store.playing ? "\u{f03e4}" : "\u{f040a}"
                    tooltipText: Store.playing ? "Pause" : "Play"
                    onClicked: Store.player.togglePlaying()
                }
            }
        }

        // Tasks
        Repeater {
            model: page.open.slice(0, page.alerts.length > 0 ? 3 : 5)
            delegate: ListRow {
                id: taskRow
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: Theme.sp(30)
                name: "Complete " + modelData.data.title
                onClicked: Store.patchRecord(modelData, { done: true })
                RowLayout {
                    anchors.fill: parent
                    spacing: Theme.sp(8)
                    Label { text: "\u{f0766}"; font.pixelSize: Theme.font.icon }
                    Label { text: Format.oneLine(taskRow.modelData.data.title) || "Untitled"; Layout.fillWidth: true }
                    Label { visible: taskRow.modelData.data.priority === "high"; text: "High"; font.bold: true }
                    Label { visible: !!taskRow.modelData.data.pinned; text: "\u{f0403}"; dim: true }
                }
            }
        }
        Action {
            text: page.open.length === 0 ? "Add a task" : page.open.length > 5 ? "Show all " + page.open.length + " tasks" : "Open tasks"
            onClicked: page.panel.go("tasks")
        }

        Item { Layout.fillHeight: true }

        // Server
        ListRow {
            Layout.fillWidth: true
            visible: !!Store.serverState.hostname
            name: "Server"
            onClicked: page.panel.go("server")
            RowLayout {
                anchors.fill: parent
                spacing: Theme.sp(12)
                Label { text: Store.serverState.hostname || ""; Layout.fillWidth: true }
                Repeater {
                    model: [["CPU", "cpuPercent"], ["Mem", "memPercent"], ["Disk", "diskPercent"]]
                    delegate: Label {
                        required property var modelData
                        readonly property real amount: Number(Store.serverState[modelData[1]]) || 0
                        text: modelData[0] + " " + String(Math.round(amount)).padStart(2, "\u2007") + "%"
                        dim: amount < 90
                        color: amount >= 90 ? Theme.alert : Theme.dim
                    }
                }
            }
        }
    }
}
