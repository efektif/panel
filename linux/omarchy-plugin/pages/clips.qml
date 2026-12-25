import QtQuick
import QtQuick.Layouts
import "../components"
import "../lib/format.js" as Format
import ".."

Page {
    id: page
    property string section: "snippets"
    property int uses: 1
    readonly property var shown: {
        const q = filter.text.trim().toLowerCase()
        return q ? Store.clips.filter(c => c.data.text.toLowerCase().indexOf(q) !== -1) : Store.clips
    }
    readonly property bool dropLive: !!Store.drop && Store.drop.until > Store.minute && Store.dropped.length < Store.drop.uses
    hint: section === "snippets" ? "enter copy · p pin · x redact · / filter" : section === "files" ? "enter save or open · a add" : ""

    function open(what) { if (what) section = what }
    function step(dy) {
        if (section === "drop") return false
        const list = section === "snippets" ? clipList : fileList
        list.step(dy)
        return true
    }
    function activate() {
        const row = section === "snippets" ? clipList.currentItem : section === "files" ? fileList.currentItem : null
        if (row && row.remover.asking === true) row.remover.clicked()
        else if (section === "snippets" && clipList.selected) copy(clipList.selected)
        else if (section === "files" && fileList.selected) Store.downloadFile(fileList.selected)
        else return false
        return true
    }
    // Redacting cannot be undone, so the key arms the row's own confirm button.
    function remove() {
        const row = section === "snippets" ? clipList.currentItem : section === "files" ? fileList.currentItem : null
        if (!row) return false
        row.remover.clicked()
        return true
    }
    function key(text) {
        if (text === "/" && section === "snippets") filter.forceActiveFocus()
        else if (text === "p" && section === "snippets" && clipList.selected) pin(clipList.selected)
        else if (text === "a" && section === "files") Store.pickFiles()
        else if (text === "t") section = section === "snippets" ? "files" : section === "files" ? "drop" : "snippets"
        else return false
        return true
    }
    function back() {
        if (section !== "snippets" || filter.text === "") return false
        filter.text = ""
        return true
    }
    function copy(clip) { Store.copyText(clip.data.text) }
    function pin(clip) { Store.patchRecord(clip, { pinned: !clip.data.pinned }) }

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.sp(8)

        RowLayout {
            Layout.fillWidth: true
            Segments {
                value: page.section
                options: [{ value: "snippets", label: "Snippets" }, { value: "files", label: "Files" }, { value: "drop", label: "Phone Drop" }]
                onChanged: value => page.section = value
            }
            Item { Layout.fillWidth: true }
            Label {
                dim: true
                visible: page.section !== "drop"
                text: page.section === "files" ? String(Store.files.length)
                    : Store.clips.length + (Store.license ? " of " + Store.license.clipboardLimit : "")
            }
        }

        // Snippets
        RowLayout {
            Layout.fillWidth: true
            visible: page.section === "snippets"
            spacing: Theme.sp(6)
            Field {
                id: filter
                Layout.fillWidth: true
                placeholderText: "Filter snippets"
                onAccepted: { page.panel.grabKeys(); clipList.step(1) }
            }
            ConfirmAction {
                label: "Clear unpinned"
                question: "Clear them?"
                enabled: Store.clips.some(c => !c.data.pinned)
                onConfirmed: Store.clearClips()
            }
        }
        Rows {
            id: clipList
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: page.section === "snippets"
            items: page.shown
            empty: filter.text ? "No snippet contains that text."
                : Store.captureClips ? "Copied text appears here and on your other devices. Passwords from password managers are skipped."
                : "Clipboard history is off. Turn it on in Settings."
            delegate: ListRow {
                id: clipRow
                required property var modelData
                required property int index
                property alias remover: redact
                width: ListView.view.width
                implicitHeight: Theme.sp(42)
                current: ListView.isCurrentItem
                name: "Copy " + Format.oneLine(modelData.data.text).slice(0, 80)
                onClicked: page.copy(modelData)
                RowLayout {
                    anchors.fill: parent
                    spacing: Theme.sp(4)
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label { Layout.fillWidth: true; text: Format.oneLine(clipRow.modelData.data.text) }
                        Label {
                            Layout.fillWidth: true
                            dim: true
                            font.pixelSize: Theme.font.bodySmall
                            text: (clipRow.modelData.data.source ? clipRow.modelData.data.source + " · " : "") + Format.ago(clipRow.modelData.updatedAt, Store.minute)
                        }
                    }
                    Action { iconText: clipRow.modelData.data.pinned ? "\u{f0403}" : "\u{f0931}"; tooltipText: clipRow.modelData.data.pinned ? "Unpin snippet" : "Pin snippet"; onClicked: page.pin(clipRow.modelData) }
                    ConfirmAction { id: redact; icon: "\u{f06d1}"; name: "Redact on every device"; question: "Redact?"; onConfirmed: Store.redactClip(clipRow.modelData) }
                }
            }
        }

        // Files
        RowLayout {
            Layout.fillWidth: true
            visible: page.section === "files"
            Label { Layout.fillWidth: true; dim: true; text: Store.transfer || "Up to 10 MB each, kept for 24 hours" }
            Action { text: "Add files"; enabled: Store.online && !Store.picking; onClicked: Store.pickFiles() }
        }
        Rows {
            id: fileList
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: page.section === "files"
            items: Store.files
            empty: Store.filesKnown ? "The shelf is empty. Add a file here, or send one from your phone with Phone Drop." : "Files load once the server is reachable."
            delegate: ListRow {
                id: fileRow
                required property var modelData
                required property int index
                property alias remover: eraser
                readonly property bool here: !!Store.saved[modelData.id]
                width: ListView.view.width
                implicitHeight: Theme.sp(42)
                current: ListView.isCurrentItem
                name: (here ? "Open " : "Save ") + modelData.name
                onClicked: Store.downloadFile(modelData)
                RowLayout {
                    anchors.fill: parent
                    spacing: Theme.sp(4)
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label { Layout.fillWidth: true; text: fileRow.modelData.name; elide: Text.ElideMiddle }
                        Label {
                            Layout.fillWidth: true
                            dim: true
                            font.pixelSize: Theme.font.bodySmall
                            text: Format.bytes(fileRow.modelData.sizeBytes) + " · expires in " + Format.until(fileRow.modelData.expiresAt - Store.minute)
                        }
                    }
                    Action { text: fileRow.here ? "Open" : "Save"; onClicked: Store.downloadFile(fileRow.modelData) }
                    ConfirmAction { id: eraser; icon: "\u{f09e7}"; name: "Delete file"; question: "Delete?"; onConfirmed: Store.deleteFile(fileRow.modelData.id) }
                }
            }
        }

        // Phone Drop
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: page.section === "drop"
            spacing: Theme.sp(10)

            Item { Layout.fillHeight: true }
            QrCode {
                Layout.alignment: Qt.AlignHCenter
                visible: page.dropLive
                implicitWidth: Theme.sp(220)
                implicitHeight: Theme.sp(220)
                text: page.dropLive ? Store.drop.url : ""
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                color: Store.dropError ? Theme.alert : Theme.fg
                text: Store.dropError ? Store.dropError
                    : page.dropLive ? "Scan with your phone's camera"
                    : Store.dropped.length > 0 ? ""
                    : Store.drop ? "That link has expired."
                    : "Send files from a phone on your private network. No app needed."
                visible: text !== ""
            }
            Label {
                Layout.alignment: Qt.AlignHCenter
                visible: page.dropLive
                dim: true
                text: page.dropLive ? "Expires in " + Format.clock((Store.drop.until - ticker.now) / 1000) + " · " + Store.dropped.length + " of " + Store.drop.uses + (Store.drop.uses === 1 ? " file" : " files") : ""
            }
            Repeater {
                model: Store.dropped.slice(0, 4)
                delegate: ListRow {
                    id: arrival
                    required property var modelData
                    Layout.fillWidth: true
                    name: "Save " + modelData.name
                    onClicked: Store.downloadFile(modelData)
                    RowLayout {
                        anchors.fill: parent
                        spacing: Theme.sp(8)
                        Label { text: "\u{f05e0}"; font.pixelSize: Theme.font.icon }
                        Label { Layout.fillWidth: true; text: "Received " + arrival.modelData.name; elide: Text.ElideMiddle }
                        Action { text: Store.saved[arrival.modelData.id] ? "Open" : "Save"; onClicked: Store.downloadFile(arrival.modelData) }
                    }
                }
            }
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                visible: page.dropLive
                spacing: Theme.sp(8)
                Action { text: "Copy link"; onClicked: Store.copyText(Store.drop.url, true) }
                Action { text: "Create new link"; enabled: !Store.dropBusy; onClicked: Store.createDrop(page.uses) }
            }
            ColumnLayout {
                Layout.alignment: Qt.AlignHCenter
                visible: !page.dropLive
                spacing: Theme.sp(10)
                Segments {
                    Layout.alignment: Qt.AlignHCenter
                    value: String(page.uses)
                    options: [{ value: "1", label: "1 file" }, { value: "5", label: "5 files" }, { value: "10", label: "10 files" }]
                    onChanged: value => page.uses = Number(value)
                }
                Action {
                    Layout.alignment: Qt.AlignHCenter
                    primary: true
                    text: Store.dropBusy ? "Creating link…" : "Drop from phone"
                    enabled: Store.online && !Store.dropBusy
                    onClicked: Store.createDrop(page.uses)
                }
                Label { Layout.alignment: Qt.AlignHCenter; dim: true; font.pixelSize: Theme.font.bodySmall; text: "10 MB per file. The link lasts 5 minutes." }
            }
            Item { Layout.fillHeight: true }
        }
    }

    Timer {
        id: ticker
        property real now: Date.now()
        interval: 500
        repeat: true
        triggeredOnStart: true
        running: page.section === "drop" && page.dropLive
        onTriggered: now = Date.now()
    }
}
