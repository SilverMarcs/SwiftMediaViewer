#if !os(tvOS)
import SwiftUI

/// Shared by the document card and inline audio player.
enum MediaCardFont {
    #if os(macOS)
    static let title = Font.system(size: 14, weight: .medium)
    static let detail = Font.system(size: 12)
    #else
    static let title = Font.system(size: 16, weight: .medium)
    static let detail = Font.system(size: 13)
    #endif
}

/// A photo, video or recording in your own layout. Tapping it opens the viewer
/// of the ``SMVGallery`` it's in, which the person can swipe through to every
/// other tile there, in the order they're laid out.
///
/// ```swift
/// SMVGallery {
///     SMVMediaTile(cover)
///     Text(story)
///     HStack { ForEach(photosAndClips, id: \.self) { SMVMediaTile($0).aspectRatio(1, contentMode: .fit) } }
///     SMVMediaTile(voiceNote)
/// }
/// ```
///
/// It fills the space it's offered, cropped. Offered only a width, it's as
/// tall as the media is at that width. A recording is a player that works in
/// place. On the Mac, a video that has its gallery to itself does too.
public struct SMVMediaTile: View {
    private let media: SMVMedia
    private let targetSize: Int

    /// - Parameter targetSize: The largest size its picture is loaded at, in pixels.
    public init(_ media: SMVMedia, targetSize: Int = 1600) {
        self.media = media
        self.targetSize = targetSize
    }

    public var body: some View {
        TileRepresentable(media: media, targetSize: targetSize)
            .smvGalleryIfNeeded()
    }
}

private struct TileRepresentable {
    let media: SMVMedia
    let targetSize: Int
    @Environment(\.smvTileGallery) private var gallery

    @MainActor
    func makeTile() -> SMVMediaTileView {
        let tile = SMVMediaTileView(frame: .zero)
        tile.onLoad = { [weak tile] in tile?.invalidateIntrinsicContentSize() }
        return tile
    }

    @MainActor
    func update(_ tile: SMVMediaTileView) {
        tile.targetSize = targetSize
        tile.gallery = gallery
        tile.label = media.title
        tile.media = media
    }

    @MainActor
    func size(for proposal: ProposedViewSize) -> CGSize {
        if media.kind == .audio {
            return CGSize(width: min(proposal.width ?? SMVAudio.maxWidth, SMVAudio.maxWidth), height: SMVAudio.height)
        }
        if media.kind == .pdf {
            return CGSize(width: min(proposal.width ?? SMVDocument.maxWidth, SMVDocument.maxWidth), height: SMVDocument.height)
        }
        let pixels: CGSize = if case .known(let size) = SMVPictures.shared.size(of: media) { size } else { CGSize(width: 16, height: 9) }
        switch (proposal.width.flatMap { $0.isFinite ? $0 : nil }, proposal.height.flatMap { $0.isFinite ? $0 : nil }) {
        case (let width?, let height?): return CGSize(width: width, height: height)
        case (let width?, nil): return CGSize(width: width, height: width * pixels.height / pixels.width)
        case (nil, let height?): return CGSize(width: height * pixels.width / pixels.height, height: height)
        case (nil, nil): return CGSize(width: 320, height: 320 * pixels.height / pixels.width)
        }
    }
}

#if os(macOS)
extension TileRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> SMVMediaTileView { makeTile() }
    func updateNSView(_ tile: SMVMediaTileView, context: Context) { update(tile) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SMVMediaTileView, context: Context) -> CGSize? { size(for: proposal) }
}
#else
extension TileRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> SMVMediaTileView { makeTile() }
    func updateUIView(_ tile: SMVMediaTileView, context: Context) { update(tile) }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SMVMediaTileView, context: Context) -> CGSize? { size(for: proposal) }
}
#endif
#endif
