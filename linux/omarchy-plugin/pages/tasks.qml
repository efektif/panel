import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import "../components"
import "../lib/format.js" as Format
import ".."

Page {
    id: page
    property string section: "tasks"
    property var editing: null // the open note
    readonly property var list: section === "tasks" ? taskList : noteList
    hint: editing ? "esc save and go back" : bar.field.activeFocus ? bar.hint : section === "tasks" ? "n new · enter done · p pin · x delete" : "n new · c quick note · enter open · x delete"

    function open(what) { if (what === "capture") startCapture() }
    function startCapture() { if (editing) closeNote(); startsIn = bar.field; bar.field.forceActiveFocus() }
    function step(dy) { if (editing) return false; list.step(dy); return true }
    function activate() {
        if (editing || !list.selected) return false
        if (section === "tasks") toggle(list.selected)
        else openNote(list.selected)
        return true
    }
    function remove() {
        if (editing || !list.selected) return false
        Store.removeRecord(list.selected, section === "tasks" ? "Task" : "Note")
        return true
    }
    function key(text) {
        if (editing) return false
        if (text === "n") { if (section === "tasks") startCapture(); else newNote() }
        else if (text === "p" && list.selected) pin(list.selected)
        else if (text === "t") section = section === "tasks" ? "notes" : "tasks"
        else return false
        return true
    }
    function back() {
        if (editing) closeNote()
        else if (bar.busy) { bar.clear(); startsIn = null; page.panel.grabKeys() }
        else return false
        return true
    }

    function toggle(task) { Store.patchRecord(task, { done: !task.data.done }) }
    function pin(rec) { Store.patchRecord(rec, { pinned: !rec.data.pinned }) }

    function newNote() { openNote({ id: "", kind: "note", data: { title: "", body: "", pinned: false } }) }
    function openNote(note) {
        editing = note
        titleField.text = note.data.title || ""
        bodyField.text = note.data.body || ""
        if (note.data.title) bodyField.forceActiveFocus()
        else titleField.forceActiveFocus()
    }
    // Saves as you type; an empty new note is never written.
    function saveNote() {
        saveTimer.stop()
        if (!editing) return
        const title = titleField.text, body = bodyField.text
        const latest = Store.records[editing.id]
        if (!editing.id && !title.trim() && !body.trim()) return
        if (latest && !latest.deleted && latest.data.title === title && latest.data.body === body) return
        editing = Store.saveRecord("note", editing.id || null, Object.assign({}, latest && !latest.deleted ? latest.data : editing.data, { title: title, body: body }))
    }
    function closeNote() {
        saveNote()
        editing = null
        page.panel.grabKeys()
    }
    Timer { id: saveTimer; interval: 800; onTriggered: page.saveNote() }
    Component.onDestruction: saveNote()

    ColumnLayout {
        anchors.fill: parent
        visible: !page.editing
        spacing: Theme.sp(8)

        RowLayout {
            Layout.fillWidth: true
            Segments {
                value: page.section
                options: [{ value: "tasks", label: "Tasks" }, { value: "notes", label: "Notes" }]
                onChanged: value => page.section = value
            }
            Item { Layout.fillWidth: true }
            Label { dim: true; text: page.section === "tasks" ? Store.openTasks + " open" : String(Store.notes.length) }
            Action { visible: page.section === "notes"; text: "New note"; onClicked: page.newNote() }
        }

        // The switch above already says whether this adds a task or a note.
        CaptureBar {
            id: bar
            Layout.fillWidth: true
            choosable: false
            kind: page.section === "tasks" ? "task" : "note"
            placeholder: kind === "task" ? "Add a task, end with ! for high priority" : "Add a quick note"
            onChosen: kind => page.section = kind === "task" ? "tasks" : "notes"
        }

        Rows {
            id: taskList
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: page.section === "tasks"
            items: Store.tasks
            empty: "No tasks. Press n to add one."
            delegate: ListRow {
                id: taskRow
                required property var modelData
                required property int index
                readonly property bool done: !!modelData.data.done
                width: ListView.view.width
                current: ListView.isCurrentItem
                name: (done ? "Completed: " : "") + modelData.data.title
                onClicked: page.toggle(modelData)
                RowLayout {
                    anchors.fill: parent
                    spacing: Theme.sp(6)
                    Label { text: taskRow.done ? "\u{f05e0}" : "\u{f0766}"; dim: taskRow.done; font.pixelSize: Theme.font.icon }
                    Label {
                        Layout.fillWidth: true
                        text: Format.oneLine(taskRow.modelData.data.title) || "Untitled"
                        dim: taskRow.done
                        font.strikeout: taskRow.done
                    }
                    Queued { record: taskRow.modelData }
                    Label {
                        visible: !!taskRow.modelData.data.due && !taskRow.done
                        readonly property bool late: (taskRow.modelData.data.due || 0) < Store.minute
                        text: taskRow.modelData.data.due ? (late ? "Overdue " : "") + Qt.formatDate(new Date(taskRow.modelData.data.due), "d MMM") : ""
                        color: late ? Theme.alert : Theme.dim
                    }
                    Label { visible: taskRow.modelData.data.priority === "high" && !taskRow.done; text: "High"; font.bold: true }
                    Action { iconText: taskRow.modelData.data.pinned ? "\u{f0403}" : "\u{f0931}"; tooltipText: taskRow.modelData.data.pinned ? "Unpin task" : "Pin task"; onClicked: page.pin(taskRow.modelData) }
                    Action { iconText: "\u{f09e7}"; tooltipText: "Delete task"; onClicked: Store.removeRecord(taskRow.modelData, "Task") }
                }
            }
        }

        Rows {
            id: noteList
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: page.section === "notes"
            items: Store.notes
            empty: "No notes. Press n to write one."
            delegate: ListRow {
                id: noteRow
                required property var modelData
                required property int index
                readonly property string firstLine: Format.oneLine(modelData.data.body)
                width: ListView.view.width
                implicitHeight: Theme.sp(46)
                current: ListView.isCurrentItem
                name: modelData.data.title || firstLine
                onClicked: page.openNote(modelData)
                RowLayout {
                    anchors.fill: parent
                    spacing: Theme.sp(6)
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label { Layout.fillWidth: true; text: Format.oneLine(noteRow.modelData.data.title) || noteRow.firstLine || "Untitled"; font.bold: true }
                        Label { Layout.fillWidth: true; visible: !!noteRow.modelData.data.title && text !== ""; dim: true; text: noteRow.firstLine; font.pixelSize: Theme.font.bodySmall }
                    }
                    Queued { record: noteRow.modelData }
                    Label { dim: true; text: Format.ago(noteRow.modelData.updatedAt, Store.minute); font.pixelSize: Theme.font.bodySmall }
                    Action { iconText: noteRow.modelData.data.pinned ? "\u{f0403}" : "\u{f0931}"; tooltipText: noteRow.modelData.data.pinned ? "Unpin note" : "Pin note"; onClicked: page.pin(noteRow.modelData) }
                    Action { iconText: "\u{f09e7}"; tooltipText: "Delete note"; onClicked: Store.removeRecord(noteRow.modelData, "Note") }
                }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        visible: !!page.editing
        spacing: Theme.sp(8)
        RowLayout {
            Layout.fillWidth: true
            Action { iconText: "\u{f0141}"; text: "Notes"; onClicked: page.closeNote() }
            Item { Layout.fillWidth: true }
            Action {
                visible: !!page.editing && page.editing.id !== ""
                text: "Delete note"
                onClicked: {
                    const note = Store.records[page.editing.id]
                    saveTimer.stop()
                    page.editing = null
                    Store.removeRecord(note, "Note")
                    page.panel.grabKeys()
                }
            }
        }
        Field {
            id: titleField
            Layout.fillWidth: true
            placeholderText: "Title"
            maximumLength: 300
            font.bold: true
            onTextEdited: saveTimer.restart()
            onAccepted: bodyField.forceActiveFocus()
        }
        Controls.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Controls.TextArea {
                id: bodyField
                textFormat: TextEdit.PlainText
                placeholderText: "Write a note"
                placeholderTextColor: Theme.dim
                color: Theme.fg
                selectionColor: Theme.track
                selectedTextColor: Theme.fg
                font.family: Theme.family
                font.pixelSize: Theme.font.body
                wrapMode: TextEdit.Wrap
                onTextChanged: if (activeFocus) saveTimer.restart()
                background: Rectangle { color: "transparent"; radius: Theme.radius(Theme.rowHeight); border.width: 1; border.color: bodyField.activeFocus ? Theme.dim : Theme.line }
            }
        }
    }
}
