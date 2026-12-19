import Foundation

@MainActor
final class SyncManager: ObservableObject {
    @Published private(set) var connected = false
    @Published private(set) var lastError: String?
    @Published private(set) var notices: [Notice] = []
    @Published private(set) var serverState: [String: Any] = [:]
    @Published private(set) var usageSummary: [String: Any] = [:]
    @Published private(set) var lastSync: Date?

    let store: Store
    let api: APIClient?
    let deviceId: String
    var onChange: (() -> Void)?

    private var wsTask: URLSessionWebSocketTask?
    private var wsGeneration = 0
    private var loopsStarted = false
    private var syncDebounce: Task<Void, Never>?

    init(store: Store) {
        self.store = store
        self.api = APIClient()
        self.deviceId = store.deviceId()
        self.notices = store.notices()
    }

    func start() {
        guard !loopsStarted else { return }
        loopsStarted = true
        Task { await pushAndPull() }
        startWebSocket()
        startPolling()
    }

    // MARK: local mutations

    func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    @discardableResult
    func save(kind: String, id: String = UUID().uuidString.lowercased(), data: [String: Any]) -> SyncRecord {
        let rec = SyncRecord(id: id, kind: kind, updatedAt: nowMs(), deleted: false, deviceId: deviceId, data: data)
        store.upsert(rec, dirty: true)
        onChange?()
        schedulePush()
        return rec
    }

    func delete(kind: String, id: String) {
        let rec = SyncRecord(id: id, kind: kind, updatedAt: nowMs(), deleted: true, deviceId: deviceId, data: [:])
        store.upsert(rec, dirty: true)
        onChange?()
        schedulePush()
    }

    func schedulePush() {
        syncDebounce?.cancel()
        syncDebounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await self?.pushAndPull()
        }
    }

    // MARK: sync

    func pushAndPull() async {
        guard let api else {
            lastError = "no server url"
            return
        }
        let dirty = store.dirtyRecords()
        var rejected = 0
        if !dirty.isEmpty {
            do {
                let resp = try await api.push(deviceId: deviceId, records: dirty)
                let rejectedIds = Set((resp["rejected"] as? [String]) ?? [])
                rejected = rejectedIds.count
                store.clearDirty(ids: dirty.map(\.id).filter { !rejectedIds.contains($0) })
            } catch {
                lastError = "push: \(error.localizedDescription)"
                return
            }
        }
        do {
            let since = rejected > 0 ? 0 : store.cursor()
            let (cursor, records) = try await api.pull(since: since)
            for r in records { store.mergeFromServer(r) }
            store.setCursor(cursor)
            lastSync = Date()
            lastError = nil
            if !records.isEmpty { onChange?() }
            if rejected > 0 {
                // drop dirty flags for our superseded writes
                store.clearDirty(ids: dirty.map(\.id))
            }
        } catch {
            lastError = "pull: \(error.localizedDescription)"
        }
        await refreshNotices()
    }

    func refreshNotices() async {
        guard let api else { return }
        if let list = try? await api.notices() {
            for n in list { store.addNotice(n) }
            notices = store.notices()
            onChange?()
        }
    }

    func refreshServerState() async {
        guard let api else { return }
        if let st = try? await api.serverState() { serverState = st }
    }

    func refreshUsage(days: Int = 7) async {
        guard let api else { return }
        if let s = try? await api.usageSummary(days: days) { usageSummary = s }
    }

    func sendNotice(level: String, title: String, body: String) async {
        guard let api else { return }
        try? await api.postNotice(level: level, title: title, body: body)
    }

    // MARK: websocket

    private func startWebSocket() {
        guard let api, let req = api.webSocketRequest() else { return }
        wsGeneration += 1
        let gen = wsGeneration
        let task = URLSession.shared.webSocketTask(with: req)
        wsTask = task
        task.resume()
        Task { await receiveLoop(task, gen: gen) }
    }

    private func receiveLoop(_ task: URLSessionWebSocketTask, gen: Int) async {
        while !Task.isCancelled && gen == wsGeneration {
            do {
                let message = try await task.receive()
                let data: Data
                switch message {
                case .string(let s): data = Data(s.utf8)
                case .data(let d): data = d
                @unknown default: continue
                }
                if let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    handleEvent(obj)
                }
            } catch {
                connected = false
                if gen == wsGeneration {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if gen == wsGeneration { startWebSocket() }
                }
                return
            }
        }
    }

    private func handleEvent(_ obj: [String: Any]) {
        switch obj["type"] as? String {
        case "hello":
            connected = true
            lastError = nil
        case "record.changed":
            if let r = (obj["record"] as? [String: Any]).flatMap(SyncRecord.from) {
                store.mergeFromServer(r)
                onChange?()
            }
        case "notice":
            if let n = (obj["notice"] as? [String: Any]).flatMap(Notice.from) {
                store.addNotice(n)
                notices = store.notices()
                if let rule = n.rule, rule.hasPrefix("ai-") || rule == "active-hours-target" {
                    // usage-related notice
                    onChange?()
                }
                onChange?()
            }
        case "server.state":
            if let st = obj["state"] as? [String: Any] { serverState = st }
        case "usage.summary":
            if let s = obj["summary"] as? [String: Any] { usageSummary = s }
        default:
            break
        }
    }

    // MARK: polling fallback

    private func startPolling() {
        Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if !self.connected {
                    await self.pushAndPull()
                    await self.refreshServerState()
                }
                if let task = self.wsTask {
                    task.sendPing { _ in }
                }
            }
        }
    }
}
