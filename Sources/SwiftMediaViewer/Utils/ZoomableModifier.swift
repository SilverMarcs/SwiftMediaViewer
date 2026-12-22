//
//  ZoomableModifier.swift
//  ImageViewer
// https://github.com/ryohey/Zoomable/blob/525c0e1784825261b84d21c5cd5a159245a40ea6/Sources/Zoomable/Zoomable.swift
//
//
//  ZoomableModifier.swift
//  ImageViewer
//

import SwiftUI

struct ZoomableModifier: ViewModifier {
    let minZoomScale: CGFloat
    let doubleTapZoomScale: CGFloat
    /// A single tap on the unzoomed content. It waits for a double tap to fail.
    var onTap: (() -> Void)?
    /// Whether the content is zoomed in past its fitted size, reported as it changes, as `false`
    /// when the content leaves the screen and again when it comes back.
    var onZoomChange: ((Bool) -> Void)?

    @State private var lastTransform: CGAffineTransform = .identity
    @State private var transform: CGAffineTransform = .identity
    @State private var contentSize: CGSize = .zero

    @ViewBuilder
    func body(content: Content) -> some View {
        if let onTap {
            gestures(content)
                .gesture(doubleTapGesture.exclusively(before: TapGesture().onEnded {
                    if transform.isIdentity { onTap() }
                }))
        } else {
            gestures(content)
                .gesture(doubleTapGesture)
        }
    }

    private func gestures(_ content: Content) -> some View {
        content
            .background(alignment: .topLeading) {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            contentSize = proxy.size
                        }
                }
            }
            .animatableTransformEffect(transform)
            .gesture(dragGesture, including: transform == .identity ? .none : .all)
            .gesture(magnificationGesture)
            .onChange(of: isZoomedIn) { _, zoomedIn in onZoomChange?(zoomedIn) }
            .onAppear { if isZoomedIn { onZoomChange?(true) } }
            .onDisappear { if isZoomedIn { onZoomChange?(false) } }
    }

    /// Scaled up, or in a gesture that began scaled up. A pinch that starts zoomed in keeps
    /// counting as zoomed until it ends, even once it shrinks below the fitted size, so it can't
    /// turn into the zoom transition's dismissal halfway through.
    private var isZoomedIn: Bool {
        !lastTransform.isIdentity || transform.scaleX > 1
    }

    // MARK: - Gestures

    // Pinch / magnification
    #if os(tvOS)
    private var magnificationGesture: some Gesture {
        TapGesture().map { _ in () }
    }
    #else
    private var magnificationGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0)
            .onChanged { value in
                let newTransform = CGAffineTransform.anchoredScale(
                    scale: value.magnification,
                    anchor: value.startAnchor.scaledBy(contentSize)
                )

                withAnimation(.interactiveSpring) {
                    transform = lastTransform.concatenating(newTransform)
                }
            }
            .onEnded { _ in
                onEndGesture()
            }
    }
    #endif

    // Double tap
    #if os(tvOS)
    private var doubleTapGesture: some Gesture {
        TapGesture(count: 2)
            .onEnded {
                let anchor = CGPoint(
                    x: contentSize.width / 2,
                    y: contentSize.height / 2
                )

                let newTransform: CGAffineTransform =
                    if transform.isIdentity {
                        .anchoredScale(scale: doubleTapZoomScale, anchor: anchor)
                    } else {
                        .identity
                    }

                withAnimation(.easeInOut(duration: 0.3)) {
                    transform = newTransform
                    lastTransform = newTransform
                }
            }
    }
    #else
    private var doubleTapGesture: some Gesture {
        SpatialTapGesture(count: 2)
            .onEnded { value in
                let newTransform: CGAffineTransform =
                    if transform.isIdentity {
                        .anchoredScale(scale: doubleTapZoomScale, anchor: value.location)
                    } else {
                        .identity
                    }

                withAnimation(.easeInOut(duration: 0.3)) {
                    transform = newTransform
                    lastTransform = newTransform
                }
            }
    }
    #endif

    // Drag / pan
    #if os(tvOS)
    private var dragGesture: some Gesture {
        TapGesture().map { _ in () }
    }
    #else
    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                withAnimation(.interactiveSpring) {
                    transform = lastTransform.translatedBy(
                        x: value.translation.width / max(transform.scaleX, .leastNonzeroMagnitude),
                        y: value.translation.height / max(transform.scaleY, .leastNonzeroMagnitude)
                    )
                }
            }
            .onEnded { _ in
                onEndGesture()
            }
    }
    #endif

    // MARK: - Logic

    private func onEndGesture() {
        let newTransform = limitTransform(transform)

        withAnimation(.snappy(duration: 0.1)) {
            transform = newTransform
            lastTransform = newTransform
        }
    }

    private func limitTransform(_ transform: CGAffineTransform) -> CGAffineTransform {
        let scaleX = transform.scaleX
        let scaleY = transform.scaleY

        if scaleX < minZoomScale || scaleY < minZoomScale {
            return .identity
        }

        let maxX = contentSize.width * (scaleX - 1)
        let maxY = contentSize.height * (scaleY - 1)

        if transform.tx > 0
            || transform.tx < -maxX
            || transform.ty > 0
            || transform.ty < -maxY
        {
            let tx = min(max(transform.tx, -maxX), 0)
            let ty = min(max(transform.ty, -maxY), 0)
            var transform = transform
            transform.tx = tx
            transform.ty = ty
            return transform
        }

        return transform
    }
}

// MARK: - Public API

extension View {
    /// Zoomable content that also reports single taps while unzoomed, and whether it is zoomed in.
    func zoomable(onTap: (() -> Void)? = nil, onZoomChange: @escaping (Bool) -> Void) -> some View {
        modifier(ZoomableModifier(minZoomScale: 1, doubleTapZoomScale: 3, onTap: onTap, onZoomChange: onZoomChange))
    }
}

public extension View {
    @ViewBuilder
    func zoomable(
        minZoomScale: CGFloat = 1,
        doubleTapZoomScale: CGFloat = 3
    ) -> some View {
        modifier(ZoomableModifier(
            minZoomScale: minZoomScale,
            doubleTapZoomScale: doubleTapZoomScale
        ))
    }

    @ViewBuilder
    func zoomable(
        minZoomScale: CGFloat = 1,
        doubleTapZoomScale: CGFloat = 3,
        outOfBoundsColor: Color = .clear
    ) -> some View {
        GeometryReader { _ in
            ZStack {
                outOfBoundsColor
                self.zoomable(
                    minZoomScale: minZoomScale,
                    doubleTapZoomScale: doubleTapZoomScale
                )
            }
        }
    }
}

// MARK: - Helpers

private extension View {
    @ViewBuilder
    func animatableTransformEffect(_ transform: CGAffineTransform) -> some View {
        scaleEffect(
            x: transform.scaleX,
            y: transform.scaleY,
            anchor: .zero
        )
        .offset(x: transform.tx, y: transform.ty)
    }
}

private extension UnitPoint {
    func scaledBy(_ size: CGSize) -> CGPoint {
        .init(
            x: x * size.width,
            y: y * size.height
        )
    }
}

private extension CGAffineTransform {
    static func anchoredScale(scale: CGFloat, anchor: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: anchor.x, y: anchor.y)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -anchor.x, y: -anchor.y)
    }

    var scaleX: CGFloat {
        sqrt(a * a + c * c)
    }

    var scaleY: CGFloat {
        sqrt(b * b + d * d)
    }
}
