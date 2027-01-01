//
//  SMVVideoScrubberTrack.swift
//  SwiftMediaViewer
//

#if !os(tvOS)
import SwiftUI

/// The scrubber's visible line: a faint track with the played part filled.
struct SMVVideoScrubberTrack: View {
    /// How much of the track is filled, from 0 to 1.
    let progress: Double
    let thickness: CGFloat
    var color = Color.white
    /// Keeps the line readable over a video.
    var hasShadow = true

    var body: some View {
        Capsule()
            .fill(color.opacity(0.2))
            .overlay {
                // Clip a full-width fill so its leading end stays rounded.
                Capsule()
                    .fill(color.opacity(0.75))
                    .mask {
                        Rectangle()
                            .scaleEffect(x: progress, anchor: .leading)
                    }
            }
            .frame(height: thickness)
            .shadow(color: .black.opacity(hasShadow ? 0.3 : 0), radius: 1)
    }
}
#endif
