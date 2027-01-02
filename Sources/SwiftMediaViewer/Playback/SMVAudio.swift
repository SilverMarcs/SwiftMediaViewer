#if !os(tvOS)
import AVFoundation
import SwiftUI

/// Plays a recording in place: its title, a play button, and a line that
/// shows how far it is and drags to another moment.
///
/// It fills the width it's given, up to ``maxWidth``, and stops when it
/// leaves the screen.
public struct SMVAudio: View {
    public nonisolated static let maxWidth: CGFloat = 360
    public nonisolated static let height: CGFloat = 64

    private let media: SMVMedia
    @State private var model = AudioModel()
    @Environment(\.smvPlaybackPositions) private var positions

    public init(_ media: SMVMedia) {
        self.media = media
    }

    private var elapsedTime: some View {
        Text(SMVVideoTimeFormat.string(for: model.displayTime))
            .font(MediaCardFont.detail.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    public var body: some View {
        HStack(spacing: 12) {
            Button(action: model.togglePlayPause) {
                Image(systemName: model.playback?.isPlaying == true ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: 15))
                    .frame(width: 36, height: 36)
                    .background(.primary.opacity(0.1), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .disabled(model.isUnavailable)
            .accessibilityLabel(model.playback?.isPlaying == true ? "Pause" : "Play")
            .accessibilityHint(media.title)

            VStack(alignment: .leading, spacing: 2) {
                Text(media.title.isEmpty ? String(localized: "Audio") : media.title)
                    .font(MediaCardFont.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if model.isUnavailable {
                    Text("Unavailable")
                        .font(MediaCardFont.detail)
                        .foregroundStyle(.secondary)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            AudioScrubber(model: model)
                                .frame(minWidth: 58)
                            elapsedTime.accessibilityHidden(true)
                        }
                        elapsedTime
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: Self.maxWidth)
        .frame(height: Self.height)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .task(id: media) { await model.load(media, positions: positions) }
        .onDisappear { model.close() }
    }
}

/// Drags or taps to another moment.
private struct AudioScrubber: View {
    let model: AudioModel
    @State private var width: CGFloat = 0
    @GestureState private var isDragging = false

    var body: some View {
        let playback = model.playback
        SMVVideoScrubberTrack(progress: model.progress, thickness: playback?.isScrubbing == true ? 6 : 4, color: .primary, hasShadow: false)
            .frame(maxWidth: .infinity)
            .frame(height: 20)
            .contentShape(.rect)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDragging) { _, dragging, _ in dragging = true }
                    .onChanged { value in
                        guard let playback = model.open(), width > 0 else { return }
                        playback.beginScrubbing()
                        playback.scrub(toFraction: value.location.x / width)
                    }
            )
            .onChange(of: isDragging) {
                // A cancelled drag never reaches `onEnded`.
                if !isDragging { playback?.endScrubbing() }
            }
            .animation(.snappy(duration: 0.2), value: playback?.isScrubbing)
            .accessibilityElement()
            .accessibilityLabel("Playback position")
            .accessibilityValue(SMVVideoTimeFormat.accessibilityValue(current: model.currentTime, total: model.duration))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: model.open()?.skip(by: SMVVideoPlayback.skipInterval)
                case .decrement: model.open()?.skip(by: -SMVVideoPlayback.skipInterval)
                @unknown default: break
                }
            }
    }
}

@MainActor
@Observable
final class AudioModel {
    /// The player's state. Nil until it plays or is moved, as a player starts
    /// downloading as soon as there is one.
    private(set) var playback: SMVVideoPlayback?
    private(set) var isUnavailable = false
    /// In seconds, or zero until it's known.
    private(set) var duration: Double = 0
    /// Where it was left the last time it played.
    private var restingTime: Double = 0

    @ObservationIgnored private var media: SMVMedia?
    @ObservationIgnored private var opened: OpenedMedia?
    @ObservationIgnored private var positions: SMVPlaybackPositions?
    @ObservationIgnored private var session: PlayerSession?
    @ObservationIgnored private var ending: Task<Void, Never>?

    /// Reads how long the recording is, which also tells when it's gone.
    func load(_ media: SMVMedia, positions: SMVPlaybackPositions?) async {
        close()
        self.media = media
        self.positions = positions
        restingTime = positions?.time(of: media.url) ?? 0
        opened = OpenedMedia(media)
        let duration = try? await opened?.asset.load(.duration)
        guard !Task.isCancelled else { return }
        isUnavailable = duration == nil
        self.duration = duration.flatMap { $0.isNumeric ? $0.seconds : nil } ?? 0
    }

    /// The player, made the first time it's needed.
    @discardableResult
    func open() -> SMVVideoPlayback? {
        if let playback { return playback }
        guard let media, let opened else { return nil }
        let session = PlayerSession(media, opened: opened, positions: positions)
        let playback = SMVVideoPlayback(borrowing: session.player, duration: duration)
        session.onStop = { [weak playback] in playback?.pause() }
        ending = Task { [weak session, weak item = session.player.currentItem] in
            for await _ in NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: item) {
                session?.stop()
            }
        }
        self.session = session
        self.playback = playback
        return playback
    }

    func close() {
        ending?.cancel()
        ending = nil
        session?.stop()
        session = nil
        playback?.release()
        playback = nil
        if let media { restingTime = positions?.time(of: media.url) ?? 0 }
    }

    func togglePlayPause() {
        guard let playback = open(), let session else { return }
        if playback.isPlaying {
            session.stop()
        } else {
            if duration > 0, playback.displayTime >= duration - 0.25 { playback.skip(by: -duration) }
            session.start()
            // Shows as playing at once, while it loads too.
            playback.play()
        }
    }

    var currentTime: Double { playback?.displayTime ?? restingTime }
    var progress: Double { duration > 0 ? min(max(currentTime / duration, 0), 1) : 0 }

    /// How far it is, or how long it is until it has started.
    var displayTime: Double {
        currentTime > 0 || playback?.isPlaying == true ? currentTime : duration
    }
}
#endif
