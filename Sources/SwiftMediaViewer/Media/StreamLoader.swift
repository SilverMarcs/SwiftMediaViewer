import AVFoundation

/// Streams a file to AVFoundation in the pieces it asks for as it plays and seeks.
final class StreamLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    /// Where the asset's requests arrive; `loads` is only touched here.
    private let queue = DispatchQueue(label: "SwiftMediaViewer.StreamLoader")
    private let buffer: StreamBuffer
    private var loads: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(_ stream: SMVStream) {
        buffer = StreamBuffer(fetch: stream.read)
    }

    /// The file as an asset that reads through this loader, which it must outlive.
    func asset(named fileName: String) -> AVURLAsset {
        // Any URL in a scheme AVFoundation doesn't know comes to the delegate.
        var components = URLComponents()
        components.scheme = "smv-stream"
        components.host = "media"
        components.path = "/" + fileName
        let asset = AVURLAsset(url: components.url ?? URL(string: "smv-stream://media/file")!)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        let id = ObjectIdentifier(loadingRequest)
        let request = LoadingRequest(value: loadingRequest)
        loads[id] = Task { [weak self] in
            guard let self else { return }
            await load(request.value)
            queue.async { [weak self] in self?.loads[id] = nil }
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        loads.removeValue(forKey: ObjectIdentifier(loadingRequest))?.cancel()
    }

    /// Answers what the request asks: the file's type and length, and the
    /// bytes it wants, fetched a piece at a time.
    private func load(_ request: AVAssetResourceLoadingRequest) async {
        let dataRequest = request.dataRequest
        var offset = dataRequest?.currentOffset ?? 0
        let end: Int64 = if let dataRequest, !dataRequest.requestsAllDataToEndOfResource {
            dataRequest.requestedOffset + Int64(dataRequest.requestedLength)
        } else {
            .max
        }
        do {
            var total = Int64.max
            repeat {
                try Task.checkCancellation()
                let part = try await buffer.read(from: offset, to: end)
                try Task.checkCancellation()
                if total == .max, let information = request.contentInformationRequest {
                    information.contentType = part.contentType
                    information.contentLength = part.totalLength
                    information.isByteRangeAccessSupported = true
                }
                total = part.totalLength
                guard let dataRequest, !part.data.isEmpty else { break }
                dataRequest.respond(with: part.data)
                offset += Int64(part.data.count)
            } while offset < min(end, total)
            request.finishLoading()
        } catch {
            guard !Task.isCancelled else { return }
            request.finishLoading(with: error)
        }
    }

    private struct LoadingRequest: @unchecked Sendable {
        let value: AVAssetResourceLoadingRequest
    }
}

/// An original opened for playback or for reading a frame, with the loader
/// that must live as long as its asset.
@MainActor
struct OpenedMedia {
    let asset: AVURLAsset
    let startsImmediately: Bool
    private let loader: StreamLoader?

    /// Nil when the app's own source can't reach it.
    init?(_ media: SMVMedia) {
        if let source = SMVStreamSources.source(for: media.url) {
            guard let stream = source(media.url) else { return nil }
            let loader = StreamLoader(stream)
            self.loader = loader
            startsImmediately = stream.startsImmediately
            asset = loader.asset(named: media.url.smvFileName)
        } else {
            loader = nil
            startsImmediately = false
            asset = AVURLAsset(url: media.url)
        }
    }

    /// A frame from early in the video, upright and scaled down to fit
    /// `maxPixelSize`. Nil if it has no video.
    func frame(maxPixelSize: Int) async -> CGImage? {
        guard let duration = try? await asset.load(.duration), duration.seconds > 0 else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        // The very first frame of a recording is often blank.
        let time = CMTime(seconds: min(1, duration.seconds / 3), preferredTimescale: 600)
        return try? await generator.image(at: time).image
    }
}
