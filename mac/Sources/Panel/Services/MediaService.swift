import AppKit
import Combine
import PanelCore

/// What is playing on this Mac or on another device, with synced lyrics.
///
/// Local tracks come from the private MediaRemote framework. macOS 15.4 and later
/// may withhold it from apps like this one, so Music and Spotify's own
/// announcements are used when it stays silent.
@MainActor
final class MediaService: ObservableObject {
    struct Track: Equatable {
        var title = ""
        var artist = ""
        var album = ""
        var durationMs: Int64 = 0
        var positionMs: Int64 = 0
        var playing = false
        var source = ""
        var key: String { title + "\n" + artist }
    }

    @Published private(set) var local = Track()
    @Published private(set) var artwork: NSImage?
    @Published private(set) var positionMs: Int64 = 0
    @Published private(set) var lyrics: [LyricLine] = []
    @Published private(set) var instrumental = false
    @Published var remote: MediaState? {
        didSet {
            remoteAt = nowMs()
            trackChanged()
        }
    }

    weak var sync: SyncManager?

    private var localAt: Int64 = 0
    private var remoteAt: Int64 = 0
    private var fromAnnouncement = false
    private var lyricsKey = ""
    private var lyricsId: Int64?
    private var lyricsCache: [String: (id: Int64?, instrumental: Bool, lines: [LyricLine])] = [:]
    private var relayTask: Task<Void, Never>?
    private var relayTimer: Timer?
    private var relaying = false

    private typealias GetInfo = @convention(c) (DispatchQueue, @escaping @convention(block) (NSDictionary?) -> Void) -> Void
    private typealias GetPlaying = @convention(c) (DispatchQueue, @escaping @convention(block) (Bool) -> Void) -> Void
    private typealias Register = @convention(c) (DispatchQueue) -> Void
    private typealias SendCommand = @convention(c) (UInt32, UnsafeRawPointer?) -> Bool
    private typealias SetElapsed = @convention(c) (Double) -> Void
    private var getInfo: GetInfo?
    private var getPlaying: GetPlaying?
    private var command: SendCommand?
    private var setElapsed: SetElapsed?

