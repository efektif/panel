import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ShelfPage: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var shelf = ShelfService.shared
    @State private var targeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                PageHeader(title: "Shelf", subtitle: "files stay on their machine")
                dropZone
                if !shelf.items.isEmpty {
                    VStack(spacing: 5) {
                        ForEach(shelf.items) { item in
                            HStack(spacing: 8) {
                                Image(systemName: "doc.fill").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                                    Text("\(formatBytes(Double(item.size))) · \(item.deviceId == model.sync.deviceId ? "this Mac" : item.deviceId.prefix(8))")
                                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                                }
                                Spacer()
                                if item.localURL != nil {
                                    Button { shelf.reveal(item) } label: {
                                        Image(systemName: "folder").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                                    }.buttonStyle(.plain)
                                    Button { shelf.remove(item) } label: {
                                        Image(systemName: "trash").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
                                    }.buttonStyle(.plain)
                                } else {
                                    Image(systemName: "icloud.and.arrow.down").font(.system(size: 10)).foregroundStyle(.white.opacity(0.3))
                                        .help("Only metadata syncs; the file stays on its machine")
                                }
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                        }
                    }
                    .padding(.horizontal, 14)
                }

                clips
            }
            .padding(.bottom, 10)
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $targeted) { providers in
            handleDrop(providers)
            return true
        }
    }

    private var dropZone: some View {
        VStack(spacing: 5) {
            Image(systemName: "arrow.down.doc").font(.system(size: 18)).foregroundStyle(.white.opacity(targeted ? 0.9 : 0.4))
            Text("Drop files here").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(targeted ? 0.12 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(targeted ? 0.4 : 0.15), style: StrokeStyle(lineWidth: 1, dash: [4])))
        .padding(.horizontal, 14)
    }

    private var clips: some View {
        let records = model.store.records(kind: "clip").prefix(8)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Clipboard").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            if records.isEmpty {
                Text("Copy some text — plain text history syncs between machines.")
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
            } else {
                ForEach(Array(records)) { r in
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString((r.data["text"] as? String) ?? "", forType: .string)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text((r.data["text"] as? String) ?? "").font(.system(size: 10)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                            Text(((r.data["source"] as? String) ?? "") + " · " + r.deviceId.prefix(8))
                                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14)
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                if let u = item as? URL { url = u }
                if let u = url {
                    Task { @MainActor in ShelfService.shared.add(urls: [u]) }
                }
            }
        }
    }
}
