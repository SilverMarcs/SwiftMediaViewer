//
//  ImageError.swift
//  CachedAsyncImage
//
//  Created by Zabir Raihan on 17/07/2025.
//

import SwiftUI
import ImageIO

/// A decoded image, scaled down to the size it was asked for.
struct LoadedImage: @unchecked Sendable {
    let image: PlatformImage
    /// The size in pixels of what it was decoded from, upright.
    let pixelSize: CGSize
}

enum ImageLoader {
    private struct Request: Hashable {
        let url: URL
        let targetSize: Int
        let revalidates: Bool
    }

    private static let loads = SharedWork<Request, LoadedImage>()

    /// - Parameter revalidates: Whether to check the web for a newer image, as
    ///   its caching headers ask, before using the one on disk.
    static func load(url: URL, targetSize: Int, revalidates: Bool = false) async throws -> LoadedImage {
        // Memory cache first. A cached image that can't serve this size is decoded again and replaced.
        if let cached = MemoryCache.shared.loadedImage(for: url, atLeast: targetSize) { return cached }
        return try await loads.value(for: Request(url: url, targetSize: targetSize, revalidates: revalidates)) {
            let data: Data
            // App sources get the target size and may answer with a smaller
            // image, so only decodes of the original data count as full size.
            var isOriginalData = true
            if let source = SMVImageSources.loader(for: url) {
                // The app's own source, which may change, so it skips the disk cache.
                isOriginalData = false
                data = try await source(url, targetSize)
            } else if !revalidates, let stored = await stored(url) {
                data = stored
            } else {
                do {
                    // Download and persist, sharing a download of the same URL already under way
                    data = try await ImageDownloads.data(from: url)
                } catch {
                    guard revalidates, !Task.isCancelled, let stored = await stored(url) else { throw error }
                    data = stored
                }
            }
            guard let loaded = await decode(data, maxPixelSize: targetSize) else { throw ImageError.loadFailed }
            await MemoryCache.shared.insert(loaded, for: url, decodedFor: targetSize, isFullSize: isOriginalData)
            return loaded
        }
    }

    /// The original data from the disk cache.
    private static func stored(_ url: URL) async -> Data? {
        ImageDownloads.isWorthStoring(url) ? await DiskCache.shared.retrieve(for: url) : nil
    }

    @concurrent
    static func decode(_ data: Data, maxPixelSize: Int) async -> LoadedImage? {
        let imageSourceOptions = [
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldAllowFloat: false
        ] as CFDictionary

        guard let imageSource = CGImageSourceCreateWithData(data as CFData, imageSourceOptions) else { return nil }

        let downsampleOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            // Here, off the main thread, rather than when it's first drawn.
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixelSize, 1),
            kCGImageSourceShouldAllowFloat: false
        ] as CFDictionary

        if let thumbnail = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, downsampleOptions) {
            return LoadedImage(image: PlatformImage(smvCGImage: thumbnail),
                               pixelSize: pixelSize(of: imageSource) ?? CGSize(width: thumbnail.width, height: thumbnail.height))
        }

        guard let image = PlatformImage.from(data: data) else { return nil }
        #if os(macOS)
        return LoadedImage(image: image, pixelSize: image.size)
        #else
        return LoadedImage(image: image, pixelSize: CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale))
        #endif
    }

    private static func pixelSize(of source: CGImageSource) -> CGSize? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}
