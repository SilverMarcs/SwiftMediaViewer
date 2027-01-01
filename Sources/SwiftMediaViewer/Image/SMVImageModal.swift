//
//  SMVImageModal.swift
//

import SwiftUI

public struct SMVImageModal<Actions: ToolbarContent>: View {
    let urls: [URL]
    let startIndex: Int
    let targetSize: Int
    let namespace: Namespace.ID
    let showsPageIndicator: Bool
    let previews: [Int: Image]
    /// Toolbar items for the image at an index; `nil` for a bare viewer with no chrome.
    let actions: ((Int) -> Actions)?

    @State private var currentIndex: Int
    /// The close button and `actions`, toggled by tapping the unzoomed image.
    @State private var showsChrome = false
    /// Pages zoomed in past their fitted size. While the current one is, pinches and drags move
    /// the image instead of starting the zoom transition's interactive dismissal.
    @State private var zoomedPages: Set<Int> = []
    @Environment(\.dismiss) private var dismiss

    /// - Parameters:
    ///   - showsPageIndicator: Whether the paged viewer shows page dots. Defaults to `true`. A viewer with `actions` has no dots.
    ///   - previews: Images to show by page index until the requested images load.
    ///   - actions: Toolbar items for the image at the given index, placed where each item says
    ///     (for example `.bottomBar`, with a `ToolbarSpacer` between groups). They sit beside a
    ///     close button and stay hidden until the user taps the image.
    public init(
        urls: [URL],
        startIndex: Int = 0,
        targetSize: Int,
        namespace: Namespace.ID,
        showsPageIndicator: Bool = true,
        previews: [Int: Image] = [:],
        @ToolbarContentBuilder actions: @escaping (Int) -> Actions
    ) {
        self.init(urls: urls, startIndex: startIndex, targetSize: targetSize, namespace: namespace, showsPageIndicator: showsPageIndicator, previews: previews, optionalActions: actions)
    }

    init(
        urls: [URL],
        startIndex: Int,
        targetSize: Int,
        namespace: Namespace.ID,
        showsPageIndicator: Bool,
        previews: [Int: Image] = [:],
        optionalActions actions: ((Int) -> Actions)?
    ) {
        self.urls = urls
        self.startIndex = min(max(0, startIndex), max(0, urls.count - 1))
        self.targetSize = targetSize
        self.namespace = namespace
        self.showsPageIndicator = showsPageIndicator
        self.previews = previews
        self.actions = actions
        self._currentIndex = State(initialValue: self.startIndex)
    }

    private var sourceID: URL {
        guard currentIndex < urls.count else { return urls.first ?? URL(string: "")! }
        return urls[currentIndex]
    }

    private func photo(_ url: URL, at index: Int) -> some View {
        CachedAsyncImage(url: url, targetSize: targetSize) {
            if let preview = previews[index] {
                preview.resizable()
            } else {
                Color(.darkGray).opacity(0.1)
            }
        }
        .scaledToFit()
    }

     public var body: some View {
         #if os(macOS) || os(tvOS)
         if let currentURL = urls[safe: currentIndex] {
             photo(currentURL, at: currentIndex)
                 .zoomable()
                 .id(currentURL)
                 .frame(maxWidth: .infinity, maxHeight: .infinity)
                 .overlay {
                     if urls.count > 1 {
                         HStack {
                             Button(action: previousImage) { Image(systemName: "chevron.left") }
                                 #if os(tvOS)
                                 .buttonStyle(.bordered)
                                 #else
                                 .controlSize(.extraLarge)
                                 .buttonStyle(.glass)
                                 .buttonBorderShape(.circle)
                                 // Arrow keys page through the images in the sheet.
                                 .keyboardShortcut(.leftArrow, modifiers: [])
                                 #endif
                                 .disabled(currentIndex == 0)
                             
                             Spacer()
                             
                             Button(action: nextImage) { Image(systemName: "chevron.right") }
                                 #if os(tvOS)
                                 .buttonStyle(.bordered)
                                 #else
                                 .controlSize(.extraLarge)
                                 .buttonStyle(.glass)
                                 .buttonBorderShape(.circle)
                                 // Arrow keys page through the images in the sheet.
                                 .keyboardShortcut(.rightArrow, modifiers: [])
                                 #endif
                                 .disabled(currentIndex == urls.count - 1)
                         }
                         .padding(.horizontal)
                     }
                 }
         }
         #else
         Group {
             if let actions {
                 chromed(actions)
             } else {
                 pager
             }
         }
         .navigationTransition(.zoom(sourceID: sourceID, in: namespace))
         .interactiveDismissDisabled(zoomedPages.contains(currentIndex))
         #endif
     }

