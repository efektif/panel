import QtQuick
import QtQuick.Layouts
import qs.Commons as Commons
import qs.Ui

// Popout anchored to the bar widget; follows the Omarchy theme tokens.
PopupCard {
    id: root
    property var store
    property var barRoot
    property string page: "nowplaying"
    property color fg: Commons.Color.popups.text
    property string mono: Commons.Style.font.family

    anchorItem: barRoot || null
    bar: (barRoot && barRoot.bar) ? barRoot.bar : null
    owner: barRoot || null
    open: barRoot ? barRoot.popupOpen : false
    contentWidth: root.fittedContentWidth(Commons.Style.space(400))
    contentHeight: root.fittedContentHeight(Commons.Style.space(460))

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

    ColumnLayout {
        width: parent.width
        height: root.contentHeight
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
                    textFormat: Text.PlainText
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

        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.1) }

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
                implicitWidth: 7; implicitHeight: 7; radius: 4
                color: root.store && root.store.connected ? "#22c55e" : (root.store && root.store.lastError ? "#ef4444" : "#eab308")
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.store ? (root.store.connected ? "Synced · " + root.store.deviceId.slice(0, 12) : (root.store.lastError || "Connecting…")) : ""
                color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.45)
                font.family: root.mono
                font.pixelSize: 10
                elide: Text.ElideRight
            }
            Rectangle {
                implicitWidth: 22; implicitHeight: 22; radius: 11
                color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)
                Text { anchors.centerIn: parent; textFormat: Text.PlainText; text: "×"; color: root.fg; font.pixelSize: 13 }
                MouseArea { anchors.fill: parent; onClicked: if (root.barRoot) root.barRoot.close() }
            }
        }
    }
}
