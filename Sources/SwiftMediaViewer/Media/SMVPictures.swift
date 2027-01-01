import CoreGraphics
import Foundation

/// What shows for a photo or video: the photo itself, or the video's poster.
public struct SMVPicture: @unchecked Sendable {
    public let cgImage: CGImage
    /// The original's size in pixels, which may be larger than `cgImage`.
    public let pixelSize: CGSize

    /// The memory it takes decoded, in bytes.
    public var byteCount: Int { cgImage.bytesPerRow * cgImage.height }

    init?(_ loaded: LoadedImage) {
        guard let image = loaded.image.smvCGImage else { return nil }
        cgImage = image
        pixelSize = loaded.pixelSize
    }
}

/// Loads the pictures media tiles show, and remembers their sizes, so a
/// layout that depends on them can be worked out without waiting for a view.
///
/// Decoded pictures are in the same cache every other view of this package
/// uses. Their sizes, and which ones failed, are kept after they leave it, so
/// one that loads again keeps its place.
@MainActor
public final class SMVPictures {
    public enum Size: Hashable, Sendable {
        /// Not loaded yet, and not given ahead.
        case unknown
        /// In pixels.
        case known(CGSize)
        /// It couldn't be loaded.
        case unavailable
    }

    public static let shared = SMVPictures()

    /// Loads a failed picture again when something shows it after this long.
    private static let retryInterval: Duration = .seconds(30)
    private static let frames = SharedWork<SMVMedia, LoadedImage>()

    private var pixelSizes: [URL: CGSize] = [:]
    private var failures: [URL: ContinuousClock.Instant] = [:]

    private init() {
        // Long documents keep many pictures near the screen.
        MemoryCache.shared.raiseLimit(to: 192 * 1024 * 1024)
    }

    public func size(of media: SMVMedia) -> Size {
        let url = media.pictureURL
        if let loaded = pixelSizes[url] {
            // An app's source can send a scaled down picture. Same shape, so
            // keep the size its place was made for.
            if let given = media.pixelSize, abs(given.width * loaded.height / (given.height * loaded.width) - 1) < 0.02 { return .known(given) }
            return .known(loaded)
        }
        if failures[url] != nil { return .unavailable }
        return media.pixelSize.map(Size.known) ?? .unknown
    }

    /// The picture, if it's in memory at this size in pixels or larger.
    public func cached(_ media: SMVMedia, targetSize: Int) -> SMVPicture? {
        guard media.kind != .audio,
              let picture = MemoryCache.shared.loadedImage(for: media.pictureURL, atLeast: targetSize).flatMap(SMVPicture.init) else { return nil }
        // Another view of this package may have loaded it.
        pixelSizes[media.pictureURL] = picture.pixelSize
        return picture
    }

    /// Loads the picture, sharing one load between everyone asking for it.
    /// Nil when it fails or is cancelled, and for a recording, which has none.
    @discardableResult
    public func load(_ media: SMVMedia, targetSize: Int) async -> SMVPicture? {
        guard media.kind != .audio else { return nil }
        if let cached = cached(media, targetSize: targetSize) { return cached }
        let url = media.pictureURL
        let loaded: LoadedImage? = if media.kind == .video, media.posterURL == nil {
            try? await frame(of: media, targetSize: targetSize)
        } else {
            try? await ImageLoader.load(url: url, targetSize: targetSize, revalidates: true)
        }
        guard let picture = loaded.flatMap(SMVPicture.init) else {
            guard !Task.isCancelled else { return nil }
            pixelSizes[url] = nil
            failures[url] = .now
            return nil
        }
        pixelSizes[url] = picture.pixelSize
        failures[url] = nil
        return picture
    }

    /// Whether showing it should load it, which isn't so right after it failed.
    func isWorthLoading(_ media: SMVMedia) -> Bool {
        guard let failedAt = failures[media.pictureURL] else { return true }
        return ContinuousClock.now - failedAt >= Self.retryInterval
    }

    private func frame(of video: SMVMedia, targetSize: Int) async throws -> LoadedImage {
        try await Self.frames.value(for: video) {
            guard let opened = await OpenedMedia(video), let frame = await opened.frame(maxPixelSize: targetSize) else { throw ImageError.loadFailed }
            let loaded = LoadedImage(image: PlatformImage(smvCGImage: frame), pixelSize: CGSize(width: frame.width, height: frame.height))
            await MemoryCache.shared.insert(loaded, for: video.url, decodedFor: targetSize, isFullSize: false)
            return loaded
        }
    }
}

extension SMVMedia {
    /// What its picture is cached under.
    var pictureURL: URL { kind == .video ? posterURL ?? url : url }
}