    init() {
        loadMediaRemote()
        listenForAnnouncements()
        relayTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in if self?.local.playing == true { await self?.relay() } }
        }
    }

    // MARK: what to show

    /// Another device's track shows when nothing is playing here.
    var remoteActive: Bool {
        guard let remote, remote.deviceId != sync?.deviceId, remote.playback == "playing", !local.playing else { return false }
        // The server keeps a report for 90 seconds; past that the other device is gone.
        return nowMs() - remoteAt < 90_000 && !(remote.title ?? "").isEmpty
    }

    var track: Track {
        guard remoteActive, let remote else { return local }
        return Track(title: remote.title ?? "", artist: remote.artist ?? "", album: remote.album ?? "", durationMs: remote.durationMs ?? 0,
                     positionMs: remote.positionMs ?? 0, playing: true, source: "another device")
    }

    var controllable: Bool { !remoteActive && !local.title.isEmpty && command != nil }
    var canSeek: Bool { controllable && setElapsed != nil && local.durationMs > 0 }

    /// Moves the position on; called while the panel is open.
    func tick() {
        let now = track
        let elapsed = now.playing ? nowMs() - (remoteActive ? remoteAt : localAt) : 0
        let next = min(now.durationMs > 0 ? now.durationMs : .max, now.positionMs + max(0, elapsed))
        if next != positionMs { positionMs = next }
    }

    // MARK: controls

    func playPause() { _ = command?(2, nil) }
    func next() { _ = command?(4, nil) }
    func previous() { _ = command?(5, nil) }

    func seek(toMs ms: Int64) {
        guard canSeek else { return }
        setElapsed?(Double(ms) / 1000)
        local.positionMs = ms
        localAt = nowMs()
        tick()
        relaySoon()
    }

    // MARK: MediaRemote

    private func loadMediaRemote() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW) else { return }
        func symbol<T>(_ name: String, as type: T.Type) -> T? { dlsym(handle, name).map { unsafeBitCast($0, to: type) } }
        getInfo = symbol("MRMediaRemoteGetNowPlayingInfo", as: GetInfo.self)
        getPlaying = symbol("MRMediaRemoteGetNowPlayingApplicationIsPlaying", as: GetPlaying.self)
        command = symbol("MRMediaRemoteSendCommand", as: SendCommand.self)
        setElapsed = symbol("MRMediaRemoteSetElapsedTime", as: SetElapsed.self)
        symbol("MRMediaRemoteRegisterForNowPlayingNotifications", as: Register.self)?(DispatchQueue.main)
        for name in ["InfoDidChange", "ApplicationIsPlayingDidChange", "ApplicationDidChange"] {
            _ = NotificationCenter.default.addObserver(forName: Notification.Name("kMRMediaRemoteNowPlaying\(name)Notification"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        refresh()
    }

    private func refresh() {
        guard let getInfo, let getPlaying else { return }
        getInfo(DispatchQueue.main) { [weak self] raw in
            let info = raw as? [String: Any] ?? [:]
            getPlaying(DispatchQueue.main) { playing in
                Task { @MainActor in self?.take(info, playing: playing) }
            }
        }
    }

    private func take(_ info: [String: Any], playing: Bool) {
        func value(_ key: String) -> Any? { info["kMRMediaRemoteNowPlayingInfo\(key)"] }
        func ms(_ key: String) -> Int64 {
            let seconds = (value(key) as? NSNumber)?.doubleValue ?? 0
            return seconds.isFinite && seconds > 0 && seconds < 86_400 ? Int64(seconds * 1000) : 0
        }
        let title = value("Title") as? String ?? ""
        // Silence here must not wipe a track that Music or Spotify announced.
        if title.isEmpty && fromAnnouncement { return }
        fromAnnouncement = false
        artwork = (value("ArtworkData") as? Data).flatMap(NSImage.init(data:))
        // The position was true at the framework's own timestamp.
        let at = (value("Timestamp") as? Date).map { Int64($0.timeIntervalSince1970 * 1000) } ?? nowMs()
        take(Track(title: title, artist: value("Artist") as? String ?? "", album: value("Album") as? String ?? "",
                   durationMs: ms("Duration"), positionMs: ms("ElapsedTime"), playing: playing, source: "this Mac"), at: playing ? at : nowMs())
    }

    // MARK: Music and Spotify

    private func listenForAnnouncements() {
        for (name, source) in [("com.apple.Music.playerInfo", "Music"), ("com.spotify.client.PlaybackStateChanged", "Spotify")] {
            _ = DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] note in
                let info = note.userInfo ?? [:]
                let title = info["Name"] as? String ?? ""
                let artist = info["Artist"] as? String ?? "", album = info["Album"] as? String ?? ""
                let length = (info["Total Time"] as? NSNumber ?? info["Duration"] as? NSNumber)?.int64Value ?? 0
                let position = (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0
                let playing = info["Player State"] as? String == "Playing"
                Task { @MainActor in
                    guard let self, self.local.title.isEmpty || self.fromAnnouncement else { return }
                    self.fromAnnouncement = true
                    self.artwork = nil
                    self.take(Track(title: title, artist: artist, album: album, durationMs: length, positionMs: Int64(position * 1000), playing: playing, source: source), at: nowMs())
                }
            }
        }
    }

    private func take(_ next: Track, at: Int64) {
        let changed = next.key != local.key || next.playing != local.playing
        local = next
        localAt = at
        trackChanged()
        if changed { relaySoon() }
    }

    private func trackChanged() {
        tick()
        if track.key != lyricsKey { findLyrics() }
    }

    // MARK: relay

    func relaySoon() {
        relayTask?.cancel()
        relayTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            await self?.relay()
        }
    }

    private func relay() async {
        guard let sync, sync.link == .online, let api = sync.api else { return }
        let sharing = Settings.on("panel.shareMedia", default: true) && !local.title.isEmpty
        guard sharing || relaying else { return }
        var state = MediaState(deviceId: sync.deviceId, playback: !sharing ? "stopped" : local.playing ? "playing" : "paused")
        if sharing {
            func cut(_ text: String) -> String? { text.isEmpty ? nil : String(text.prefix(170)) }
            let elapsed = local.playing ? max(0, nowMs() - localAt) : 0
            state.title = cut(local.title)
            state.artist = cut(local.artist)
            state.album = cut(local.album)
            if local.durationMs > 0 { state.durationMs = local.durationMs }
            state.positionMs = min(local.durationMs > 0 ? local.durationMs : 86_400_000, local.positionMs + elapsed)
            if let lyricsId, lyricsKey == local.key {
                state.lyrics = MediaLyrics(lrclibId: lyricsId, instrumental: instrumental, hasSyncedLyrics: !lyrics.isEmpty)
            }
        }
        relaying = sharing
        try? await api.setMedia(state)
    }

    // MARK: lyrics

    /// Off until asked for: a lookup sends the track's title and artist to lrclib.net.
    func findLyrics() {
        let now = track
        lyricsKey = now.key
        lyrics = []
        instrumental = false
        lyricsId = nil
        guard !now.title.isEmpty, Settings.on("panel.onlineLyrics", default: false) else { return }
        if let hit = lyricsCache[now.key] { show(hit, for: now.key); return }
        var parts = URLComponents(string: "https://lrclib.net/api/get")!
        if remoteActive, let id = remote?.lyrics?.lrclibId { parts.path += "/\(id)" }
        else if now.artist.isEmpty { return }
        else {
            parts.queryItems = [URLQueryItem(name: "track_name", value: now.title), URLQueryItem(name: "artist_name", value: now.artist)]
            if !now.album.isEmpty { parts.queryItems?.append(URLQueryItem(name: "album_name", value: now.album)) }
            if now.durationMs > 0 { parts.queryItems?.append(URLQueryItem(name: "duration", value: String(now.durationMs / 1000))) }
        }
        guard let url = parts.url else { return }
        Task {
            guard let (data, response) = try? await URLSession.shared.data(from: url) else { return }
            var found: (id: Int64?, instrumental: Bool, lines: [LyricLine]) = (nil, false, [])
            if (response as? HTTPURLResponse)?.statusCode == 200, data.count < 1_000_000,
               let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                found = ((reply["id"] as? NSNumber)?.int64Value, reply["instrumental"] as? Bool ?? false, Lyrics.parse(reply["syncedLyrics"] as? String ?? ""))
            }
            lyricsCache[now.key] = found
            show(found, for: now.key)
        }
    }

    private func show(_ found: (id: Int64?, instrumental: Bool, lines: [LyricLine]), for key: String) {
        guard key == track.key else { return }
        lyrics = found.lines
        instrumental = found.instrumental
        lyricsId = found.id
        if found.id != nil { relaySoon() }
    }
}
