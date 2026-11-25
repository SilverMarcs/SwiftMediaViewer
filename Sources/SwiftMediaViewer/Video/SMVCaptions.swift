//
//  SMVCaptions.swift
//  SwiftMediaViewer
//

import AVFoundation

/// Whether videos show the subtitles and closed captions their streams carry.
///
/// Set `SMVCaptions.mode` once, for example at launch. Each new player reads
/// it; a player that already exists keeps the mode it started with.
public enum SMVCaptions: Sendable {
    /// AVFoundation picks, following the system's Subtitles & Captioning
    /// settings and what the stream marks as default. This is the default.
    case automatic
    /// Never shows captions.
    case off
    /// Shows captions when the video has them, in the person's preferred
    /// language where possible.
    case on

    /// The mode new players use.
    @MainActor public static var mode: SMVCaptions = .automatic
}

extension SMVCaptions {
    /// Applies this mode to a new player and its item.
    @MainActor
    func apply(to player: AVPlayer, item: AVPlayerItem) {
        guard self != .automatic else { return }
        player.appliesMediaSelectionCriteriaAutomatically = false
        Task { await select(in: item) }
    }

    @MainActor
    private func select(in item: AVPlayerItem) async {
        guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) else { return }
        item.select(self == .on ? preferredOption(in: group) : nil, in: group)
    }

    /// The best full caption track: preferred language first, skipping tracks
    /// that only subtitle foreign dialogue.
    private func preferredOption(in group: AVMediaSelectionGroup) -> AVMediaSelectionOption? {
        let full = AVMediaSelectionGroup.playableMediaSelectionOptions(from: group.options)
            .filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }
        let preferred = AVMediaSelectionGroup.mediaSelectionOptions(
            from: full, filteredAndSortedAccordingToPreferredLanguages: Locale.preferredLanguages)
        return preferred.first ?? full.first
    }
}
