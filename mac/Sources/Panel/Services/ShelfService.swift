import AppKit
import Combine
import Foundation

struct ShelfItem: Identifiable, Equatable {
    let id: String
    let name: String
    let size: Int64
    let kind: String
    let addedAt: Int64
    let deviceId: String
    let localURL: URL?
}

/// Local shelf of dropped files; only metadata (`shelf_item`) syncs between machines.
@MainActor
final class ShelfService: ObservableObject {
    static let shared = ShelfService()
    @Published var items: [ShelfItem] = []

    private var sync: SyncManager?
    private let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Panel/Shelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    func start(sync: SyncManager) {
        self.sync = sync
        reload()
    }

    func reload() {
        guard let sync else { return }
        var out: [ShelfItem] = []
        let records = sync.store.records(kind: "shelf_item")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        for file in files {
            let name = file.lastPathComponent
            // Local files are matched to their record by name+device.
            if let rec = records.first(where: { ($0.data["name"] as? String) == name && $0.deviceId == sync.deviceId }) {
                out.append(ShelfItem(
                    id: rec.id,
                    name: name,
                    size: Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0),
                    kind: (rec.data["kind"] as? String) ?? "file",
                    addedAt: rec.updatedAt,
                    deviceId: rec.deviceId,
                    localURL: file
                ))
            }
        }
        for rec in records where rec.deviceId != sync.deviceId {
            guard !rec.deleted else { continue }
            out.append(ShelfItem(
                id: rec.id,
                name: (rec.data["name"] as? String) ?? "file",
                size: Int64((rec.data["size"] as? NSNumber)?.int64Value ?? 0),
                kind: (rec.data["kind"] as? String) ?? "file",
                addedAt: (rec.data["addedAt"] as? NSNumber)?.int64Value ?? rec.updatedAt,
                deviceId: rec.deviceId,
                localURL: nil
            ))
        }
        out.sort { $0.addedAt > $1.addedAt }
        items = out
    }

    func add(urls: [URL]) {
        guard let sync else { return }
        for url in urls {
            let name = url.lastPathComponent
            let id = "shelf-\(UUID().uuidString.lowercased())"
            var dest = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: dest.path) {
                dest = dir.appendingPathComponent("\(UUID().uuidString.prefix(4))-\(name)")
            }
            do {
                try FileManager.default.copyItem(at: url, to: dest)
            } catch {
                continue
            }
            let size = Int64((try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let kind = (try? dest.resourceValues(forKeys: [.contentTypeKey]).contentType?.preferredMIMEType) ?? "file"
            sync.save(kind: "shelf_item", id: id, data: [
                "name": dest.lastPathComponent,
                "size": size,
                "kind": kind,
                "addedAt": sync.nowMs(),
            ])
        }
        reload()
    }

    func remove(_ item: ShelfItem) {
        guard let sync else { return }
        if let url = item.localURL {
            try? FileManager.default.removeItem(at: url)
        }
        sync.delete(kind: "shelf_item", id: item.id)
        reload()
    }

    func reveal(_ item: ShelfItem) {
        if let url = item.localURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
