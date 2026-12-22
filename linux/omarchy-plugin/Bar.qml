import QtQuick
import QtQuick.Layouts

Item {
    id: root

    // Injected by omarchy-shell
    property var bar
    property string moduleName
    property var settings
    property bool popupOpen: false

    function close() { popupOpen = false }

    readonly property color fg: bar ? bar.foreground : "#e6e6e6"
    readonly property color bg: bar ? bar.background : "#1b1b1f"

    implicitWidth: pill.implicitWidth
    implicitHeight: bar ? bar.barSize : 26

    Store {
        id: storeObj
    }

    Rectangle {
        id: pill
        anchors.centerIn: parent
        implicitHeight: Math.min(root.height - 4, 24)
        implicitWidth: Math.max(24, row.implicitWidth + 16)
        height: implicitHeight
        width: implicitWidth
        radius: height / 2
        color: {
            const c = root.bg
            return (c && c.a !== undefined && c.a > 0.2) ? Qt.rgba(c.r, c.g, c.b, 0.85) : Qt.rgba(1, 1, 1, 0.08)
        }
        border.width: 1
        border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.14)

        RowLayout {
            id: row
            anchors.centerIn: parent
            spacing: 5

            Rectangle {
                implicitWidth: 7
                implicitHeight: 7
                radius: 4
                color: {
                    const s = storeObj
                    if (s.unseenCount > 0) {
                        const n = s.notices.length > 0 ? s.notices[0] : null
                        return (n && n.level === "alert") ? "#ef4444" : "#f59e0b"
                    }
                    if (s.focusRunning) return root.fg
                    if (s.nowStatus === "Playing") return root.fg
                    return Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.35)
                }
            }

            Text {
                textFormat: Text.PlainText
                visible: storeObj.focusRunning || storeObj.nowStatus === "Playing"
                text: storeObj.focusRunning
                    ? (Math.floor(storeObj.focusRemaining / 60) + ":" + String(storeObj.focusRemaining % 60).padStart(2, "0"))
                    : (storeObj.nowTitle || "Now Playing")
                color: root.fg
                font.family: root.bar ? root.bar.fontFamily : "monospace"
                font.pixelSize: 11
                font.weight: Font.Medium
                elide: Text.ElideRight
                Layout.maximumWidth: 150
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: function(mouse) {
            if (mouse.button === Qt.LeftButton) {
                root.popupOpen = !root.popupOpen
                if (root.popupOpen) storeObj.markNoticesSeen()
            } else {
                storeObj.syncNow()
            }
        }
        hoverEnabled: true
        onEntered: if (root.bar && root.bar.showTooltip) root.bar.showTooltip(root, "Panel — click to open")
        onExited: if (root.bar && root.bar.hideTooltip) root.bar.hideTooltip(root)
    }

    PanelPopup {
        id: popup
        store: storeObj
        barRoot: root
    }
}
