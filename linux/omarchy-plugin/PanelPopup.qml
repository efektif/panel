import QtQuick
import QtQuick.Layouts
import Quickshell

// Popout anchored to the bar widget; follows the Omarchy theme tokens.
PopupWindow {
    id: root
    property var store
    property var barRoot
    property string page: "nowplaying"
    property color fg: barRoot && barRoot.bar ? barRoot.bar.foreground : "#e8e8e8"
    property color bg: {
        const c = barRoot && barRoot.bar ? barRoot.bar.background : null
        if (c && c.a !== undefined && c.a > 0.35) return Qt.rgba(c.r, c.g, c.b, 0.97)
        return Qt.rgba(0.09, 0.09, 0.11, 0.97)
    }
    property string mono: barRoot && barRoot.bar ? barRoot.bar.fontFamily : "monospace"

    anchor.window: barRoot ? barRoot.Window.window : null
    anchor.rect: barRoot ? function() {
        const p = barRoot.mapToItem(null, 0, 0)
        return Qt.rect(p.x, p.y, barRoot.width, barRoot.height)
    }() : Qt.rect(0, 0, 0, 0)

    implicitWidth: 400
    implicitHeight: 470
    visible: false
    color: "transparent"

    readonly property var pages: [
        { id: "nowplaying", label: "Now" },
        { id: "today", label: "Today" },
        { id: "tasks", label: "Tasks" },
        { id: "notes", label: "Notes" },
        { id: "focus", label: "Focus" },
        { id: "usage", label: "Usage" },
        { id: "system", label: "System" },
        { id: "server", label: "Server" },
        { id: "shelf", label: "Shelf" },
        { id: "settings", label: "Settings" }
    ]

    Rectangle {
        anchors.fill: parent
        anchors.margins: 6
        radius: 14
        color: root.bg
        border.width: 1
        border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.14)

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 10
            spacing: 8

            // Tabs
            ListView {
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                orientation: ListView.Horizontal
                spacing: 3
                clip: true
                model: root.pages
                delegate: Rectangle {
                    required property var modelData
                    width: tabText.implicitWidth + 16
                    height: 26
                    radius: 8
                    color: root.page === modelData.id ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.16) : "transparent"
                    Text {
                        id: tabText
                        anchors.centerIn: parent
                        text: modelData.label
                        color: root.page === modelData.id ? root.fg : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.55)
                        font.family: root.mono
                        font.pixelSize: 11
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.page = modelData.id
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.1) }

            // Page
            Loader {
                id: pageLoader
                Layout.fillWidth: true
                Layout.fillHeight: true
                source: "pages/" + root.page + ".qml"
                onLoaded: bindPage()
                onSourceChanged: bindPage()

                function bindPage() {
                    if (!item) return
                    item.store = root.store
                    item.fg = root.fg
                    item.mono = root.mono
                    item.popup = root
                }
            }

            // Footer
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Rectangle {
                    width: 7; height: 7; radius: 4
                    color: root.store && root.store.connected ? "#22c55e" : (root.store && root.store.lastError ? "#ef4444" : "#eab308")
                }
                Text {
                    Layout.fillWidth: true
                    text: root.store ? (root.store.connected ? "Synced · " + root.store.deviceId.slice(0, 12) : (root.store.lastError || "Connecting…")) : ""
                    color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.45)
                    font.family: root.mono
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }
                Rectangle {
                    width: 22; height: 22; radius: 11
                    color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)
                    Text { anchors.centerIn: parent; text: "×"; color: root.fg; font.pixelSize: 13 }
                    MouseArea { anchors.fill: parent; onClicked: root.visible = false }
                }
            }
        }
    }
}
