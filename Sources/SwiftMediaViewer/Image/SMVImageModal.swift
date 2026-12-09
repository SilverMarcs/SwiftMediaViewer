//
//  SMVImageModal.swift
//

import SwiftUI

public struct SMVImageModal<Actions: View>: View {
    let urls: [URL]
    let startIndex: Int
    let targetSize: Int
    let namespace: Namespace.ID
    let showsPageIndicator: Bool
    let actions: (Int) -> Actions

    @State private var currentIndex: Int
    /// The close button and `actions`, toggled by tapping the unzoomed image.
    @State private var showsChrome = false
    @Environment(\.dismiss) private var dismiss

    /// - Parameters:
    ///   - showsPageIndicator: Whether the paged viewer shows page dots. Defaults to `true`.
    ///   - actions: Bottom toolbar buttons for the image at the given index. Hidden until the user taps the image.
    public init(
        urls: [URL],
        startIndex: Int = 0,
        targetSize: Int,
        namespace: Namespace.ID,
        showsPageIndicator: Bool = true,
        @ViewBuilder actions: @escaping (Int) -> Actions
    ) {
        self.urls = urls
        self.startIndex = min(max(0, startIndex), max(0, urls.count - 1))
        self.targetSize = targetSize
        self.namespace = namespace
        self.showsPageIndicator = showsPageIndicator
        self.actions = actions
        self._currentIndex = State(initialValue: self.startIndex)
    }

    private var hasActions: Bool { Actions.self != EmptyView.self }

    private var sourceID: URL {
        guard currentIndex < urls.count else { return urls.first ?? URL(string: "")! }
        return urls[currentIndex]
    }

     public var body: some View {
         #if os(macOS) || os(tvOS)
         if let currentURL = urls[safe: currentIndex] {
             CachedAsyncImage(url: currentURL, targetSize: targetSize)
                 .aspectRatio(contentMode: .fit)
                 .zoomable()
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
         if hasActions {
             chromed
                 .navigationTransition(.zoom(sourceID: sourceID, in: namespace))
         } else {
             pager
                 .navigationTransition(.zoom(sourceID: sourceID, in: namespace))
         }
         #endif
     }

    #if !os(macOS) && !os(tvOS)
    /// The pager in a navigation stack, so the close button and `actions` are native toolbar items.
    private var chromed: some View {
        NavigationStack {
            pager
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItemGroup(placement: .bottomBar) {
                        actions(currentIndex)
                    }
                }
                .toolbarVisibility(showsChrome ? .visible : .hidden, for: .navigationBar)
                .toolbarVisibility(showsChrome ? .visible : .hidden, for: .bottomBar)
        }
    }

    private var pager: some View {
        TabView(selection: $currentIndex) {
            ForEach(Array(urls.enumerated()), id: \.offset) { index, s in
                CachedAsyncImage(url: s, targetSize: targetSize)
                    .aspectRatio(contentMode: .fit)
                    .zoomable(onTap: hasActions ? { toggleChrome() } : nil)
                    .tag(index)
            }
        }
        .ignoresSafeArea()
        .tabViewStyle(.page(indexDisplayMode: showsPageIndicator ? .automatic : .never))
    }

    private func toggleChrome() {
        withAnimation(.snappy) { showsChrome.toggle() }
    }
    #endif

    private func nextImage() { guard currentIndex < urls.count - 1 else { return }; currentIndex += 1 }
    private func previousImage() { guard currentIndex > 0 else { return }; currentIndex -= 1 }
}

public extension SMVImageModal where Actions == EmptyView {
    /// - Parameter showsPageIndicator: Whether the paged viewer shows page dots. Defaults to `true`.
    init(urls: [URL], startIndex: Int = 0, targetSize: Int, namespace: Namespace.ID, showsPageIndicator: Bool = true) {
        self.init(urls: urls, startIndex: startIndex, targetSize: targetSize, namespace: namespace, showsPageIndicator: showsPageIndicator) { _ in
            EmptyView()
        }
    }
}
