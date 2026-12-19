import SwiftUI

struct NotesPage: View {
    @ObservedObject var model: PanelModel
    @State private var selectedId: String?
    @State private var title = ""
    @State private var bodyText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PageHeader(title: "Notes", subtitle: "\(notes.count) saved", action: newNote, actionSymbol: "plus")
            if let selectedId, notes.contains(where: { $0.id == selectedId }) {
                editor.padding(.horizontal, 14)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(notes) { note in
                            Button { open(note) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text((note.data["title"] as? String)?.isEmpty == false ? (note.data["title"] as? String)! : "Untitled")
                                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                                    Text((note.data["body"] as? String) ?? "")
                                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(9)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.06)))
                            }
                            .buttonStyle(.plain)
                        }
                        if notes.isEmpty {
                            Text("No notes yet. Tap + to write one.")
                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).padding(.top, 20)
                        }
                    }
                    .padding(.horizontal, 14)
                }
            }
        }
        .padding(.bottom, 8)
    }

    private var notes: [SyncRecord] {
        model.store.records(kind: "note").sorted { $0.updatedAt > $1.updatedAt }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    save()
                    selectedId = nil
                } label: {
                    Label("Back", systemImage: "chevron.left").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                Spacer()
                Button("Delete") {
                    if let id = selectedId { model.sync.delete(kind: "note", id: id) }
                    selectedId = nil
                }
                .font(.system(size: 11))
                .foregroundStyle(.red.opacity(0.9))
                .buttonStyle(.plain)
            }
            TextField("Title", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
            TextEditor(text: $bodyText)
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 180)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
            HStack {
                Spacer()
                Button("Save") { save() }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }

    private func newNote() {
        title = ""
        bodyText = ""
        selectedId = ""
        // create immediately so the editor has a record
        let rec = model.sync.save(kind: "note", data: ["title": "", "body": ""])
        selectedId = rec.id
    }

    private func open(_ note: SyncRecord) {
        selectedId = note.id
        title = (note.data["title"] as? String) ?? ""
        bodyText = (note.data["body"] as? String) ?? ""
    }

    private func save() {
        guard let id = selectedId, !id.isEmpty else { return }
        model.sync.save(kind: "note", id: id, data: ["title": title, "body": bodyText])
    }
}
