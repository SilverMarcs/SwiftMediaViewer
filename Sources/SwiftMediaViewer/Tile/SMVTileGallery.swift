#if !os(tvOS)
import QuickLook
import SwiftUI

/// The media tiles that open in one viewer, where the person swipes between
/// them in the order they're laid out.
///
/// ``SMVGallery`` makes one for the tiles inside it, and so does
/// ``SwiftUICore/View/smvGalleryIfNeeded()``. Read it from the environment to
/// put an ``SMVMediaTileView`` of your own in the gallery around it.
@MainActor
@Observable
public final class SMVTileGallery {
    @ObservationIgnored private let tiles = NSHashTable<SMVMediaTileView>.weakObjects()
    /// The viewer that's open. On the Mac, ``TileGalleryHost`` shows it.
    fileprivate(set) var viewing: TileViewing?
    private(set) var document: PDFPreview?

    @ObservationIgnored fileprivate(set) var positions: SMVPlaybackPositions?
    @ObservationIgnored var onPresentationChange: (@MainActor (Bool) -> Void)?

    func add(_ tile: SMVMediaTileView) { tiles.add(tile) }
    func remove(_ tile: SMVMediaTileView) { tiles.remove(tile) }

    /// The tiles on screen beside `tile` that the viewer can show, in reading
    /// order: as their container numbers them, or else from top to bottom and
    /// from the leading edge.
    private func pages(beside tile: SMVMediaTileView) -> [SMVMediaTileView] {
        guard let window = tile.window else { return [] }
        let isRightToLeft = tile.isRightToLeft
        return tiles.allObjects
            .filter { $0.window === window && !$0.isHidden && $0.media?.kind.isVisual == true }
            .map { tile -> (tile: SMVMediaTileView, place: CGRect) in
                let container: SMVPlatformView = tile.galleryContainer ?? tile
                return (tile, container.convert(container.bounds, to: nil))
            }
            .sorted { a, b in
                if let container = a.tile.galleryContainer, container === b.tile.galleryContainer {
                    return a.tile.galleryIndex < b.tile.galleryIndex
                }
                // Rounded, so a row whose tops differ by a fraction stays a row.
                #if os(macOS)
                let (top, otherTop) = (-a.place.maxY.rounded(), -b.place.maxY.rounded())
                #else
                let (top, otherTop) = (a.place.minY.rounded(), b.place.minY.rounded())
                #endif
                if top != otherTop { return top < otherTop }
                return isRightToLeft ? a.place.maxX > b.place.maxX : a.place.minX < b.place.minX
            }
            .map(\.tile)
    }

    /// Whether its viewer would have no other page.
    func hasOnly(_ tile: SMVMediaTileView) -> Bool {
        pages(beside: tile) == [tile]
    }

    // Keep Quick Look alive independently of the originating tile, which
    // can be recycled as a reply streams or scrolls.
    func open(document: PDFPreview) {
        guard viewing == nil, self.document == nil else { return }
        self.document = document
        onPresentationChange?(true)
    }

    func closeDocument() {
        guard document != nil else { return }
        document = nil
        onPresentationChange?(false)
    }

    func open(from tile: SMVMediaTileView) {
        guard viewing == nil, document == nil else { return }
        let tiles = pages(beside: tile)
        guard let index = tiles.firstIndex(of: tile) else { return }
        let viewing = TileViewing(pages: tiles.compactMap { tile in
            tile.media.map { media in
                TileViewing.Page(media: media, preview: tile.picture.map { Image(decorative: $0.cgImage, scale: 1) }, tile: tile)
            }
        }, startIndex: index, positions: positions)
        #if !os(macOS)
        guard present(viewing, from: tile) else { return }
        #endif
        self.viewing = viewing
        onPresentationChange?(true)
    }

    fileprivate func close() {
        guard viewing != nil else { return }
        viewing = nil
        onPresentationChange?(false)
    }

    #if !os(macOS)
    private func present(_ viewing: TileViewing, from tile: SMVMediaTileView) -> Bool {
        guard var presenter = tile.window?.rootViewController else { return false }
        while let presented = presenter.presentedViewController { presenter = presented }
        guard !presenter.isBeingPresented, !presenter.isBeingDismissed, tile.isDescendant(of: presenter.view) else { return false }

        let controller = TileViewerController(viewing: viewing) { self.close() }
        presenter.present(controller, animated: true)
        return true
    }
    #endif
}

private extension SMVPlatformView {
    var isRightToLeft: Bool {
        #if os(macOS)
        userInterfaceLayoutDirection == .rightToLeft
        #else
        effectiveUserInterfaceLayoutDirection == .rightToLeft
        #endif
    }
}

#if !os(macOS)
/// The viewer, which zooms out of the tile that was tapped and back into the
/// tile of whichever page it closes on.
private final class TileViewerController: UIHostingController<TileViewer> {
    private let onDismiss: () -> Void

