import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "components"
import "lib/format.js" as Format
import "."

// The widget shows one thing at a time, the one that matters most now:
// a running timer, an alert, a prayer about to start, then what is playing.
BarWidget {
    id: root
    moduleName: "morizkay.panel"

    property bool popupOpen: false
    readonly property bool opened: popupOpen
    readonly property bool popoutSwitchClosing: popup.popoutSwitchClosing

    function open() { popupOpen = true }
    function close() { popupOpen = false }
    function closeForPopoutSwitch() { popup.popoutSwitchClosing = true; popupOpen = false }
    function togglePanel() { popupOpen = !popupOpen }
    function show(page) {
        if (popup.pages.some(p => p.id === page)) popup.go(page)
        popupOpen = true
    }

    function capture() {
        popup.capture()
        popupOpen = true
    }

    readonly property real prayerLeft: Store.nextPrayer ? Store.nextPrayer.at - Store.minute : Infinity
    readonly property string live: Store.focusActive ? "focus"
        : Store.alerting || Store.warning ? "alert"
        : prayerLeft <= 15 * 60000 ? "prayer"
        : Store.playing && Store.trackTitle ? "music" : ""
    readonly property string glyph: live === "focus" ? (Store.focusRunning ? (Store.focus.mode === "focus" ? "\u{f051b}" : "\u{f06ca}") : "\u{f03e4}")
        : live === "alert" ? "\u{f05d6}" : live === "prayer" ? "\u{f1827}" : live === "music" ? "\u{f0387}" : "\u{f0a1d}"
    readonly property string words: live === "focus" ? Format.clock(Store.focusSeconds)
        : live === "alert" ? Store.unseen.length + (Store.unseen.length === 1 ? " alert" : " alerts")
        : live === "prayer" ? Format.prayerName(Store.nextPrayer.name) + " " + Format.until(prayerLeft)
        : live === "music" && Store.barStyle !== "minimal" ? Store.trackTitle : ""

    readonly property string style: Store.barStyle
    readonly property bool capsule: style === "pill" || style === "glass"
    readonly property color ink: Store.alerting && live === "alert" ? Commons.Color.urgent : bar ? bar.barForeground : Commons.Color.foreground
    readonly property bool wordy: words !== "" && !vertical

    implicitWidth: vertical ? barSize : content.implicitWidth + Style.space(capsule ? 20 : 14)
    implicitHeight: vertical ? Style.bar.iconSlot : barSize

    WidgetButton {
        id: button
        anchors.fill: parent
        bar: root.bar
        labelVisible: false
        hasVisualContent: true
        fixedWidth: root.width
        tooltipText: Store.focusActive ? Format.modeLabel(Store.focus.mode) + (Store.focusRunning ? ", right-click to pause" : " paused, right-click to resume")
            : root.live === "alert" ? Format.oneLine(Store.unseen[0].title).replace(/[<>&]/g, "")
            : "Panel, right-click to start focus"
        onPressed: mouseButton => {
            if (mouseButton === Qt.RightButton) Store.toggleFocus()
            else root.togglePanel()
        }

        Rectangle {
            visible: root.capsule
            anchors.fill: parent
            anchors.margins: Style.space(3)
            radius: height / 2
            color: Util.alpha(root.ink, root.style === "pill" ? 0.18 : 0.07)
            border.width: root.style === "glass" ? 1 : 0
            border.color: Util.alpha(root.ink, 0.22)
        }

        Row {
            id: content
            anchors.centerIn: parent
            spacing: Style.space(6)
            Text {
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: root.glyph
                color: root.ink
                font.family: button.fontFamily
                font.pixelSize: Style.bar.iconFont
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.wordy
                textFormat: Text.PlainText
                text: root.words
                color: root.ink
                font.family: button.fontFamily
                font.pixelSize: Style.font.body
                font.features: ({ "tnum": 1 })
                elide: Text.ElideRight
                width: Math.min(implicitWidth, Style.space(160))
            }
        }
    }

    // omarchy-shell morizkay.panel toggle | show <page> | capture | focus | sync
    ShellIpc {
        target: "morizkay.panel"
        function toggle(): void { root.togglePanel() }
        function show(page: string): void { root.show(page) }
        function capture(): void { root.capture() }
        function hide(): void { root.close() }
        function focus(): void { Store.toggleFocus() }
        function sync(): void { Store.retryNow() }
    }

    PanelPopup {
        id: popup
        anchorItem: button
        bar: root.bar
        owner: root
        open: root.popupOpen
    }
}
