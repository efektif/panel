import QtQuick
import QtQuick.Layouts
import "../components"
import "../lib/format.js" as Format
import ".."

Page {
    id: page
    hint: Store.focusActive ? "s pause or resume · x reset" : "s start"

    property string mode: "focus"
    property int seconds: Format.modeSeconds(mode)
    readonly property string shownMode: Store.focusActive ? Store.focus.mode : mode
    readonly property real progress: Store.focusActive && Store.focus.durationSeconds > 0
        ? 1 - Store.focusSeconds / Store.focus.durationSeconds : 0

    function key(text) {
        if (text !== "s") return false
        go()
        return true
    }
    function activate() { go(); return true }
    function remove() { if (Store.focusActive) Store.resetFocus(); return true }
    function go() { if (Store.focusActive) Store.toggleFocus(); else Store.startFocus(mode, seconds) }

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.sp(14)

        Segments {
            Layout.alignment: Qt.AlignHCenter
            enabled: !Store.focusActive
            opacity: enabled ? 1 : 0.6
            value: page.shownMode
            options: [{ value: "focus", label: "Focus" }, { value: "short_break", label: "Short break" }, { value: "long_break", label: "Long break" }]
            onChanged: value => page.mode = value
        }

        Item { Layout.fillHeight: true }

        Label {
            Layout.alignment: Qt.AlignHCenter
            text: Format.clock(Store.focusActive ? Store.focusSeconds : page.seconds)
            font.pixelSize: Theme.font.display * 2.6
            font.bold: true
            Accessible.name: "Time left " + text
        }
        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: Theme.sp(240)
            implicitHeight: Theme.sp(4)
            radius: height / 2
            color: Theme.track
            Rectangle { width: parent.width * Math.max(0, Math.min(1, page.progress)); height: parent.height; radius: parent.radius; color: Theme.fg }
        }

        // One slot for lengths or state, so starting does not move the buttons.
        Item {
            Layout.fillWidth: true
            implicitHeight: Theme.controlHeight
            Segments {
                anchors.centerIn: parent
                visible: !Store.focusActive
                value: String(page.seconds)
                options: (page.mode === "focus" ? [15, 25, 50] : page.mode === "short_break" ? [3, 5, 10] : [15, 20, 30])
                    .map(m => ({ value: String(m * 60), label: m + " min" }))
                onChanged: value => page.seconds = Number(value)
            }
            Label {
                anchors.centerIn: parent
                visible: Store.focusActive
                dim: true
                text: (Store.focusRunning ? "" : "Paused") + (Store.focus.local ? (Store.focusRunning ? "" : " · ") + "Offline: this timer runs on this machine only" : "")
            }
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: Theme.sp(8)
            Action {
                primary: true
                text: Store.focusRunning ? "Pause" : Store.focusActive ? "Resume"
                    : page.mode === "focus" ? "Start focus" : "Start break"
                onClicked: page.go()
            }
            Action { visible: Store.focusActive; text: "Finish now"; onClicked: Store.finishFocus() }
            Action { visible: Store.focusActive; text: "Reset timer"; onClicked: Store.resetFocus() }
        }

        Item { Layout.fillHeight: true }
        Rule { Layout.fillWidth: true }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.sp(4)
            Label {
                Layout.fillWidth: true
                text: Store.focus.sessionsToday + (Store.focus.sessionsToday === 1 ? " session today" : " sessions today")
            }
            Label { dim: true; text: "Daily goal" }
            Action { iconText: "\u{f0374}"; tooltipText: "Lower the goal"; enabled: Store.online && Store.focus.dailyGoal > 1; onClicked: Store.setGoal(Store.focus.dailyGoal - 1) }
            Label { text: Store.focus.dailyGoal; horizontalAlignment: Text.AlignHCenter; Layout.minimumWidth: Theme.sp(24) }
            Action { iconText: "\u{f0415}"; tooltipText: "Raise the goal"; enabled: Store.online && Store.focus.dailyGoal < 100; onClicked: Store.setGoal(Store.focus.dailyGoal + 1) }
        }
    }

    onModeChanged: seconds = Format.modeSeconds(mode)
}
