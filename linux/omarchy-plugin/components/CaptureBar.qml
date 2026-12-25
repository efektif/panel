import QtQuick
import QtQuick.Layouts
import ".."
import "."

// One line in, one task or note out. Enter saves and stays for the next one,
// Ctrl+T switches between task and note, and the page's back() handles Escape.
RowLayout {
    id: root
    property string kind: "task"
    property bool choosable: true
    property string placeholder: kind === "task" ? "Add a task" : "Add a note"
    readonly property Item field: entry
    readonly property bool busy: entry.activeFocus || entry.text !== ""
    readonly property string hint: "enter save · esc cancel · ctrl+t " + (kind === "task" ? "note" : "task")
    signal chosen(string kind)

    function save() { if (Store.capture(kind, entry.text)) entry.text = ""; entry.forceActiveFocus() }
    function clear() { entry.text = "" }

    spacing: Theme.sp(6)

    Segments {
        visible: root.choosable
        value: root.kind
        options: [{ value: "task", label: "Task" }, { value: "note", label: "Note" }]
        onChanged: value => root.chosen(value)
    }
    Field {
        id: entry
        Layout.fillWidth: true
        placeholderText: root.placeholder
        Accessible.name: root.kind === "task" ? "New task" : "New note"
        maximumLength: 500
        onAccepted: root.save()
        Keys.onPressed: event => {
            if (event.key !== Qt.Key_T || !(event.modifiers & Qt.ControlModifier)) return
            root.chosen(root.kind === "task" ? "note" : "task")
            event.accepted = true
        }
    }
    Action { text: "Save"; name: root.kind === "task" ? "Save task" : "Save note"; enabled: entry.text.trim() !== ""; onClicked: root.save() }
}
