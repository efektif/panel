import PanelCore
import SwiftUI

struct TaskLabel: View {
    let task: SyncRecord
    let now: Int64
    let sync: SyncManager

    var body: some View {
        let done = task.flag("done")
        Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? Ink.dim : Ink.text).frame(width: 18)
        Text(Format.oneLine(task.text("title")).isEmpty ? "Untitled" : Format.oneLine(task.text("title")))
            .font(.body13).foregroundStyle(done ? Ink.dim : Ink.text).strikethrough(done).lineLimit(1)
        Spacer(minLength: 8)
        Queued(record: task, sync: sync)
        if !done {
            if let due = task.number("due") {
                let late = due < now
                Text((late ? "Overdue " : "") + Date(timeIntervalSince1970: Double(due) / 1000).formatted(.dateTime.day().month(.abbreviated)))
                    .font(.small11).foregroundStyle(late ? Ink.alert : Ink.dim)
            }
            if task.text("priority") == "high" { Text("High").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.text) }
        }
    }
}

struct TasksPage: View {
    @ObservedObject var model: PanelModel
    @FocusState private var field: PanelField?

    var body: some View {
        Group {
            if model.note != nil { editor } else { lists }
        }
        .onAppear { moveFocus() }
        .onChange(of: model.wantsField) { moveFocus() }
        // Someone else's Escape already closed the note: drop the caret with it.
        .onChange(of: model.note == nil) { _, closed in if closed { field = nil } }
    }

    private func moveFocus() {
        guard let wanted = model.wantsField, [.noteTitle, .noteBody].contains(wanted) else { return }
        model.wantsField = nil
        // The field may only just be appearing.
        DispatchQueue.main.async { field = wanted }
    }

    private var lists: some View {
        VStack(spacing: 8) {
            HStack {
                Segments(model.tasksSection) { model.tasksSection = $0 }
                Spacer()
                if model.tasksSection == .notes { PanelButton("New note") { model.openNote(nil) } }
                else { Text("\(model.sync.tasks.filter { !$0.flag("done") }.count) open").font(.body13).foregroundStyle(Ink.dim).monospacedDigit() }
            }
            // The switch above already says whether this adds a task or a note.
            CaptureBar(model: model, choosable: false)
            if model.tasksSection == .tasks { taskList } else { noteList }
        }
    }

    private var taskList: some View {
        Rows(selected: model.selected) {
            if model.sync.tasks.isEmpty { EmptyNote("No tasks. Press N to add one.") }
            ForEach(model.sync.tasks) { task in
                let title = task.text("title")
                Row(selected: model.selected == task.id, name: task.flag("done") ? "Reopen \(title)" : "Complete \(title)", action: { model.toggleDone(task) }) {
                    TaskLabel(task: task, now: model.now, sync: model.sync)
                } extra: {
                    IconButton(task.pinned ? "pin.fill" : "pin", task.pinned ? "Unpin task" : "Pin task") { model.togglePin(task) }
                    IconButton("trash", "Delete task") { model.workspace.remove(task, "Task") }
                }
            }
        }
    }

    private var noteList: some View {
        Rows(selected: model.selected) {
            if model.sync.notes.isEmpty { EmptyNote("No notes. Press N to write one.") }
            ForEach(model.sync.notes) { note in
                let title = Format.oneLine(note.text("title")), first = Format.oneLine(note.text("body"))
                let heading = !title.isEmpty ? title : !first.isEmpty ? first : "Untitled"
                Row(selected: model.selected == note.id, name: "Open \(heading)", action: { model.openNote(note) }) {
                    TwoLines(title: heading, detail: [title.isEmpty ? "" : first, Format.ago(note.updatedAt, now: model.now)].filter { !$0.isEmpty }.joined(separator: " · "))
                    Spacer(minLength: 8)
                    Queued(record: note, sync: model.sync)
                } extra: {
                    IconButton(note.pinned ? "pin.fill" : "pin", note.pinned ? "Unpin note" : "Pin note") { model.togglePin(note) }
                    IconButton("trash", "Delete note") { model.workspace.remove(note, "Note") }
                }
            }
        }
    }

    private var editor: some View {
        VStack(spacing: 8) {
            HStack {
                Button { model.closeNote() } label: { Label("Notes", systemImage: "chevron.left") }.buttonStyle(PanelButtonStyle())
                Spacer()
                if model.note?.id.isEmpty == false { PanelButton("Delete note") { model.deleteOpenNote() } }
            }
            TextField("Title", text: $model.noteTitle, prompt: prompt("Title"))
                .textFieldStyle(FieldStyle()).focused($field, equals: .noteTitle).onSubmit { field = .noteBody }
            TextEditor(text: $model.noteBody)
                .font(.body13).foregroundStyle(Ink.text).scrollContentBackground(.hidden)
                .focused($field, equals: .noteBody)
                .accessibilityLabel("Note text")
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 7).fill(Ink.hover))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(field == .noteBody ? Ink.text : Ink.line, lineWidth: 1))
        }
        .onChange(of: model.noteTitle) { model.noteEdited() }
        .onChange(of: model.noteBody) { model.noteEdited() }
    }
}
