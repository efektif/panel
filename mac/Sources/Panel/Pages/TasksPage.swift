import SwiftUI

struct TasksPage: View {
    @ObservedObject var model: PanelModel
    @State private var newTitle = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PageHeader(title: "Tasks", subtitle: "\(openTasks.count) open")
            HStack(spacing: 6) {
                TextField("Add a task…", text: $newTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
                    .onSubmit(add)
                Button(action: add) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(tasks) { task in
                        taskRow(task)
                    }
                    if tasks.isEmpty {
                        Text("No tasks yet.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).padding(.top, 20)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
            }
        }
        .padding(.bottom, 8)
    }

    private var tasks: [SyncRecord] {
        model.store.records(kind: "task").sorted {
            let d0 = ($0.data["done"] as? Bool) ?? false
            let d1 = ($1.data["done"] as? Bool) ?? false
            if d0 != d1 { return !d0 }
            return $0.updatedAt > $1.updatedAt
        }
    }
    private var openTasks: [SyncRecord] { tasks.filter { ($0.data["done"] as? Bool) == false } }

    private func add() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        model.sync.save(kind: "task", data: ["title": title, "done": false, "priority": "normal", "due": NSNull()])
        newTitle = ""
    }

    private func toggle(_ t: SyncRecord) {
        var data = t.data
        data["done"] = !((data["done"] as? Bool) ?? false)
        model.sync.save(kind: "task", id: t.id, data: data)
    }

    private func taskRow(_ t: SyncRecord) -> some View {
        let done = (t.data["done"] as? Bool) ?? false
        return HStack(spacing: 9) {
            Button { toggle(t) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(done ? Color.accentColor : Color.white.opacity(0.5))
            }
            .buttonStyle(.plain)
            Text((t.data["title"] as? String) ?? "Untitled")
                .font(.system(size: 12))
                .foregroundStyle(done ? .white.opacity(0.4) : .white.opacity(0.95))
                .strikethrough(done)
                .lineLimit(2)
            Spacer()
            Button { model.sync.delete(kind: "task", id: t.id) } label: {
                Image(systemName: "trash").font(.system(size: 10)).foregroundStyle(.white.opacity(0.35))
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
    }
}
