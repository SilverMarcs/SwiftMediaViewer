import AVFoundation

/// What's playing in media tiles and in the viewer they open. One thing plays
/// at a time: starting another pauses it.
public enum SMVPlayback {
    /// Pauses what's playing and, on iOS, gives up the audio session, such as
    /// before the app records.
    @MainActor
    public static func stop() {
        PlayerSession.current?.stop()
    }
}

/// One video or recording and what it needs to play: its stream, where it was
/// left, and its turn to be heard.
@MainActor
final class PlayerSession {
    private(set) static weak var current: PlayerSession?

    let player: AVPlayer
    private let url: URL
    private let opened: OpenedMedia
    private let positions: SMVPlaybackPositions?
    /// Runs when another session, or the app, stops this one.
    var onStop: (() -> Void)?
    private var statusObservation: NSKeyValueObservation?

    /// Nil when the app's own source can't reach it.
    convenience init?(_ media: SMVMedia, positions: SMVPlaybackPositions?) {
        guard let opened = OpenedMedia(media) else { return nil }
        self.init(media, opened: opened, positions: positions)
    }

    init(_ media: SMVMedia, opened: OpenedMedia, positions: SMVPlaybackPositions?) {
        self.opened = opened
        self.positions = positions
        url = media.url
        player = AVPlayer(playerItem: AVPlayerItem(asset: opened.asset))
        positions?.resume(url, in: player)
        // AVKit's own controls can start it again after something else played.
        statusObservation = Self.observePlaying(player) { [weak self] in
            Task { @MainActor in
                guard let self, self.player.timeControlStatus != .paused else { return }
                self.takeTurn()
            }
        }
    }

    /// Observes from a nonisolated context, because KVO may call back on any thread.
    private nonisolated static func observePlaying(_ player: AVPlayer, _ changed: @escaping @Sendable () -> Void) -> NSKeyValueObservation {
        player.observe(\.timeControlStatus) { _, _ in changed() }
    }

    func start() {
        takeTurn()
        // Skip the bandwidth estimate for a fast connection, keeping stall recovery enabled.
        if opened.startsImmediately { player.playImmediately(atRate: 1) }
        else { player.play() }
    }

    /// Stops what else plays, and plays aloud even with the ringer off.
    private func takeTurn() {
        guard Self.current !== self else { return }
        Self.current?.stop()
        Self.current = self
        #if !os(macOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        #endif
    }

    func stop() {
        player.pause()
        positions?.save(url, from: player)
        guard Self.current === self else { return }
        Self.current = nil
        #if !os(macOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.soloAmbient, mode: .default)
        #endif
        onStop?()
    }
}
