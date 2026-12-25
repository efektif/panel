import Foundation

public enum FocusMode: String, Codable, CaseIterable {
    case idle, focus
    case shortBreak = "short_break"
    case longBreak = "long_break"

    public static let choices: [FocusMode] = [.focus, .shortBreak, .longBreak]

    public var label: String {
        switch self {
        case .shortBreak: return "Short break"
        case .longBreak: return "Long break"
        default: return "Focus"
        }
    }

    public var defaultSeconds: Int {
        switch self {
        case .shortBreak: return 300
        case .longBreak: return 900
        default: return 1500
        }
    }
}

public struct FocusSnapshot: Codable, Equatable {
    public var revision: Int64
    public var mode: FocusMode
    public var durationSeconds: Int
    public var remainingMs: Int64
    public var endsAt: Int64?
    public var sessionsToday: Int
    public var dailyGoal: Int

    public init(revision: Int64 = 0, mode: FocusMode = .idle, durationSeconds: Int = 0, remainingMs: Int64 = 0, endsAt: Int64? = nil, sessionsToday: Int = 0, dailyGoal: Int = 4) {
        self.revision = revision
        self.mode = mode
        self.durationSeconds = durationSeconds
        self.remainingMs = remainingMs
        self.endsAt = endsAt
        self.sessionsToday = sessionsToday
        self.dailyGoal = dailyGoal
    }

    public var active: Bool { mode != .idle }
    public var running: Bool { active && endsAt != nil }

    /// Counts down on local elapsed time, so a skewed clock cannot shift it.
    public func left(elapsedMs: Int64) -> Int64 {
        max(0, remainingMs - (running ? max(0, elapsedMs) : 0))
    }
}

public enum FocusCommand: Equatable {
    case start(FocusMode, seconds: Int)
    case resume, pause, reset, complete
    case setGoal(Int)

    public func json(revision: Int64) -> [String: Any] {
        var body: [String: Any] = ["expectedRevision": revision]
        switch self {
        case .start(let mode, let seconds):
            body["action"] = "start"
            body["mode"] = mode.rawValue
            body["durationSeconds"] = seconds
        case .resume: body["action"] = "start"
        case .pause: body["action"] = "pause"
        case .reset: body["action"] = "reset"
        case .complete: body["action"] = "complete"
        case .setGoal(let goal):
            body["action"] = "set_goal"
            body["dailyGoal"] = goal
        }
        return body
    }
}

/// The timer as this device sees it: the shared one, or one of its own that was
/// started while the server was away.
public struct FocusTimer: Equatable {
    public private(set) var state = FocusSnapshot()
    public private(set) var isLocal = false
    private var anchorMs: Int64 = 0

    public init() {}

    public enum Event: Equatable { case finished(FocusMode, seconds: Int, local: Bool) }

    public func leftMs(now: Int64) -> Int64 { state.left(elapsedMs: now - anchorMs) }
    public func leftSeconds(now: Int64) -> Int { Int((leftMs(now: now) + 999) / 1000) }

    /// Takes a server snapshot. A timer running here only is kept unless the
    /// shared one is in use.
    public mutating func apply(_ next: FocusSnapshot, now: Int64) -> Event? {
        if isLocal && state.active && !next.active { return nil }
        let ended = state.running && !isLocal && !next.active && leftMs(now: now) <= 1500
        let was = state
        state = next
        isLocal = false
        anchorMs = now
        return ended ? .finished(was.mode, seconds: was.durationSeconds, local: false) : nil
    }

    /// Runs a command on this device alone. Returns nil for what needs the server.
    public mutating func applyLocally(_ command: FocusCommand, now: Int64) -> (handled: Bool, event: Event?) {
        let left = leftMs(now: now)
        switch command {
        case .start(let mode, let seconds):
            guard !state.active else { return (true, nil) }
            state.mode = mode
            state.durationSeconds = seconds
            state.remainingMs = Int64(seconds) * 1000
            state.endsAt = now + state.remainingMs
        case .resume:
            guard state.active, !state.running else { return (true, nil) }
            state.endsAt = now + left
        case .pause:
            state.remainingMs = left
            state.endsAt = nil
        case .reset:
            state.mode = .idle
            state.remainingMs = 0
            state.endsAt = nil
            isLocal = false
            return (true, nil)
        case .complete:
            return (true, finishLocally(now: now))
        case .setGoal:
            return (false, nil)
        }
        isLocal = true
        anchorMs = now
        return (true, nil)
    }

