//
//  ImageCacher.swift
//  CachedAsyncImage
//
//  Created by Zabir Raihan on 16/07/2025.
//

import SwiftUI

public actor MemoryCache {
    public static let shared = MemoryCache()

    /// `NSCache` is thread-safe, so views read it synchronously while they're
    /// created; see `image(for:atLeast:)`.
    private nonisolated(unsafe) let cache = NSCache<NSString, Entry>()

    /// A decoded image and the largest target size it can serve.
    private final class Entry {
        let image: PlatformImage
        let servesUpTo: Int

        init(image: PlatformImage, servesUpTo: Int) {
            self.image = image
            self.servesUpTo = servesUpTo
        }
    }

    init() {
        cache.totalCostLimit = 1024 * 1024 * 50
    }

    #if os(macOS)
    private func cost(for image: NSImage) -> Int {
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return cg.bytesPerRow * cg.height
        }
        let w = Int(image.size.width * 2)
        let h = Int(image.size.height * 2)
        return w * h * 4
    }
    #else
    private func cost(for image: UIImage) -> Int {
        if let cg = image.cgImage {
            return cg.bytesPerRow * cg.height
        }
        let scale = image.scale
        let w = Int(image.size.width * scale)
        let h = Int(image.size.height * scale)
        return w * h * 4
    }
    #endif

    /// Caches `image`, decoded from `url` with `decodedFor` as its size limit.
    /// `isFullSize` says the decode wasn't limited: the source itself is
    /// smaller than `decodedFor`, so no larger version exists and the image
    /// serves any target size. Without it, a source smaller than the target
    /// was decoded again on every lookup.
    func insert(_ image: PlatformImage, for url: URL, decodedFor targetSize: Int, isFullSize: Bool) {
        let size = image.pixelMaxDimension
        let servesUpTo = isFullSize && size < targetSize ? Int.max : size
        let key = cacheKey(for: url) as NSString
        cache.setObject(Entry(image: image, servesUpTo: servesUpTo), forKey: key, cost: cost(for: image))
    }

    /// The cached image for `url` when it can serve `targetSize` pixels: its
    /// longer side is at least that, or it is the source at full size. Reads
    /// without waiting on the actor, so a view that already has its image
    /// shows it in its first frame instead of a placeholder.
    nonisolated func image(for url: URL, atLeast targetSize: Int) -> PlatformImage? {
        guard let entry = cache.object(forKey: cacheKey(for: url) as NSString),
              entry.servesUpTo >= targetSize else { return nil }
        return entry.image
    }

    public func clearCache() {
        cache.removeAllObjects()
    }
}
