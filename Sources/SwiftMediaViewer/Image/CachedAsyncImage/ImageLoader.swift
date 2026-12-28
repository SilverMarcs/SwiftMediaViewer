//
//  ImageError.swift
//  CachedAsyncImage
//
//  Created by Zabir Raihan on 17/07/2025.
//

import SwiftUI
import ImageIO

class ImageLoader {
    static func loadAndGetImage(url: URL, targetSize: Int) async throws -> PlatformImage {
        // Memory cache first. A cached image that can't serve this size is decoded again and replaced.
        if let cachedImage = MemoryCache.shared.image(for: url, atLeast: targetSize) {
            return cachedImage
        }

        do {
            let image: PlatformImage?
            // App sources get the target size and may answer with a smaller
            // image, so only decodes of the original data count as full size.
            var isOriginalData = true

            if let source = SMVImageSources.loader(for: url) {
                // The app's own source, which may change, so it skips the disk cache.
                isOriginalData = false
                image = await loadImage(from: try await source(url, targetSize), maxPixelSize: targetSize)
            } else if let diskData = await DiskCache.shared.retrieve(for: url) {
                // Disk cache: original data by URL (hashing internal to DiskCache)
                image = await loadImage(from: diskData, maxPixelSize: targetSize)
            } else {
                // Download and persist
                let (data, _) = try await URLSession.shared.data(from: url)
                await DiskCache.shared.store(data, for: url)
                image = await loadImage(from: data, maxPixelSize: targetSize)
            }

            if let finalImage = image {
                await MemoryCache.shared.insert(finalImage, for: url, decodedFor: targetSize, isFullSize: isOriginalData)
                return finalImage
            }
            throw ImageError.loadFailed
        } catch {
            throw ImageError.loadFailed
        }
    }

    static func loadImage(from data: Data, maxPixelSize: Int) async -> PlatformImage? {
        await Task.detached(priority: .userInitiated) {
            let imageSourceOptions = [
                kCGImageSourceShouldCache: false,
                kCGImageSourceShouldAllowFloat: false
            ] as CFDictionary

            guard let imageSource = CGImageSourceCreateWithData(data as CFData, imageSourceOptions) else {
                return nil
            }

            let downsampleOptions = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: false,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(maxPixelSize, 1),
                kCGImageSourceShouldAllowFloat: false
            ] as CFDictionary

            if let thumb = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, downsampleOptions) {
                #if os(macOS)
                return NSImage(cgImage: thumb, size: .zero)
                #else
                return UIImage(cgImage: thumb, scale: 1.0, orientation: .up)
                #endif
            }

            #if os(macOS)
            return NSImage(data: data)
            #else
            return UIImage(data: data, scale: 1.0)
            #endif
        }.value
    }
}