    init(viewing: TileViewing, onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        super.init(rootView: TileViewer(viewing: viewing, dismiss: {}))
        rootView = TileViewer(viewing: viewing, dismiss: { [weak self] in self?.dismiss(animated: true) })
        overrideUserInterfaceStyle = .dark
        modalPresentationStyle = .fullScreen
        let options = Transition.ZoomOptions()
        // A sideways swipe pages, and a zoomed photo takes every drag and
        // pinch. Otherwise a downward swipe or a pinch closes it.
        options.interactiveDismissShouldBegin = { interaction in
            interaction.willBegin && !viewing.isZoomed && abs(interaction.velocity.dy) >= abs(interaction.velocity.dx)
        }
        preferredTransition = .zoom(options: options) { context in
            viewing.pages[viewing.index].tile.flatMap { Self.standIn(for: $0, in: context) }
        }
    }

    @available(*, unavailable)
    required dynamic init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { onDismiss() }
    }

    /// UIKit asserts if the view it zooms from leaves its superview while
    /// the transition starts, and a document can drop or replace its tile at
    /// any layout: as it streams in, as the phone rotates, as the keyboard
    /// returns. Zoom from a copy that only this transition owns, over the
    /// tile, so the tile itself can come and go.
    private static func standIn(for tile: SMVMediaTileView, in context: Transition.ZoomSourceViewProviderContext) -> UIView? {
        guard let container = tile.superview, tile.window != nil, !tile.isHidden, !tile.bounds.isEmpty,
              tile.isDescendant(of: context.sourceViewController.view) else { return nil }
        let standIn = UIView(frame: tile.frame)
        standIn.isUserInteractionEnabled = false
        standIn.backgroundColor = tile.backgroundColor
        standIn.clipsToBounds = tile.clipsToBounds
        standIn.layer.contents = tile.layer.contents
        standIn.layer.contentsGravity = tile.layer.contentsGravity
        standIn.layer.contentsScale = tile.layer.contentsScale
        standIn.layer.cornerRadius = tile.layer.cornerRadius
        standIn.layer.cornerCurve = tile.layer.cornerCurve
        container.insertSubview(standIn, aboveSubview: tile)
        let remove: @MainActor @Sendable () -> Void = { standIn.removeFromSuperview() }
        if let coordinator = context.zoomedViewController.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { _ in remove() }
        } else {
            // Keep it through the transition UIKit starts after this commit.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: remove)
        }
        return standIn
    }
}
#endif

// MARK: - SwiftUI

/// Gives the tiles in `content` a gallery, and shows its viewer on the Mac.
struct TileGalleryHost<Content: View>: View {
    let content: Content
    @State private var gallery = SMVTileGallery()
    @Environment(\.smvPlaybackPositions) private var positions
    @Environment(\.smvPresentationAction) private var presentationAction
    #if os(macOS)
    @Namespace private var namespace
    #endif

    var body: some View {
        // Read only when a tile is tapped or plays, so nothing observes them.
        let _ = update()
        let documentURL = gallery.document?.file
        #if os(macOS)
        let viewing = gallery.viewing
        #endif
        content
            .environment(\.smvTileGallery, gallery)
            .quickLookPreview(Binding(
                get: { documentURL },
                set: { if $0 == nil { gallery.closeDocument() } }
            ))
            #if os(macOS)
            .sheet(item: Binding(get: { viewing }, set: { if $0 == nil { gallery.close() } })) { viewing in
                sheet(for: viewing)
            }
            #endif
    }

    private func update() {
        gallery.positions = positions
        gallery.onPresentationChange = presentationAction?.perform
    }

    #if os(macOS)
    @ViewBuilder
    private func sheet(for viewing: TileViewing) -> some View {
        if viewing.pages.count == 1, let page = viewing.pages.first, page.media.kind == .image {
            NavigationStack {
                SMVImageModal(urls: [page.media.url], targetSize: TileViewing.targetSize, namespace: namespace,
                              previews: page.preview.map { [0: $0] } ?? [:])
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(role: .close) { gallery.close() }
                        }
                    }
            }
            // As wide as a page, and as tall as the photo is at that width.
            .presentationSizing(.page.fitted(horizontal: false, vertical: true))
        } else {
            TileViewer(viewing: viewing) { gallery.close() }
                .presentationSizing(.page)
        }
    }
    #endif
}

public extension EnvironmentValues {
    /// The gallery the surrounding media tiles are in. Nil outside one.
    @Entry internal(set) var smvTileGallery: SMVTileGallery?
}

/// Compares equal to any other, so setting it again on every update of an
/// ancestor doesn't update the galleries below.
struct SMVPresentationAction: Equatable {
    let perform: @MainActor (Bool) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

extension EnvironmentValues {
    @Entry var smvPresentationAction: SMVPresentationAction?
}

public extension View {
    /// Gives the media tiles inside a gallery of their own, unless they're
    /// already in an ``SMVGallery``. For a view made of tiles that should work
    /// on its own and page together with what's around it.
    func smvGalleryIfNeeded() -> some View {
        modifier(GalleryIfNeeded())
    }

    /// Runs as the viewer of any tile gallery inside opens, with true, and once
    /// it has closed, with false. Use it to hold back what can't be presented
    /// over the viewer.
    func onSMVViewerPresentation(perform action: @escaping @MainActor (_ isPresented: Bool) -> Void) -> some View {
        environment(\.smvPresentationAction, SMVPresentationAction(perform: action))
    }
}

private struct GalleryIfNeeded: ViewModifier {
    @Environment(\.smvTileGallery) private var gallery

    func body(content: Content) -> some View {
        if gallery != nil {
            content
        } else {
            TileGalleryHost(content: content)
        }
    }
}
#endif
