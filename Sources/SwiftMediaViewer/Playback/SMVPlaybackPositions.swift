import AVFoundation
import SwiftUI

/// Remembers where videos and recordings were left, so they carry on from
/// there when they play again. Keep one for as long as that should last, such
/// as while a conversation is open, and pass it to ``SwiftUICore/View/smvPlaybackPositions(_:)``.
@MainActor
public final class SMVPlaybackPositions {
    private var times: [URL: CMTime] = [:]

    public init() {}

    /// Where it was left, in seconds.
    func time(of url: URL) -> Double { times[url]?.seconds ?? 0 }

    func resume(_ url: URL, in player: AVPlayer) {
        // Exact, as a screen recording can go many seconds between key frames.
        if let time = times[url] { player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) }
    }

    func save(_ url: URL, from player: AVPlayer) {
        // Until it loads, a player doesn't know where it is.
        guard let item = player.currentItem, item.status == .readyToPlay else { return }
        let time = player.currentTime()
        // One that played to its end starts over.
        let isFinished = item.duration.isNumeric && (item.duration - time).seconds < 0.5
        times[url] = isFinished ? nil : time
    }
}

extension EnvironmentValues {
    @Entry var smvPlaybackPositions: SMVPlaybackPositions?
}

public extension View {
    /// Plays the videos and recordings in media tiles from where `positions`
    /// says they were left. Without it, each starts over.
    func smvPlaybackPositions(_ positions: SMVPlaybackPositions?) -> some View {
        environment(\.smvPlaybackPositions, positions)
    }
}
