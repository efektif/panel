import AppKit
import Combine
import CoreServices
import PanelCore
import UserNotifications

/// The focus timer, prayer times, file shelf, Phone Drop and plan.
@MainActor
final class Workspace: ObservableObject {
    struct Drop {
        let url: String
        let until: Int64
        let uses: Int
        let before: Set<String>
    }

    @Published private(set) var timer = FocusTimer()
    @Published private(set) var focusSeconds = 0
    @Published private(set) var prayer: PrayerSchedule?
    @Published private(set) var prayerKnown = false
    @Published private(set) var files: [ShelfFile] = []
    @Published private(set) var filesKnown = false
    @Published private(set) var saved: [String: URL] = [:]
    @Published private(set) var transfer = ""
    @Published private(set) var drop: Drop?
    @Published private(set) var dropBusy = false
    @Published private(set) var dropError = ""
    @Published private(set) var license: License?
    @Published private(set) var checkout: [CheckoutOption] = []
    /// A short confirmation in the footer.
    @Published private(set) var flash = ""
    @Published private(set) var undo: SyncRecord?

    let sync: SyncManager
    let media: MediaService
    private var flashTimer: Task<Void, Never>?
    private var checkingEnd = false

    init(sync: SyncManager, media: MediaService) {
        self.sync = sync
        self.media = media
        if let text = sync.store.meta("prayer") {
            prayer = try? APIClient.optional(PrayerSchedule.self, from: Data(text.utf8))
        }
        sync.onEvent = { [weak self] type, state in self?.handle(type, state) }
        sync.onOnline = { [weak self] in Task { await self?.refresh() } }
        sync.onCaptured = { [weak self] kind in
            guard let self, self.flash == Self.keptHere else { return }
            self.say(kind == "task" ? "Task added." : "Note added.")
        }
        sync.onPoll = { [weak self] in Task { await self?.poll() } }
    }

    var online: Bool { sync.link == .online }