    #if !os(macOS) && !os(tvOS)
    /// The pager in a navigation stack, so the close button and `actions` are native toolbar items.
    private func chromed(_ actions: @escaping (Int) -> Actions) -> some View {
        NavigationStack {
            scrollPager
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                    }
                    actions(currentIndex)
                }
                .toolbarVisibility(showsChrome ? .visible : .hidden, for: .navigationBar)
                .toolbarVisibility(showsChrome ? .visible : .hidden, for: .bottomBar)
        }
    }

    private var pager: some View {
        TabView(selection: $currentIndex) {
            ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                photo(url, at: index)
                    .zoomable(onZoomChange: { setZoomed($0, page: index) })
                    // A page-style `TabView` insets its pages by the safe area even when it
                    // ignores it itself, which shrank the image clear of the status bar and
                    // home indicator.
                    .ignoresSafeArea()
                    .tag(index)
            }
        }
        .ignoresSafeArea()
        .tabViewStyle(.page(indexDisplayMode: showsPageIndicator ? .automatic : .never))
    }

    /// A paging scroll view in place of the page-style `TabView`, which insets its pages by the
    /// toolbars, so showing or hiding them moved the image. This one lays every page out against
    /// the full screen.
    private var scrollPager: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                    photo(url, at: index)
                        .zoomable(onTap: { toggleChrome() }, onZoomChange: { setZoomed($0, page: index) })
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(index)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        // Lay out the initial page before SwiftUI begins tracking the visible ID.
        .defaultScrollAnchor(UnitPoint(x: CGFloat(startIndex) / CGFloat(max(1, urls.count - 1)), y: 0.5), for: .initialOffset)
        .scrollPosition(id: Binding(get: { currentIndex }, set: { if let index = $0 { currentIndex = index } }))
        .scrollIndicators(.hidden)
        .scrollEdgeEffectHidden()
        .ignoresSafeArea()
    }

    private func setZoomed(_ zoomed: Bool, page: Int) {
        if zoomed {
            zoomedPages.insert(page)
        } else {
            zoomedPages.remove(page)
        }
    }

    private func toggleChrome() {
        withAnimation(.snappy) { showsChrome.toggle() }
    }
    #endif

    private func nextImage() { guard currentIndex < urls.count - 1 else { return }; currentIndex += 1 }
    private func previousImage() { guard currentIndex > 0 else { return }; currentIndex -= 1 }
}

/// The `Actions` type of a viewer without toolbar items.
public typealias SMVNoActions = ToolbarItem<(), EmptyView>

public extension SMVImageModal where Actions == SMVNoActions {
    /// - Parameters:
    ///   - showsPageIndicator: Whether the paged viewer shows page dots. Defaults to `true`.
    ///   - previews: Images to show by page index until the requested images load.
    init(
        urls: [URL],
        startIndex: Int = 0,
        targetSize: Int,
        namespace: Namespace.ID,
        showsPageIndicator: Bool = true,
        previews: [Int: Image] = [:]
    ) {
        self.init(urls: urls, startIndex: startIndex, targetSize: targetSize, namespace: namespace, showsPageIndicator: showsPageIndicator, previews: previews, optionalActions: nil)
    }
}
