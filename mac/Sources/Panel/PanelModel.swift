import AppKit
import Combine
import PanelCore
import SwiftUI

enum PanelPage: String, CaseIterable, Identifiable {
    case today = "Today", focus = "Focus", music = "Music", tasks = "Tasks", clips = "Clips", server = "Server", settings = "Settings"
    var id: String { rawValue }
}

enum PanelStyle: String, CaseIterable {
    case classic = "Classic", glass = "Glass", pill = "Pill", minimal = "Minimal"
}

enum TasksSection: String, CaseIterable { case tasks = "Tasks", notes = "Notes" }
enum ClipsSection: String, CaseIterable { case snippets = "Snippets", files = "Files", drop = "Phone Drop" }
enum ServerSection: String, CaseIterable { case server = "Server", mac = "This Mac", usage = "Usage" }
enum PanelField: Hashable { case capture, noteTitle, noteBody, filter, city, address, token }

/// The one thing the resting panel shows, most pressing first.
enum Live: Equatable { case none, music, prayer, alert, focus }

@MainActor
final class PanelModel: ObservableObject {
    @Published private(set) var expanded = false
    @Published var page: PanelPage = .today { didSet { if page != oldValue { selected = nil; armed = nil; muting = nil } } }
    @Published var tasksSection: TasksSection = .tasks { didSet { selected = nil } }
    @Published var clipsSection: ClipsSection = .snippets { didSet { selected = nil } }
    @Published var serverSection: ServerSection = .server { didSet { muting = nil } }
    /// The line being captured. It survives a page change, not Escape.
    @Published var captureText = ""
    @Published var captureKind = "task"
    @Published var captureFocused = false
    /// The rule whose mute choices are open.
    @Published var muting: String?
    @Published var geometry = DesktopGeometry()
    @Published var style = PanelStyle(rawValue: UserDefaults.standard.string(forKey: "panel.style") ?? "") ?? .classic {
        didSet { UserDefaults.standard.set(style.rawValue, forKey: "panel.style") }
    }
    @Published private(set) var live: Live = .none
    @Published private(set) var now = nowMs()

    /// The row the arrow keys are on.
    @Published var selected: String?
    /// The confirm button waiting for its second press.
    @Published private(set) var armed: String?
    /// The field a shortcut asked for. Pages move the focus and clear it.
    @Published var wantsField: PanelField?
    @Published var clipFilter = "" { didSet { selected = nil } }
    @Published var dropUses = 1
    @Published private(set) var note: SyncRecord?
    @Published var noteTitle = ""
    @Published var noteBody = ""
    @Published var focusMode: FocusMode = .focus { didSet { if focusMode != oldValue { focusLength = focusMode.defaultSeconds } } }
    @Published var focusLength = FocusMode.focus.defaultSeconds

    let sync: SyncManager
    let workspace: Workspace
    let media: MediaService

    /// Set by the window: keys typed into the panel keep it open.
    var isKey: () -> Bool = { false }

    private var pinned = false
    private var picking = false
    private var hoverTask: Task<Void, Never>?
    private var armTask: Task<Void, Never>?
    private var noteTask: Task<Void, Never>?
    private var ticker: Timer?
    private var watching: Set<AnyCancellable> = []

