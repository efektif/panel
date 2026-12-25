import QtQuick
import QtQuick.Layouts
import Quickshell
import "../components"
import "../lib/alerts.js" as Alerts
import "../lib/format.js" as Format
import ".."

Page {
    id: page
    property string section: "server"
    property string muting: "" // the rule whose mute choices are open
    readonly property bool mutedAll: Store.snoozes.some(s => s.rule === "all")
    readonly property var offers: Store.canMute ? Alerts.muteOffers(Store.notices.slice(0, 5), Store.snoozes, Store.minute) : ({})
    hint: section === "server" && Store.canMute ? (mutedAll ? "m unmute alerts · t switch view" : "m mute alerts · t switch view") : "t switch view"

    function open(what) { if (what) section = what }
    function key(text) {
        if (text === "m" && section === "server" && Store.canMute) {
            if (mutedAll) Store.unmute("all")
            else muting = "all"
            return true
        }
        if (text !== "t") return false
        muting = ""
        section = section === "server" ? "machine" : section === "machine" ? "usage" : "server"
        return true
    }
    function back() {
        if (!muting) return false
        endMuting()
        return true
    }
    function endMuting() { muting = ""; page.panel.grabKeys() }
    function reveal(item) {
        const y = item.mapToItem(scroll.contentItem, 0, 0).y
        const most = Math.max(0, scroll.contentHeight - scroll.height)
        if (y < scroll.contentY || y + item.height > scroll.contentY + scroll.height) scroll.contentY = Math.min(most, Math.max(0, y - Theme.sp(40)))
    }
    function step(dy) {
        scroll.contentY = Math.max(0, Math.min(Math.max(0, scroll.contentHeight - scroll.height), scroll.contentY + dy * Theme.sp(48)))
        return true
    }

    readonly property var s: Store.serverState
    readonly property bool known: !!s.hostname
    function n(key) { return Number(s[key]) || 0 }
    function ranked(map, count) {
        return Object.keys(map || {}).map(k => ({ id: k, name: k, value: Number(map[k]) || 0 })).sort((a, b) => b.value - a.value).slice(0, count)
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.sp(10)

        RowLayout {
            Layout.fillWidth: true
            Segments {
                value: page.section
                options: [{ value: "server", label: "Server" }, { value: "machine", label: "This machine" }, { value: "usage", label: "Usage" }]
                onChanged: value => { page.section = value; page.muting = ""; scroll.contentY = 0 }
            }
            Label {
                Layout.fillWidth: true
                dim: true
                horizontalAlignment: Text.AlignRight
                visible: page.section === "server" && page.known
                text: Store.online ? page.s.hostname : "Offline. Last seen " + Qt.formatTime(new Date(Store.serverStateAt), "HH:mm")
            }
        }

        Flickable {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentHeight: body.implicitHeight
            boundsBehavior: Flickable.StopAtBounds

            Loader {
                id: body
                width: scroll.width
                sourceComponent: page.section === "server" ? serverView : page.section === "machine" ? machineView : usageView
            }
        }
    }

    Component {
        id: serverView
        ColumnLayout {
            spacing: Theme.sp(10)

            Label { visible: !page.known; dim: true; text: Store.online ? "Reading the server…" : "Server readings appear once it is reachable." }

            ColumnLayout {
                visible: page.known
                opacity: Store.online ? 1 : 0.85
                Layout.fillWidth: true
                spacing: Theme.sp(10)
                Meter { Layout.fillWidth: true; label: "CPU"; value: page.n("cpuPercent"); detail: "load " + page.n("load1").toFixed(2) }
                Meter { Layout.fillWidth: true; label: "Memory"; value: page.n("memPercent") }
                Meter { Layout.fillWidth: true; label: "Disk"; value: page.n("diskPercent") }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: Theme.sp(24)
                    rowSpacing: Theme.sp(4)
                    uniformCellWidths: true
                    Figure { Layout.fillWidth: true; label: "Received"; value: Format.bytes(page.n("netRxBytesPerSec")) + "/s" }
                    Figure { Layout.fillWidth: true; label: "Sent"; value: Format.bytes(page.n("netTxBytesPerSec")) + "/s" }
                    Figure { Layout.fillWidth: true; label: "Connections"; value: page.n("tcpEstablished") }
                    Figure { Layout.fillWidth: true; label: "Half-open"; value: page.n("tcpSynRecv"); raised: page.n("tcpSynRecv") >= 100 }
                    Figure { Layout.fillWidth: true; label: "SSH failures/min"; value: page.n("sshFailuresLastMinute"); raised: page.n("sshFailuresLastMinute") >= 20 }
                    Figure { Layout.fillWidth: true; label: "Up"; value: Format.uptime(page.n("uptimeSeconds")) }
                    Figure { Layout.fillWidth: true; visible: page.s.httpRequestsPerSec !== undefined && page.s.httpRequestsPerSec !== null; label: "Requests"; value: page.n("httpRequestsPerSec").toFixed(1) + "/s" }
                }
            }

            Heading { Layout.topMargin: Theme.sp(4); visible: Store.services.length > 0; text: "Services" }
            Label { visible: Store.services.length > 0 && !Store.online; dim: true; text: "The server is offline, so its services cannot be checked." }
            Repeater {
                model: Store.online ? Store.services : []
                delegate: RowLayout {
                    id: service
                    required property var modelData
                    readonly property bool muted: Alerts.isMuted(Store.snoozes, "systemd:" + modelData.unit, Store.minute)
                    Layout.fillWidth: true
                    spacing: Theme.sp(8)
                    Label { Layout.fillWidth: true; text: service.modelData.name }
                    Label { visible: text !== ""; dim: true; font.pixelSize: Theme.font.bodySmall; text: service.modelData.detail }
                    Label {
                        text: service.modelData.word
                        dim: !service.modelData.down
                        font.bold: service.modelData.down
                        color: !service.modelData.down ? Theme.dim : service.muted ? Theme.fg : Theme.alert
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: Theme.sp(4)
                Heading { Layout.fillWidth: true; text: "Alerts" }
                Action { visible: Store.canMute && !page.mutedAll && page.muting !== "all"; text: "Mute all"; onClicked: page.muting = "all" }
            }
            MuteChoice {
                visible: page.muting === "all"
                onVisibleChanged: if (visible) Qt.callLater(page.reveal, this)
                onClosed: page.endMuting()
            }
            Repeater {
                model: Store.snoozes
                delegate: RowLayout {
                    id: mute
                    required property var modelData
                    Layout.fillWidth: true
                    Label {
                        Layout.fillWidth: true
                        text: Alerts.ruleLabel(mute.modelData.rule) + " muted until " + Qt.formatTime(new Date(mute.modelData.until), "HH:mm")
                    }
                    Action { visible: Store.online; text: "Unmute"; name: "Unmute " + Alerts.ruleLabel(mute.modelData.rule); onClicked: Store.unmute(mute.modelData.rule) }
                }
            }
            Label { visible: Store.notices.length === 0; dim: true; text: Store.online ? "No alerts." : "Alerts load once the server is reachable." }
            Repeater {
                model: ScriptModel { values: Store.notices.slice(0, 5); objectProp: "id" }
                delegate: ColumnLayout {
                    id: notice
                    required property var modelData
                    readonly property bool raised: modelData.level !== "info" && !Alerts.isMuted(Store.snoozes, modelData.rule, Store.minute)
                    readonly property bool offered: page.offers[modelData.rule] === modelData.id
                    Layout.fillWidth: true
                    spacing: 0
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp(6)
                        Label { visible: notice.raised; text: "\u{f05d6}"; color: notice.modelData.level === "alert" ? Theme.alert : Theme.warn; font.pixelSize: Theme.font.icon }
                        Label { Layout.fillWidth: true; text: notice.modelData.title; font.bold: notice.raised }
                        Label { dim: true; font.pixelSize: Theme.font.bodySmall; text: Format.ago(notice.modelData.createdAt, Store.minute) }
                        Action {
                            visible: notice.offered && page.muting !== notice.modelData.rule
                            text: "Mute"
                            name: "Mute " + Alerts.ruleLabel(notice.modelData.rule)
                            onClicked: page.muting = notice.modelData.rule
                        }
                    }
                    Label { Layout.fillWidth: true; visible: text !== ""; dim: true; text: notice.modelData.body; wrapMode: Text.Wrap; maximumLineCount: 3 }
                    MuteChoice {
                        Layout.topMargin: Theme.sp(4)
                        visible: notice.offered && page.muting === notice.modelData.rule
                        rule: notice.modelData.rule || ""
                        onVisibleChanged: if (visible) Qt.callLater(page.reveal, this)
                        onClosed: page.endMuting()
                    }
                }
            }

            Heading { Layout.topMargin: Theme.sp(4); visible: processes.count > 0; text: "Busiest processes" }
            Repeater {
                id: processes
                model: (page.s.topProcesses || []).slice(0, 5)
                delegate: RowLayout {
                    id: process
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: Theme.sp(12)
                    Label { Layout.fillWidth: true; text: process.modelData.name }
                    Label { dim: true; text: "CPU " + (Number(process.modelData.cpu) || 0).toFixed(1) + "%" }
                    Label { dim: true; text: "Mem " + (Number(process.modelData.mem) || 0).toFixed(1) + "%"; Layout.minimumWidth: Theme.sp(72); horizontalAlignment: Text.AlignRight }
                }
            }

            Heading { Layout.topMargin: Theme.sp(4); visible: sources.count > 0; text: "Connections by address" }
            Repeater {
                id: sources
                model: page.ranked(page.s.connByIp, 5)
                delegate: Figure { required property var modelData; Layout.fillWidth: true; label: modelData.name; value: modelData.value }
            }
        }
    }

    Component {
        id: machineView
        ColumnLayout {
            spacing: Theme.sp(10)
            Meter { Layout.fillWidth: true; label: "CPU"; value: Store.host.cpu }
            Meter { Layout.fillWidth: true; label: "Memory"; value: Store.host.mem }
            Meter { Layout.fillWidth: true; label: "Disk"; value: Store.host.disk }
            Figure { Layout.fillWidth: true; label: "Active today"; value: Format.duration(Store.usageToday.activeSeconds) }
        }
    }

    Component {
        id: usageView
        ColumnLayout {
            id: usage
            readonly property var days: {
                const hours = Store.summary.activeHours || {}, out = []
                for (let i = 6; i >= 0; i--) {
                    const d = new Date(Store.minute - i * 86400000)
                    out.push({ day: Qt.formatDate(d, "ddd"), hours: Number(hours[Qt.formatDate(d, "yyyy-MM-dd")]) || 0 })
                }
                return out
            }
            readonly property real most: Math.max(1, ...days.map(d => d.hours))
            spacing: Theme.sp(10)

            Heading { text: "Active hours, all devices" }
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.sp(6)
                Repeater {
                    model: usage.days
                    delegate: ColumnLayout {
                        id: day
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        spacing: Theme.sp(3)
                        Label { Layout.alignment: Qt.AlignHCenter; text: day.modelData.hours.toFixed(1); font.pixelSize: Theme.font.bodySmall }
                        Item {
                            Layout.fillWidth: true
                            implicitHeight: Theme.sp(64)
                            Rectangle {
                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                                height: Math.max(1, parent.height * day.modelData.hours / usage.most)
                                color: Theme.dim
                            }
                        }
                        Label { Layout.alignment: Qt.AlignHCenter; dim: true; text: day.modelData.day; font.pixelSize: Theme.font.bodySmall }
                    }
                }
            }

            Heading { Layout.topMargin: Theme.sp(4); visible: plans.count > 0; text: "AI plans" }
            Repeater {
                id: plans
                model: Store.summary.ai || []
                delegate: Meter {
                    required property var modelData
                    readonly property bool metered: modelData.percentUsed !== undefined && modelData.percentUsed !== null
                    Layout.fillWidth: true
                    label: (modelData.provider || "AI") + (modelData.plan ? " " + modelData.plan : "")
                    value: metered ? modelData.percentUsed : 0
                    detail: modelData.resetsAt ? "resets " + Qt.formatDateTime(new Date(modelData.resetsAt), "ddd HH:mm")
                        : !metered && modelData.balance ? "balance $" + Number(modelData.balance).toFixed(2) : ""
                }
            }

            Heading { Layout.topMargin: Theme.sp(4); visible: apps.count > 0; text: "Top apps, 7 days" }
            Repeater {
                id: apps
                model: page.ranked(Store.summary.apps, 5)
                delegate: Figure { required property var modelData; Layout.fillWidth: true; label: modelData.name.split(".").pop(); value: Format.duration(modelData.value) }
            }
            Heading { Layout.topMargin: Theme.sp(4); visible: games.count > 0; text: "Games, 7 days" }
            Repeater {
                id: games
                model: page.ranked(Store.summary.games, 4)
                delegate: Figure { required property var modelData; Layout.fillWidth: true; label: modelData.name.split(".").pop(); value: Format.duration(modelData.value) }
            }
        }
    }
}
