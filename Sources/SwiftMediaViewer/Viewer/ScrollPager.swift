import SwiftUI

/// Full-size pages swiped sideways. A paging scroll view rather than a
/// page-style `TabView`, which insets its pages by the toolbars, so showing or
/// hiding them moves the page. This one lays every page out against the full screen.
struct ScrollPager<Page: View>: View {
    let count: Int
    let startIndex: Int
    @Binding var index: Int
    @ViewBuilder let page: (Int) -> Page

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { position in
                    page(position)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .clipped()
                        .id(position)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        // Lay out the initial page before SwiftUI begins tracking the visible ID.
        .defaultScrollAnchor(UnitPoint(x: CGFloat(startIndex) / CGFloat(max(1, count - 1)), y: 0.5), for: .initialOffset)
        .scrollPosition(id: Binding(get: { index }, set: { if let next = $0 { index = next } }), anchor: .center)
        .scrollIndicators(.hidden)
        .scrollEdgeEffectHidden()
    }
}
