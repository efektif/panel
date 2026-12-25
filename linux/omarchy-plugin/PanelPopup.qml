import QtQuick
import QtQuick.Layouts
import qs.Commons as Commons
import qs.Ui
import "components"
import "."

// The popout under the bar widget. KeyboardPanel gives it real keyboard focus,
// so fields can be typed in and every page works without the pointer.
KeyboardPanel {
    id: root

    property string page: "today"
    property string section: ""
    readonly property var pages: [
        { id: "today", label: "Today" }, { id: "focus", label: "Focus" }, { id: "music", label: "Music" },
        { id: "tasks", label: "Tasks" }, { id: "clips", label: "Clips" }, { id: "server", label: "Server" },
        { id: "settings", label: "Settings" }
    ]

    // One size for every page: switching never moves the card.
    contentWidth: root.fittedContentWidth(Commons.Style.space(460))
    contentHeight: root.fittedContentHeight(Commons.Style.space(500))
    focusTarget: loadedContent ? loadedContent.wanted : null
    // The file chooser is a window of its own; step aside while it is up.
    yielding: Store.picking

    function go(id, what) {
        section = what || ""
        if (page !== id) page = id // the new page shows itself once loaded
        else if (loadedContent) loadedContent.show()
    }
    // Straight to typing a task or note, from anywhere.
    function capture() { go(page === "tasks" ? "tasks" : "today", "capture") }
    function grabKeys() { if (loadedContent) loadedContent.keys.forceActiveFocus() }

    onOpenChanged: {
        Store.openPanels += open ? 1 : -1
        if (open) { Store.tick(); return }
        Store.markNoticesSeen()
        if (loadedContent && loadedContent.current) loadedContent.current.startsIn = null
    }
    Component.onDestruction: if (open) Store.openPanels--

    content: Component {
        Item {
            id: body
            property alias keys: catcher
            readonly property var current: loader.item
            readonly property Item wanted: current && current.startsIn ? current.startsIn : catcher

            function show() {
                const what = root.section
                root.section = ""
                catcher.forceActiveFocus()
                if (what && current && typeof current.open === "function") current.open(what)
            }

            PanelKeyCatcher {
                id: catcher
                anchors.fill: parent

                // Keys belong to a field while it is being typed in.
                readonly property Item focused: catcher.Window.activeFocusItem
                readonly property bool typing: !!focused && focused !== catcher && "cursorPosition" in focused
                blocked: typing

                onCloseRequested: if (!body.current || !body.current.back()) root.close()
                onMoveRequested: (dx, dy) => {
                    if (dx !== 0) body.turn(dx)
                    else if (body.current) body.current.step(dy)
                }
                onActivateRequested: if (body.current) body.current.activate()
                onDeleteRequested: if (body.current) body.current.remove()
                onTabRequested: direction => {
                    const next = (focused || catcher).nextItemInFocusChain(direction > 0)
                    if (next) next.forceActiveFocus(Qt.TabFocusReason)
                }
                onTextKey: (text, modifiers) => {
                    if (body.current && body.current.key(text)) return
                    const n = Number(text)
                    if (n >= 1 && n <= root.pages.length) root.go(root.pages[n - 1].id)
                    else if (text === "c") root.capture()
                    else if (text === "u") Store.undoRemove()
                    else if (text === "r") Store.retryNow()
                }

                ColumnLayout {
                    anchors.fill: parent
                    spacing: Theme.sp(10)

                    // Escape leaves a field first; the next one closes the panel.
                    Keys.onEscapePressed: event => {
                        event.accepted = catcher.typing
                        if (catcher.typing && !(body.current && body.current.back())) catcher.forceActiveFocus()
                    }

                    // Pages
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Repeater {
                            model: root.pages
                            delegate: Item {
                                id: tab
                                required property var modelData
                                required property int index
                                readonly property bool chosen: root.page === modelData.id
                                Layout.fillWidth: true
                                implicitWidth: tabLabel.implicitWidth + Theme.sp(8)
                                implicitHeight: Theme.sp(30)
                                activeFocusOnTab: true
                                Keys.onReturnPressed: root.go(modelData.id)
                                Keys.onSpacePressed: root.go(modelData.id)
                                Accessible.role: Accessible.PageTab
                                Accessible.name: modelData.label
                                Accessible.selected: chosen
                                Rectangle {
                                    anchors.fill: parent
                                    radius: Theme.radius(height)
                                    color: tabMouse.containsMouse || tab.activeFocus ? Theme.hover : "transparent"
                                    border.width: tab.activeFocus ? 1 : 0
                                    border.color: Theme.dim
                                }
                                Label {
                                    id: tabLabel
                                    anchors.centerIn: parent
                                    text: tab.modelData.label
                                    dim: !tab.chosen
                                    font.bold: tab.chosen
                                }
                                Rectangle {
                                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
                                    width: tabLabel.implicitWidth
                                    height: 2
                                    color: Theme.fg
                                    visible: tab.chosen
                                }
                                MouseArea {
                                    id: tabMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.go(tab.modelData.id)
                                }
                            }
                        }
                    }

                    Loader {
                        id: loader
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        source: Qt.resolvedUrl("pages/" + root.page + ".qml")
                        onLoaded: { item.panel = root; body.show() }
                    }

                    // Sync state, or what just happened
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Theme.sp(24)
                        spacing: Theme.sp(8)
                        Label {
                            Layout.fillWidth: true
                            readonly property bool trouble: Store.link === "offline" || Store.link === "unauthorized"
                            dim: !Store.flash && !trouble
                            font.pixelSize: Theme.font.bodySmall
                            Accessible.role: Accessible.StatusBar
                            text: Store.flash ? Store.flash
                                : Store.link === "online" ? (Store.lastSyncAt ? "Synced " + Qt.formatTime(new Date(Store.lastSyncAt), "HH:mm") : "Syncing…")
                                : Store.link === "offline" ? "Offline. Changes are kept here."
                                : Store.link === "unauthorized" ? "Token refused"
                                : Store.link === "setup" ? "Not connected to a server" : "Connecting…"
                        }
                        Action { visible: !!Store.undo; implicitHeight: Theme.sp(24); text: "Undo"; onClicked: Store.undoRemove() }
                        Action { visible: !Store.flash && Store.link === "offline"; implicitHeight: Theme.sp(24); text: "Retry now"; onClicked: Store.retryNow() }
                        Action { visible: !Store.flash && (Store.link === "setup" || Store.link === "unauthorized") && root.page !== "settings"; implicitHeight: Theme.sp(24); text: "Connect"; onClicked: root.go("settings") }
                        Label {
                            visible: !Store.flash && (Store.online || Store.link === "connecting")
                            dim: true
                            font.pixelSize: Theme.font.bodySmall
                            text: body.current ? body.current.hint : ""
                        }
                    }
                }
            }

            function turn(dx) {
                const at = root.pages.findIndex(p => p.id === root.page)
                const next = Math.max(0, Math.min(root.pages.length - 1, at + dx))
                if (next !== at) root.go(root.pages[next].id)
            }
        }
    }
}