    func say(_ text: String) {
        flash = text
        undo = nil
        flashTimer?.cancel()
        flashTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.flash = ""
            self?.undo = nil
        }
    }

    static let keptHere = "Saved on this device"

    /// False when there was nothing to save.
    func capture(kind: String, _ text: String) -> Bool {
        guard sync.capture(kind: kind, text) else { return false }
        say(Self.keptHere)
        return true
    }

    func mute(_ rule: String, seconds: Int) {
        Task { if !(await sync.mute(rule, seconds: seconds)) { say("Could not mute alerts. Try again.") } }
    }

    func unmute(_ rule: String) {
        Task { if !(await sync.unmute(rule)) { say("Could not unmute alerts. Try again.") } }
    }

    func refresh() async {
        await fetchFocus()
        await fetchFiles()
        await fetchPrayer()
        guard let api = sync.api else { return }
        if let now = try? await api.media() { media.remote = now }
        if let plan = try? await api.license() { license = plan }
        if let options = try? await api.checkout() { checkout = options }
    }

    /// While the socket is down nothing is pushed here, so the parts that move are asked for.
    func poll() async {
        await fetchFocus()
        await fetchFiles()
        if let api = sync.api, let now = try? await api.media() { media.remote = now }
    }

    private func handle(_ type: String, _ state: Any?) {
        func decode<T: Decodable>(_ kind: T.Type) -> T? {
            guard let state, !(state is NSNull), let data = try? JSONSerialization.data(withJSONObject: state) else { return nil }
            return try? JSONDecoder().decode(kind, from: data)
        }
        switch type {
        case "focus.state": if let next = decode(FocusSnapshot.self) { apply(next) }
        case "prayer.state": take(decode(PrayerSchedule.self))
        case "media.state": media.remote = decode(MediaState.self)
        case "shelf.changed": Task { await fetchFiles() }
        default: break
        }
    }

    // MARK: focus

    /// Called four times a second while the timer runs.
    func tick() {
        guard timer.state.running else { return }
        let now = nowMs()
        let left = timer.leftSeconds(now: now)
        if left != focusSeconds { focusSeconds = left }
        guard left <= 0 else { return }
        if timer.isLocal { announce(timer.finishLocally(now: now)) }
        else if !checkingEnd {
            checkingEnd = true
            Task {
                await fetchFocus()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                checkingEnd = false
            }
        }
    }

    func toggleFocus() {
        perform(timer.state.running ? .pause : timer.state.active ? .resume : .start(.focus, seconds: FocusMode.focus.defaultSeconds))
    }

    func perform(_ command: FocusCommand) {
        guard online, !timer.isLocal else {
            let result = timer.applyLocally(command, now: nowMs())
            focusSeconds = timer.leftSeconds(now: nowMs())
            if !result.handled { say("Connect to the server to change the daily goal.") }
            announce(result.event)
            return
        }
        Task { await send(command, retry: true) }
    }

    private func send(_ command: FocusCommand, retry: Bool) async {
        guard let api = sync.api else { return }
        let before = timer.state.mode
        do {
            apply(try await api.focus(command, revision: timer.state.revision))
        } catch APIError.conflict(let current) {
            apply(current)
            // Only the revision moved on: the command still means the same thing.
            if retry && current.mode == before { await send(command, retry: false) }
            else { say("The timer was changed on another device.") }
        } catch {
            say("The timer did not change. Try again.")
            await fetchFocus()
        }
    }

    private func fetchFocus() async {
        if let next = try? await sync.api?.focus() { apply(next) }
    }

    private func apply(_ next: FocusSnapshot) {
        let ended = timer.apply(next, now: nowMs())
        focusSeconds = timer.leftSeconds(now: nowMs())
        announce(ended)
    }

    private func announce(_ event: FocusTimer.Event?) {
        guard case .finished(let mode, let seconds, let local) = event else { return }
        focusSeconds = 0
        guard mode == .focus else { notify("\(mode.label) over", "Ready for the next focus session."); return }
        if local {
            sync.save(kind: "focus_session", data: [
                "startedAt": nowMs() - Int64(seconds) * 1000, "duration": seconds, "label": "Focus", "completed": true,
            ])
        }
        notify("Focus complete", "\(timer.state.sessionsToday) of \(timer.state.dailyGoal) sessions today.")
    }

    private func notify(_ title: String, _ body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    // MARK: prayer

    private func take(_ schedule: PrayerSchedule?) {
        prayer = schedule
        prayerKnown = true
        let text = schedule.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }
        sync.store.setMeta("prayer", text ?? "null")
    }

    func fetchPrayer() async {
        guard let api = sync.api, let schedule = try? await api.prayer() as PrayerSchedule?? else { return }
        take(schedule)
    }

    func setPrayer(_ location: PrayerLocation?) {
        guard online, let api = sync.api else { say("Connect to the server to change prayer times."); return }
        Task {
            do { take(try await api.setPrayer(location)) } catch { say("That location was not accepted.") }
        }
    }

    // MARK: files

    func fetchFiles() async {
        guard let list = try? await sync.api?.shelf() else { return }
        files = list
        filesKnown = true
    }

    func upload(_ urls: [URL]) {
        guard online, let api = sync.api else { say("Connect to the server to add files."); return }
        guard transfer.isEmpty else { say("Wait for the current transfer to finish."); return }
        Task {
            var problem = ""
            var sent = 0
            for url in urls {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])) ?? URLResourceValues()
                guard size.isRegularFile == true else { problem = "Folders cannot be added. Compress them first."; continue }
                guard Int64(size.fileSize ?? 0) <= ShelfFile.maxBytes else { problem = "\(url.lastPathComponent) is over 10 MB."; continue }
                transfer = "Adding \(url.lastPathComponent)…"
                do {
                    let contents = try Data(contentsOf: url)
                    _ = try await api.upload(name: url.lastPathComponent, contents: contents)
                    sent += 1
                } catch {
                    switch (error as? APIError)?.status {
                    case 415: problem = "\(url.lastPathComponent) is not a supported type."
                    case 507: problem = "The shelf is full. Delete a file first."
                    default: problem = "Could not add \(url.lastPathComponent)."
                    }
                }
            }
            transfer = ""
            await fetchFiles()
            say(problem.isEmpty ? (sent == 1 ? "Added 1 file." : "Added \(sent) files.") : problem)
        }
    }

    /// Saves to Downloads, then opens what is already there.
    func open(_ file: ShelfFile) {
        if let url = saved[file.id], FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.open(url); return }
        guard let api = sync.api, transfer.isEmpty else { return }
        transfer = "Saving \(file.name)…"
        Task {
            defer { transfer = "" }
            do {
                let contents = try await api.download(file.id)
                let url = try Workspace.write(contents, named: file.name)
                saved[file.id] = url
                say("Saved to Downloads as \(url.lastPathComponent).")
            } catch {
                say("Download failed. The file may have expired.")
                await fetchFiles()
            }
        }
    }

    private static func write(_ contents: Data, named name: String) throws -> URL {
        let folder = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let clean = (name as NSString).lastPathComponent
        let stem = (clean as NSString).deletingPathExtension, ext = (clean as NSString).pathExtension
        var url = folder.appendingPathComponent(clean)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            n += 1
        }
        try contents.write(to: url, options: .withoutOverwriting)
        // It came from another device, so macOS should treat it like any download.
        var values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
        try? url.setResourceValues(values)
        return url
    }

    func delete(_ file: ShelfFile) {
        Task {
            do { try await sync.api?.deleteFile(file.id) } catch { say("Could not delete \(file.name).") }
            await fetchFiles()
        }
    }

    // MARK: Phone Drop

    var received: [ShelfFile] { drop.map { d in files.filter { !d.before.contains($0.id) } } ?? [] }
    func dropLive(at now: Int64) -> Bool { drop.map { $0.until > now && received.count < $0.uses } ?? false }

    func createDrop(uses: Int) {
        guard !dropBusy, let api = sync.api else { return }
        dropBusy = true
        dropError = ""
        let before = Set(files.map(\.id))
        Task {
            defer { dropBusy = false }
            do {
                let token = try await api.createDrop(uses: uses)
                // The lifetime is measured here, so a skewed server clock cannot shorten it.
                drop = Drop(url: token.uploadUrl, until: nowMs() + 300_000, uses: token.maxUses, before: before)
            } catch {
                switch (error as? APIError)?.status {
                case 503: dropError = "Phone Drop is off. Set phone_drop_origin in the server config to an address your phone can open."
                case 429: dropError = "Too many links. Try again in a minute."
                default: dropError = "Could not create a link. Check the connection and try again."
                }
            }
        }
    }

    // MARK: records

    /// Deleting a task or note takes one press, so it can be taken back.
    func remove(_ record: SyncRecord, _ what: String) {
        sync.delete(record)
        say("\(what) deleted.")
        undo = record
    }

    func undoRemove() {
        guard let record = undo else { return }
        // Newer than the deletion that was just made.
        sync.save(kind: record.kind, id: record.id, data: record.data, after: nowMs())
        flash = ""
        undo = nil
    }

    func copy(_ text: String, secret: Bool = false) {
        ClipboardService.write(text, secret: secret)
        say("Copied.")
    }

    /// Wipes the text on every device. The server drops the content whatever the clocks say.
    func redact(_ clip: SyncRecord) {
        ClipboardService.clear(ifHolding: clip.text("text"))
        sync.delete(clip, data: ["redacted": true])
        say("Redacted on every device.")
    }

    func clearClips() {
        let gone = sync.clips.filter { !$0.pinned }
        gone.forEach { sync.delete($0) }
        say(gone.count == 1 ? "Cleared 1 snippet." : "Cleared \(gone.count) snippets.")
    }
}
