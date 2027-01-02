import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// A photo, video, recording or PDF: where it is, and what's known about it before
/// it loads.
public struct SMVMedia: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case image, video, audio, pdf

        public var isVisual: Bool { self == .image || self == .video }
    }

    /// Optional facts about a PDF, available without downloading it.
    public var pageCount: Int?
    public var byteCount: Int64?

    /// The original. A URL in an app's own scheme loads through
    /// ``SMVImageSources`` and plays through ``SMVStreamSources``.
    public var url: URL
    public var kind: Kind
    /// What VoiceOver reads and a recording is titled. Defaults to the file name.
    public var title: String
    /// Its size in pixels, when known ahead, so it takes its place at once
    /// instead of moving what's around it once it loads.
    public var pixelSize: CGSize?
    /// A PDF's optional cover or a video's poster. Videos without a poster use a frame.
    public var posterURL: URL?

    /// - Parameter kind: Read from the URL's file extension when left out,
    ///   with anything unknown taken as an image.
    public init(_ url: URL, kind: Kind? = nil, title: String? = nil, pixelSize: CGSize? = nil, posterURL: URL? = nil) {
        self.url = url
        self.kind = kind ?? Kind(url: url)
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.title = title.isEmpty ? url.smvFileName : title
        self.pixelSize = pixelSize.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        self.posterURL = posterURL
    }
}

public extension SMVMedia.Kind {
    /// What a URL's file extension says it is, or an image when it doesn't.
    init(url: URL) {
        let pathExtension = url.scheme?.lowercased() == "data" ? "" : url.pathExtension.lowercased()
        let type = UTType(filenameExtension: pathExtension)
        if type?.conforms(to: .pdf) == true {
            self = .pdf
        } else if type?.conforms(to: .audio) == true {
            self = .audio
        } else if type?.conforms(to: .movie) == true || pathExtension == "m3u8" {
            self = .video
        } else {
            self = .image
        }
    }
}

extension URL {
    /// The last part of its path, or empty for one that has none, such as a data URL.
    var smvFileName: String {
        guard scheme?.lowercased() != "data" else { return "" }
        let name = lastPathComponent
        return name == "/" ? "" : name
    }
}
