#if !os(tvOS)
import AVKit
import SwiftUI

/// One opening of a tile gallery's viewer: its pages, in reading order, and
/// the one it's on.
@MainActor
@Observable
final class TileViewing: Identifiable {
    struct Page {
        let media: SMVMedia
        /// What its tile shows, until the full-size picture loads.
        let preview: Image?
        weak var tile: SMVMediaTileView?
    }

    /// The decode size, in pixels, for full-screen photos.
    static let targetSize = 4096

    let pages: [Page]
    let startIndex: Int
    let positions: SMVPlaybackPositions?
    var index: Int
    /// Photos zoomed in past their fitted size.
    var zoomedPages: Set<Int> = []

    init(pages: [Page], startIndex: Int, positions: SMVPlaybackPositions?) {
        self.pages = pages
        self.startIndex = startIndex
        self.positions = positions
        index = startIndex
    }

    var isZoomed: Bool { zoomedPages.contains(index) }
}

/// Photos and videos in one viewer, swiped between in the order they're laid out.
struct TileViewer: View {
    @Bindable var viewing: TileViewing
    let dismiss: () -> Void

    var body: some View {
        ScrollPager(count: viewing.pages.count, startIndex: viewing.startIndex, index: $viewing.index) { page(at: $0) }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .background(.black)
            .accessibilityAction(.escape, dismiss)
            #if os(macOS)
            .overlay { PagingButtons(index: $viewing.index, count: viewing.pages.count) }
            .onExitCommand(perform: dismiss)
            #else
            // In landscape, inset pages leave room for a neighboring page beside the current one.
            .ignoresSafeArea(.container)
            #endif
    }

    @ViewBuilder
    private func page(at position: Int) -> some View {
        let page = viewing.pages[position]
        if page.media.kind == .video {
            if viewing.index == position {
                VideoPage(media: page.media, positions: viewing.positions)
            } else {
                placeholder(page).scaledToFit()
            }
        } else {
            CachedAsyncImage(url: page.media.url, targetSize: TileViewing.targetSize) { placeholder(page) }
                .scaledToFit()
                .zoomable(onZoomChange: { zoomed in
                    if zoomed { viewing.zoomedPages.insert(position) } else { viewing.zoomedPages.remove(position) }
                })
                .accessibilityLabel(page.media.title)
        }
    }

    @ViewBuilder
    private func placeholder(_ page: TileViewing.Page) -> some View {
        if let preview = page.preview { preview.resizable() }
        else { ProgressView() }
    }
}

/// Only the page on screen owns a player, even when the pager preloads its neighbors.
private struct VideoPage: View {
    let media: SMVMedia
    let positions: SMVPlaybackPositions?
    @State private var session: PlayerSession?

    var body: some View {
        VideoPlayer(player: session?.player)
            .accessibilityLabel(media.title)
            .onAppear {
                session = PlayerSession(media, positions: positions)
                session?.start()
            }
            .onDisappear {
                session?.stop()
                session = nil
            }
    }
}
#endif