    init(sync: SyncManager, workspace: Workspace, media: MediaService) {
        self.sync = sync
        self.workspace = workspace
        self.media = media
        // Pages watch the model alone, so it passes on every change below it.
        for changes in [sync.objectWillChange, workspace.objectWillChange, media.objectWillChange] {
            changes.receive(on: RunLoop.main).sink { [weak self] _ in
                self?.updateLive()
                self?.objectWillChange.send()
            }.store(in: &watching)
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        workspace.tick()
        if expanded && page == .music { media.tick() }
        let time = nowMs()
        if time - now >= (expanded ? 1000 : 15_000) {
            now = time
            updateLive()
        }
    }

    // MARK: resting state

    /// Muted alerts stay in the list on Server but never call for attention.
    var alerts: [Notice] { sync.unseen.filter { $0.level != "info" && !sync.snoozes.mutes($0.rule, at: now) } }
    var mutedAll: Bool { sync.snoozes.active(at: now).contains { $0.rule == "all" } }
    var nextPrayer: PrayerTime? { workspace.prayer?.next(after: now) }

    private func updateLive() {
        let next: Live
        if workspace.timer.state.active { next = .focus }
        else if !alerts.isEmpty { next = .alert }
        else if let prayer = nextPrayer, prayer.at - now <= 15 * 60_000 { next = .prayer }
        else if media.track.playing && !media.track.title.isEmpty { next = .music }
        else { next = .none }
        if next != live { live = next }
    }

    // MARK: open and close

    func hoverChanged(_ inside: Bool) {
        hoverTask?.cancel()
        if !inside && (pinned || picking || isKey()) { return }
        if inside == expanded { return }
        hoverTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: inside ? 180_000_000 : 450_000_000)
            guard !Task.isCancelled else { return }
            if inside { self?.expanded = true } else { self?.collapse() }
        }
    }

    /// Opened on purpose: it stays until Escape, a click outside, or the same shortcut.
    func open(_ target: PanelPage? = nil) {
        hoverTask?.cancel()
        if let target { page = target }
        now = nowMs()
        pinned = true
        expanded = true
    }

    func toggle() { expanded ? collapse() : open() }

    func collapse() {
        guard !picking else { return }
        hoverTask?.cancel()
        closeNote()
        if expanded { sync.markNoticesSeen() }
        selected = nil
        armed = nil
        muting = nil
        wantsField = nil
        pinned = false
        expanded = false
    }

    func dragEntered() {
        page = .clips
        clipsSection = .files
        expanded = true
    }

    // MARK: confirm

    /// For what cannot be undone: the first press asks, the second does it.
    func confirm(_ id: String, _ action: () -> Void) {
        armTask?.cancel()
        if armed == id { armed = nil; action(); return }
        armed = id
        armTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.armed = nil
        }
    }

    // MARK: notes

    func openNote(_ record: SyncRecord?) {
        let target = record ?? SyncRecord(id: "", kind: "note", updatedAt: 0, deleted: false, deviceId: "", data: ["pinned": false])
        noteTitle = target.text("title")
        noteBody = target.text("body")
        note = target
        wantsField = noteTitle.isEmpty ? .noteTitle : .noteBody
    }

    /// Saves as you type.
    func noteEdited() {
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNote()
        }
    }

    /// An empty new note is never written.
    private func saveNote() {
        noteTask?.cancel()
        guard let open = note else { return }
        let latest = sync.notes.first { $0.id == open.id } ?? open
        let isNew = open.id.isEmpty
        if isNew && (noteTitle + noteBody).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        if !isNew && latest.text("title") == noteTitle && latest.text("body") == noteBody { return }
        let data = latest.data.merging(["title": noteTitle, "body": noteBody]) { $1 }
        note = sync.save(kind: "note", id: isNew ? nil : open.id, data: data, after: latest.updatedAt)
    }

    func closeNote() {
        saveNote()
        note = nil
    }

    func deleteOpenNote() {
        noteTask?.cancel()
        let open = note
        note = nil
        if let open, let record = sync.notes.first(where: { $0.id == open.id }) { workspace.remove(record, "Note") }
    }

    // MARK: actions shared by buttons and keys

    /// On Tasks the Tasks and Notes switch says what a captured line becomes.
    var capturing: String { page == .tasks ? (tasksSection == .tasks ? "task" : "note") : captureKind }

    func switchCaptureKind() {
        if page == .tasks { tasksSection = tasksSection == .tasks ? .notes : .tasks }
        else { captureKind = captureKind == "task" ? "note" : "task" }
    }

    func saveCapture() {
        if workspace.capture(kind: capturing, captureText) { captureText = "" }
        wantsField = .capture
    }

    /// Straight to typing a task or note, from any page.
    func startCapture() {
        if page == .tasks { closeNote() } else { page = .today }
        wantsField = .capture
    }

    func togglePin(_ record: SyncRecord) { sync.patch(record, ["pinned": !record.pinned]) }
    func toggleDone(_ record: SyncRecord) { sync.patch(record, ["done": !record.flag("done")]) }

    func startOrPause() {
        if workspace.timer.state.active { workspace.toggleFocus() }
        else { workspace.perform(.start(focusMode, seconds: focusLength)) }
    }

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Add to Shelf"
        picking = true
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] answer in
            Task { @MainActor in
                self?.picking = false
                if answer == .OK { self?.workspace.upload(panel.urls) }
            }
        }
    }

    var shownClips: [SyncRecord] {
        let q = clipFilter.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? sync.clips : sync.clips.filter { $0.text("text").localizedCaseInsensitiveContains(q) }
    }

    // MARK: keys

    /// What the footer says about the current page.
    var hint: String {
        if captureFocused { return "Return save · Esc cancel · ⌘T \(capturing == "task" ? "note" : "task")" }
        switch page {
        case .today: return "C add task or note · S focus"
        case .focus: return workspace.timer.state.active ? "S pause or resume · X reset" : "S start"
        case .music: return media.controllable ? "Space play or pause" : ""
        case .tasks: return note != nil ? "Esc save and go back" : tasksSection == .tasks ? "N new · Return done · X delete" : "N new · C quick note · Return open · X delete"
        case .clips:
            switch clipsSection {
            case .snippets: return "Return copy · P pin · X redact · / filter"
            case .files: return "Return save or open · A add"
            case .drop: return ""
            }
        case .server: return serverSection == .server && sync.canMute ? (mutedAll ? "M unmute alerts · T switch view" : "M mute alerts · T switch view") : "T switch view"
        case .settings: return ""
        }
    }

    private var rowIDs: [String] {
        switch page {
        case .tasks where note == nil: return (tasksSection == .tasks ? sync.tasks : sync.notes).map(\.id)
        case .clips where clipsSection == .snippets: return shownClips.map(\.id)
        case .clips where clipsSection == .files: return workspace.files.map(\.id)
        default: return []
        }
    }

    private func move(_ step: Int) -> Bool {
        let ids = rowIDs
        guard !ids.isEmpty else { return false }
        guard let at = selected.flatMap(ids.firstIndex(of:)) else { selected = step > 0 ? ids.first : ids.last; return true }
        selected = ids[min(ids.count - 1, max(0, at + step))]
        return true
    }

    private func turn(_ step: Int) {
        let all = PanelPage.allCases
        let at = all.firstIndex(of: page) ?? 0
        page = all[min(all.count - 1, max(0, at + step))]
    }

    /// Returns true when the key was used. `typing` means a text field has it.
    func handleKey(_ event: NSEvent, typing: Bool) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        let text = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if event.keyCode == 53 { return escape(typing: typing) }
        if flags == .command {
            if let n = Int(text), n >= 1, n <= PanelPage.allCases.count { page = PanelPage.allCases[n - 1]; return true }
            if text == "n" { return newItem() }
            if text == "t" && typing && note == nil && (page == .today || page == .tasks) { switchCaptureKind(); wantsField = .capture; return true }
            if text == "r" { sync.retryNow(); return true }
            if text == "z" && !typing && workspace.undo != nil { workspace.undoRemove(); return true }
            return false
        }
        guard !typing, flags.isEmpty else { return false }
        switch event.keyCode {
        case 125: return move(1)
        case 126: return move(-1)
        case 123: turn(-1); return true
        case 124: turn(1); return true
        case 36, 76: return activate()
        case 51, 117: return remove()
        case 49 where page == .music && media.controllable: media.playPause(); return true
        default: break
        }
        if let n = Int(text), n >= 1, n <= PanelPage.allCases.count { page = PanelPage.allCases[n - 1]; return true }
        switch text {
        case "j": return move(1)
        case "k": return move(-1)
        case "h": turn(-1); return true
        case "l": turn(1); return true
        case "x": return remove()
        case "n": return newItem()
        case "c": startCapture(); return true
        case "m" where page == .server && serverSection == .server && sync.canMute:
            if mutedAll { workspace.unmute("all") } else { muting = "all" }
            return true
        case "s" where page == .today || page == .focus: startOrPause(); return true
        case "u" where workspace.undo != nil: workspace.undoRemove(); return true
        case "p":
            guard page == .tasks || (page == .clips && clipsSection == .snippets),
                  let record = (sync.tasks + sync.notes + sync.clips).first(where: { $0.id == selected }) else { return false }
            togglePin(record)
            return true
        case "a" where page == .clips && clipsSection == .files: pickFiles(); return true
        case "/" where page == .clips && clipsSection == .snippets: wantsField = .filter; return true
        case "t": return switchSection()
        default: return false
        }
    }

    /// Escape backs out one step at a time: field, note, then the panel.
    private func escape(typing: Bool) -> Bool {
        if armed != nil { armed = nil; return true }
        if muting != nil { muting = nil; return true }
        if note != nil { closeNote(); return true }
        if (page == .today || page == .tasks) && !captureText.isEmpty { captureText = ""; return !typing }
        if typing { if !clipFilter.isEmpty && page == .clips { clipFilter = "" }; return false }
        collapse()
        return true
    }

    private func newItem() -> Bool {
        guard page == .tasks, note == nil else { return false }
        if tasksSection == .tasks { startCapture() } else { openNote(nil) }
        return true
    }

    private func switchSection() -> Bool {
        func after<T: CaseIterable & Equatable>(_ value: T) -> T {
            let all = Array(T.allCases)
            return all[((all.firstIndex(of: value) ?? 0) + 1) % all.count]
        }
        switch page {
        case .tasks where note == nil: tasksSection = after(tasksSection)
        case .clips: clipsSection = after(clipsSection)
        case .server: serverSection = after(serverSection)
        default: return false
        }
        return true
    }

    private func activate() -> Bool {
        if page == .focus { startOrPause(); return true }
        guard let id = selected else { return false }
        if page == .tasks, let task = sync.tasks.first(where: { $0.id == id }) { toggleDone(task); return true }
        if page == .tasks, let record = sync.notes.first(where: { $0.id == id }) { openNote(record); return true }
        if page == .clips, let clip = sync.clips.first(where: { $0.id == id }) {
            // Return also answers a question the row is asking.
            if armed == id { confirm(id) { workspace.redact(clip) } } else { workspace.copy(clip.text("text")) }
            return true
        }
        if page == .clips, let file = workspace.files.first(where: { $0.id == id }) {
            if armed == id { confirm(id) { workspace.delete(file) } } else { workspace.open(file) }
            return true
        }
        return false
    }

    private func remove() -> Bool {
        if page == .focus && workspace.timer.state.active { workspace.perform(.reset); return true }
        let ids = rowIDs
        guard let id = selected, let at = ids.firstIndex(of: id) else { return false }
        let neighbour = at + 1 < ids.count ? ids[at + 1] : at > 0 ? ids[at - 1] : nil
        if page == .tasks, let record = (sync.tasks + sync.notes).first(where: { $0.id == id }) {
            workspace.remove(record, record.kind == "task" ? "Task" : "Note")
            selected = neighbour
        } else if let clip = sync.clips.first(where: { $0.id == id }) {
            confirm(id) { workspace.redact(clip); selected = neighbour }
        } else if let file = workspace.files.first(where: { $0.id == id }) {
            confirm(id) { workspace.delete(file); selected = neighbour }
        }
        return true
    }
}
