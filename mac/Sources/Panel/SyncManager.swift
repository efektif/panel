import Combine
import Foundation
import PanelCore

/// Records, notices and monitor readings, over a WebSocket with HTTP polling
/// whenever the socket is down.
@MainActor
final class SyncManager: ObservableObject {
    enum Link { case setup, connecting, online, offline, unauthorized }

    @Published private(set) var link: Link = .connecting
    @Published private(set) var tasks: [SyncRecord] = []
    @Published private(set) var notes: [SyncRecord] = []
    @Published private(set) var clips: [SyncRecord] = []
    @Published private(set) var notices: [Notice] = []
    @Published private(set) var unseen: [Notice] = []
    @Published private(set) var serverState: [String: Any] = [:]
    @Published private(set) var serverStateAt: Date?
    @Published private(set) var usageSummary: [String: Any] = [:]
    @Published private(set) var lastSync: Date?

    let store: Store
    let deviceId: String
    private(set) var api: APIClient?

    /// Focus, prayer, media and shelf events, handled by `Workspace`.
    var onEvent: ((_ type: String, _ state: Any?) -> Void)?
    /// The server became reachable: reload what it does not replay.
    var onOnline: (() -> Void)?
    /// One polling round passed without a socket.
    var onPoll: (() -> Void)?

    private var loop: Task<Void, Never>?
    private var pushTimer: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var socketUp = false
    private var generation = 0
    private var failures = 0
    private var rounds = 0
    private var syncing = false
    private var syncAgain = false

    init(store: Store) {
        self.store = store
        self.deviceId = store.deviceId()
        reloadRecords()
        reloadNotices()
    }

    // MARK: connection

    func start() {
        api = APIClient(server: Settings.server, token: Settings.token)
        restart()
    }

    /// Returns false when the address is not usable. Takes effect at once.
    func connect(server: String, token: String) -> Bool {
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let next = APIClient(server: server, token: secret.isEmpty ? Settings.token : secret) else { return false }
        // Another server numbers its changes from its own zero.
        if next.baseURL != api?.baseURL { store.setCursor(0) }
        Settings.server = next.baseURL.absoluteString
        if !secret.isEmpty { Keychain.save(secret) }
        api = next
        restart()
        return true
    }

    func retryNow() { restart() }