    /// Ends a local timer that ran out, or that was finished early.
    public mutating func finishLocally(now: Int64) -> Event? {
        guard state.active else { return nil }
        let was = state.mode
        let seconds = state.durationSeconds - Int(leftMs(now: now) / 1000)
        state.mode = .idle
        state.remainingMs = 0
        state.endsAt = nil
        if was == .focus { state.sessionsToday += 1 }
        isLocal = false
        return .finished(was, seconds: seconds, local: true)
    }
}

public struct PrayerLocation: Codable, Equatable {
    public var latitude: Double
    public var longitude: Double
    public var timezone: String
    public var city: String?
    public var method: String?
    public var hanafiAsr: Bool?
    public var ramadan: Bool?
    public var elevationMeters: Double?

    public init(city: String, latitude: Double, longitude: Double, timezone: String) {
        self.city = city
        self.latitude = latitude
        self.longitude = longitude
        self.timezone = timezone
        self.method = "kemenag"
        self.hanafiAsr = false
        self.ramadan = false
        self.elevationMeters = 0
    }

    public static let methods: [(id: String, label: String)] = [
        ("kemenag", "Kemenag"), ("mwl", "MWL"), ("isna", "ISNA"), ("umm_al_qura", "Umm al-Qura"),
    ]
}

public struct PrayerTime: Codable, Equatable {
    public var name: String
    public var at: Int64
    public var estimated: Bool

    public static let daily = ["fajr", "dhuhr", "asr", "maghrib", "isha"]
    public var label: String { name.prefix(1).uppercased() + name.dropFirst() }
}

public struct PrayerSchedule: Codable, Equatable {
    public var location: PrayerLocation
    public var date: String
    public var times: [PrayerTime]
    public var nextPrayer: PrayerTime?

    public var five: [PrayerTime] { times.filter { PrayerTime.daily.contains($0.name) } }

    /// Stays usable offline until the prayer the server last named has passed.
    public func next(after now: Int64) -> PrayerTime? {
        if let today = five.first(where: { $0.at > now }) { return today }
        if let nextPrayer, nextPrayer.at > now { return nextPrayer }
        return nil
    }

    /// Prayer times read in the location's own time zone, whatever this device uses.
    public func clock(_ time: PrayerTime) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        f.timeZone = TimeZone(identifier: location.timezone) ?? .current
        return f.string(from: Date(timeIntervalSince1970: Double(time.at) / 1000)) + (time.estimated ? "*" : "")
    }
}

public struct ShelfFile: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var mimeType: String
    public var sizeBytes: Int64
    public var uploadedAt: Int64
    public var expiresAt: Int64

    public static let maxBytes: Int64 = 10 * 1024 * 1024
}

public struct DropToken: Codable, Equatable {
    public var uploadUrl: String
    public var expiresAt: Int64
    public var maxUses: Int
    public var maxFileBytes: Int64
}

public struct MediaLyrics: Codable, Equatable {
    public var lrclibId: Int64?
    public var instrumental: Bool?
    public var hasSyncedLyrics: Bool?

    public init(lrclibId: Int64?, instrumental: Bool, hasSyncedLyrics: Bool) {
        self.lrclibId = lrclibId
        self.instrumental = instrumental
        self.hasSyncedLyrics = hasSyncedLyrics
    }
}

public struct MediaState: Codable, Equatable {
    public var deviceId: String
    public var playback: String
    public var title: String?
    public var artist: String?
    public var album: String?
    public var durationMs: Int64?
    public var positionMs: Int64?
    public var lyrics: MediaLyrics?

    public init(deviceId: String, playback: String) {
        self.deviceId = deviceId
        self.playback = playback
    }
}

public struct License: Codable, Equatable {
    public var tier: String
    public var clipboardLimit: Int
    public var isPro: Bool { tier == "pro" }
}

public struct CheckoutOption: Codable, Equatable, Identifiable {
    public var provider: String
    public var method: String
    public var url: String
    public var id: String { provider + method }

    public var label: String {
        switch method {
        case "qris": return "Pay with QRIS"
        case "virtual_account": return "Pay by bank transfer"
        case "telegram": return "Buy on Telegram"
        default: return "Pay from outside Indonesia"
        }
    }
}
