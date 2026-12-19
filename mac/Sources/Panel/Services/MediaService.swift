import AppKit
import Combine
import Foundation

/// System-wide now playing via the private MediaRemote framework (Spotify, YouTube in a
/// browser, Music, Podcasts — whatever macOS itself reports as now playing).
@MainActor
final class MediaService: ObservableObject {
    static let shared = MediaService()

    @Published var title = ""
    @Published var artist = ""
    @Published var album = ""
    @Published var source = ""
    @Published var playing = false
    @Published var elapsed: Double = 0
    @Published var duration: Double = 0
    @Published var artwork: NSImage?
    @Published var available = false

    weak var model: PanelModel?

    private var handle: UnsafeMutableRawPointer?
    private typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping @convention(block) (NSDictionary?) -> Void) -> Void
    private typealias IsPlayingFn = @convention(c) (DispatchQueue, @escaping @convention(block) (Bool) -> Void) -> Void
    private typealias RegisterFn = @convention(c) (DispatchQueue) -> Void
    private typealias SendCommandFn = @convention(c) (UInt32, UnsafeRawPointer?) -> Bool
    private typealias SetElapsedFn = @convention(c) (Double) -> Bool
    private typealias GetAppFn = @convention(c) (DispatchQueue, @escaping @convention(block) (String?) -> Void) -> Void

    private var getInfo: GetInfoFn?
    private var getIsPlaying: IsPlayingFn?
    private var sendCommand: SendCommandFn?
    private var setElapsed: SetElapsedFn?
    private var getApp: GetAppFn?
    private var positionTimer: Timer?

    private init() {
        load()
    }

    private func load() {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        guard let h = dlopen(path, RTLD_NOW) else { return }
        handle = h
        getInfo = unsafeBitCast(dlsym(h, "MRMediaRemoteGetNowPlayingInfo"), to: GetInfoFn.self)
        getIsPlaying = unsafeBitCast(dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying"), to: IsPlayingFn.self)
        sendCommand = unsafeBitCast(dlsym(h, "MRMediaRemoteSendCommand"), to: SendCommandFn.self)
        setElapsed = unsafeBitCast(dlsym(h, "MRMediaRemoteSetElapsedTime"), to: SetElapsedFn.self)
        getApp = unsafeBitCast(dlsym(h, "MRMediaRemoteGetNowPlayingApplicationDisplayName"), to: GetAppFn.self)
        if let register = unsafeBitCast(dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications"), to: RegisterFn?.self) {
            register(DispatchQueue.main)
        }
        available = getInfo != nil && getIsPlaying != nil
        guard available else { return }

        let names = [
            "kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            "kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
        ]
        for n in names {
            NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: NSNotification.Name(n), object: nil)
        }
        refresh()
    }

    @objc func refresh() {
        guard let getInfo, let getIsPlaying else { return }
        getInfo(DispatchQueue.main) { [weak self] dict in
            Task { @MainActor in self?.apply(dict as? [String: Any] ?? [:]) }
        }
        getIsPlaying(DispatchQueue.main) { [weak self] isPlaying in
            Task { @MainActor in
                self?.playing = isPlaying
                self?.model?.nowPlayingPlaying = isPlaying
                self?.pushToModel()
            }
        }
        getApp?(DispatchQueue.main) { [weak self] name in
            Task { @MainActor in
                self?.source = name ?? ""
                self?.model?.nowPlayingSource = name ?? ""
            }
        }
        // keep elapsed time moving locally between notifications
        if positionTimer == nil {
            positionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.playing else { return }
                    if self.elapsed < self.duration { self.elapsed += 1 }
                    self.pushPosition()
                }
            }
        }
    }

    private func apply(_ info: [String: Any]) {
        title = (info["kMRMediaRemoteNowPlayingInfoTitle"] as? String) ?? ""
        artist = (info["kMRMediaRemoteNowPlayingInfoArtist"] as? String) ?? ""
        album = (info["kMRMediaRemoteNowPlayingInfoAlbum"] as? String) ?? ""
        elapsed = (info["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? NSNumber)?.doubleValue ?? 0
        duration = (info["kMRMediaRemoteNowPlayingInfoDuration"] as? NSNumber)?.doubleValue ?? 0
        if let data = info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data, let img = NSImage(data: data) {
            artwork = img
        } else {
            artwork = nil
        }
        pushToModel()
    }

    private func pushToModel() {
        guard let model else { return }
        model.nowPlayingTitle = title
        model.nowPlayingArtist = artist
        model.nowPlayingPlaying = playing
        model.nowPlayingArtwork = artwork
        model.nowPlayingPosition = elapsed
        model.nowPlayingDuration = duration
    }

    private func pushPosition() {
        model?.nowPlayingPosition = elapsed
        model?.nowPlayingDuration = duration
    }

    func playPause() {
        if playing {
            _ = sendCommand?(1, nil) // pause
        } else {
            _ = sendCommand?(0, nil) // play
        }
    }

    func next() { _ = sendCommand?(4, nil) }
    func previous() { _ = sendCommand?(5, nil) }

    func seek(to seconds: Double) {
        _ = setElapsed?(seconds)
        elapsed = seconds
        pushPosition()
    }
}
