//
//  SMVGallery.swift
//  SwiftMediaViewer
//
//  Created by Zabir Raihan on 25/09/2025.
//

import SwiftUI

/// Media that opens in one fullscreen viewer, where the user swipes between it.
///
/// The gallery owns the viewer; the app owns the inline layout. Put an
/// ``SMVMediaTile`` wherever a photo, video or recording goes. The viewer pages
/// through the photos and videos in the order they're laid out, and on iOS it
/// zooms out of the one tapped and back into the one the user swiped to:
///
/// ```swift
/// SMVGallery {
///     SMVMediaTile(photo)
///     Text(caption)
///     SMVMediaTile(video)
/// }
/// ```
///
/// A lazy container's tiles count once they've been laid out. When the viewer
/// should page through images that haven't, or your thumbnails aren't tiles,
/// pass the images and wrap each thumbnail in an ``SMVGalleryItem``:
///
/// ```swift
/// SMVGallery(images: urls) {
///     LazyVGrid(columns: columns) {
///         ForEach(urls.indices, id: \.self) { index in
///             SMVGalleryItem(index: index) {
///                 CachedAsyncImage(url: urls[index], targetSize: 600)
///                     .scaledToFill()
///             }
///         }
///     }
/// }
/// ```
///
/// Pass `actions` to give the viewer toolbar items for the image on screen.
/// They stay hidden until the user taps the (unzoomed) image, then appear
/// alongside a close button; another tap hides them.
///
/// ```swift
/// SMVGallery(images: urls) {
///     grid
/// } actions: { index in
///     ToolbarSpacer(.flexible, placement: .bottomBar)
///     ToolbarItem(placement: .bottomBar) {
///         Button("Save", systemImage: "square.and.arrow.down") { save(index) }
///     }
/// }
/// ```
public struct SMVGallery<Content: View, Actions: ToolbarContent>: View {
    /// Nil pages through the media tiles in `content`.
    let images: [URL]?
    let targetSize: Int
    let showsPageIndicator: Bool
    let content: Content
    let actions: ((Int) -> Actions)?

    @Namespace private var galleryNamespace
    @State private var selectedIndex: Int?

    /// - Parameters:
    ///   - images: Every image the viewer pages through, in order.
    ///   - targetSize: The decode size, in pixels, for the viewer's images.
    ///   - showsPageIndicator: Whether the fullscreen viewer shows page dots. Defaults to `true`. A viewer with `actions` has no dots.
    ///   - content: The inline layout. Wrap each image in an ``SMVGalleryItem``.
    ///   - actions: Toolbar items for the image at the given index, shown when the user taps the viewer.
    public init(
        images: [URL],
        targetSize: Int = 600,
        showsPageIndicator: Bool = true,
        @ViewBuilder content: () -> Content,
        @ToolbarContentBuilder actions: @escaping (Int) -> Actions
    ) {
        self.init(images: images, targetSize: targetSize, showsPageIndicator: showsPageIndicator, content: content(), optionalActions: actions)
    }

    init(images: [URL]?, targetSize: Int, showsPageIndicator: Bool, content: Content, optionalActions actions: ((Int) -> Actions)?) {
        self.images = images
        self.targetSize = targetSize
        self.showsPageIndicator = showsPageIndicator
        self.content = content
        self.actions = actions
    }

    public var body: some View {
        if let images {
            indexed(images)
        } else {
            #if os(tvOS)
            content
            #else
            TileGalleryHost(content: content)
            #endif
        }
    }

    private func indexed(_ images: [URL]) -> some View {
        content
            .environment(\.smvGalleryContext, SMVGalleryContext(images: images, namespace: galleryNamespace) { index in
                selectedIndex = index
            })
            .conditionalFullScreen(item: $selectedIndex) { index in
                SMVImageModal(
                    urls: images,
                    startIndex: index,
                    targetSize: targetSize,
                    namespace: galleryNamespace,
                    showsPageIndicator: showsPageIndicator,
                    optionalActions: actions
                )
            }
    }
}

public extension SMVGallery where Actions == SMVNoActions {
    #if !os(tvOS)
    /// - Parameter content: The inline layout, with an ``SMVMediaTile`` for each photo, video and recording.
    init(@ViewBuilder content: () -> Content) {
        self.init(images: nil, targetSize: 0, showsPageIndicator: false, content: content(), optionalActions: nil)
    }
    #endif

    /// - Parameters:
    ///   - images: Every image the viewer pages through, in order.
    ///   - targetSize: The decode size, in pixels, for the viewer's images.
    ///   - showsPageIndicator: Whether the fullscreen viewer shows page dots. Defaults to `true`.
    ///   - content: The inline layout. Wrap each image in an ``SMVGalleryItem``.
    init(images: [URL], targetSize: Int = 600, showsPageIndicator: Bool = true, @ViewBuilder content: () -> Content) {
        self.init(images: images, targetSize: targetSize, showsPageIndicator: showsPageIndicator, content: content(), optionalActions: nil)
    }
}
