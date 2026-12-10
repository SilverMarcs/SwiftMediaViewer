//
//  SMVGallery.swift
//  SwiftMediaViewer
//
//  Created by Zabir Raihan on 25/09/2025.
//

import SwiftUI

/// A set of images that open in one fullscreen viewer, where the user swipes
/// between them.
///
/// The gallery owns the viewer; the app owns the inline layout. Lay the
/// images out however you like in `content`, and wrap each one in an
/// ``SMVGalleryItem`` so tapping it opens the viewer on that image:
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
    let images: [URL]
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

    init(images: [URL], targetSize: Int, showsPageIndicator: Bool, content: Content, optionalActions actions: ((Int) -> Actions)?) {
        self.images = images
        self.targetSize = targetSize
        self.showsPageIndicator = showsPageIndicator
        self.content = content
        self.actions = actions
    }

    public var body: some View {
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
    /// - Parameters:
    ///   - images: Every image the viewer pages through, in order.
    ///   - targetSize: The decode size, in pixels, for the viewer's images.
    ///   - showsPageIndicator: Whether the fullscreen viewer shows page dots. Defaults to `true`.
    ///   - content: The inline layout. Wrap each image in an ``SMVGalleryItem``.
    init(images: [URL], targetSize: Int = 600, showsPageIndicator: Bool = true, @ViewBuilder content: () -> Content) {
        self.init(images: images, targetSize: targetSize, showsPageIndicator: showsPageIndicator, content: content(), optionalActions: nil)
    }
}