    private func restart() {
        generation += 1
        let mine = generation
        failures = 0
        closeSocket()
        loop?.cancel()
        guard let api, !api.token.isEmpty else { link = .setup; return }
        if link != .online { link = .connecting }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.generation == mine else { return }
                let pause = await self.beat()
                try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            }
        }
    }

    /// One round of the loop; returns the seconds to wait before the next.
    private func beat() async -> Double {
        if socketUp {
            socket?.sendPing { _ in }
            return 20
        }
        await syncNow()
        guard link == .online else { return min(30, pow(2, Double(failures))) }
        await refresh(usage: rounds % 20 == 0)
        onPoll?()
        rounds += 1
        openSocket()
        return 3
    }

    private func succeeded() {
        failures = 0
        guard link != .online else { return }
        link = .online
        onOnline?()
    }

    private func failed(_ error: Error) {
        if (error as? APIError)?.status == 401 { link = .unauthorized; failures = 5; return }
        // The server answered, so the connection itself is fine.
        if error is APIError { return }
        failures += 1
        // One lost request is not an outage.
        if failures >= 2 { link = .offline }
    }

    // MARK: local changes

    @discardableResult
    func save(kind: String, id: String? = nil, data: [String: Any], after previous: Int64 = 0) -> SyncRecord {
        write(SyncRecord(id: id ?? UUID().uuidString.lowercased(), kind: kind, updatedAt: max(nowMs(), previous + 1), deleted: false, deviceId: deviceId, data: data))
    }

    @discardableResult
    func patch(_ record: SyncRecord, _ change: [String: Any]) -> SyncRecord {
        save(kind: record.kind, id: record.id, data: record.data.merging(change) { $1 }, after: record.updatedAt)
    }

    func delete(_ record: SyncRecord, data: [String: Any] = [:]) {
        write(SyncRecord(id: record.id, kind: record.kind, updatedAt: max(nowMs(), record.updatedAt + 1), deleted: true, deviceId: deviceId, data: data))
    }

    @discardableResult
    private func write(_ record: SyncRecord) -> SyncRecord {
        store.upsert(record, dirty: true)
        reload(kind: record.kind)
        pushTimer?.cancel()
        pushTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
        return record
    }

    private func reloadRecords() {
        for kind in ["task", "note", "clip"] { reload(kind: kind) }
    }

    private func reload(kind: String) {
        switch kind {
        case "task": tasks = store.records(kind: kind).sorted(by: SyncRecord.byTaskOrder)
        case "note": notes = store.records(kind: kind).sorted(by: SyncRecord.byPin)
        case "clip":
            let now = nowMs()
            clips = store.records(kind: kind).filter { ($0.number("expiresAt") ?? .max) > now }.sorted(by: SyncRecord.byPin)
        default: break
        }
    }

    private func reloadNotices() {
        notices = store.notices()
        unseen = store.notices(unseenOnly: true)
    }

    func markNoticesSeen() {
        guard !unseen.isEmpty else { return }
        store.markAllNoticesSeen()
        unseen = []
    }

    // MARK: sync

    func syncNow() async {
        guard let api, !api.token.isEmpty else { return }
        if syncing { syncAgain = true; return }
        syncing = true
        defer { syncing = false }
        repeat {
            syncAgain = false
            let mine = generation
            do {
                let sent = store.dirtyRecords()
                if !sent.isEmpty {
                    let rejected = try await api.push(deviceId: deviceId, records: sent)
                    guard mine == generation else { return }
                    store.clearDirty(sent)
                    if sent.count >= 500 { syncAgain = true }
                    // The server holds newer versions: fetch them from the start.
                    if !rejected.isEmpty { store.setCursor(0) }
                }
                let (cursor, records) = try await api.pull(since: store.cursor())
                guard mine == generation else { return }
                let changed = Set(records.filter { store.mergeFromServer($0) }.map(\.kind))
                store.setCursor(cursor)
                changed.forEach(reload)
                lastSync = Date()
                succeeded()
            } catch {
                guard mine == generation else { return }
                failed(error)
                return
            }
        } while syncAgain
    }

    private func refresh(usage: Bool) async {
        guard let api else { return }
        if let list = try? await api.notices() {
            list.forEach(store.addNotice)
            reloadNotices()
        }
        if let state = try? await api.serverState() { take(serverState: state) }
        if usage { await refreshUsage() }
    }

    func refreshUsage() async {
        if let summary = try? await api?.usageSummary() { usageSummary = summary }
    }

    private func take(serverState state: [String: Any]) {
        serverState = state
        serverStateAt = Date()
    }

    // MARK: socket

    private func openSocket() {
        guard let api, socket == nil else { return }
        let task = URLSession.shared.webSocketTask(with: api.webSocketRequest())
        socket = task
        task.resume()
        Task { [weak self] in
            while let message = try? await task.receive() {
                guard let self, self.socket === task else { return }
                var data = Data()
                if case .string(let text) = message { data = Data(text.utf8) }
                if case .data(let bytes) = message { data = bytes }
                if let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { await self.handle(event) }
            }
            guard let self, self.socket === task else { return }
            // A socket that worked is replaced at once. One that never opened
            // waits for the next round, while polling carries on.
            let wasUp = self.socketUp
            self.closeSocket()
            if wasUp { self.restart() }
        }
    }

    private func closeSocket() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        socketUp = false
    }

    private func handle(_ event: [String: Any]) async {
        let type = event["type"] as? String ?? ""
        switch type {
        case "hello":
            socketUp = true
            await syncNow()
        case "record.changed":
            await syncNow()
        case "notice":
            if let notice = (event["notice"] as? [String: Any]).flatMap(Notice.from) {
                store.addNotice(notice)
                reloadNotices()
            }
        case "server.state":
            if let state = event["state"] as? [String: Any] { take(serverState: state) }
        case "usage.summary":
            if let summary = event["summary"] as? [String: Any] { usageSummary = summary }
        default:
            onEvent?(type, event["state"])
        }
    }
}
