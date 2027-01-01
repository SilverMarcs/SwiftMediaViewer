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
        let loaded: LoadedImage
        let servesUpTo: Int

        init(_ loaded: LoadedImage, servesUpTo: Int) {
            self.loaded = loaded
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

    /// Leaves room for at least `bytes` of decoded images.
    nonisolated func raiseLimit(to bytes: Int) {
        cache.totalCostLimit = max(cache.totalCostLimit, bytes)
    }

    /// Caches an image decoded from `url` with `decodedFor` as its size limit.
    /// `isFullSize` says it came from the original: when that is smaller than
    /// `decodedFor`, no larger version exists and the image serves any target
    /// size. An app's own source may have sent a smaller version for this
    /// target, so its image serves only targets up to that one.
    func insert(_ loaded: LoadedImage, for url: URL, decodedFor targetSize: Int, isFullSize: Bool) {
        let size = loaded.image.pixelMaxDimension
        let servesUpTo = isFullSize && size < targetSize ? Int.max : max(size, targetSize)
        let key = cacheKey(for: url) as NSString
        cache.setObject(Entry(loaded, servesUpTo: servesUpTo), forKey: key, cost: cost(for: loaded.image))
    }

    /// The cached image for `url` when it can serve `targetSize` pixels: its
    /// longer side is at least that, or it's the most its source has for it. Reads
    /// without waiting on the actor, so a view that already has its image
    /// shows it in its first frame instead of a placeholder.
    nonisolated func image(for url: URL, atLeast targetSize: Int) -> PlatformImage? {
        loadedImage(for: url, atLeast: targetSize)?.image
    }

    nonisolated func loadedImage(for url: URL, atLeast targetSize: Int) -> LoadedImage? {
        guard let entry = cache.object(forKey: cacheKey(for: url) as NSString),
              entry.servesUpTo >= targetSize else { return nil }
        return entry.loaded
    }

    public func clearCache() {
        cache.removeAllObjects()
    }
}
