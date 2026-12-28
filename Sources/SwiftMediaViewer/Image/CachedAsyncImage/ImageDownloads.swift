import Foundation

/// Shares one download between every view that asks for the same URL at once,
/// so an image shown twice on screen, or in a list and its detail view, is fetched once.
actor ImageDownloads {
    static let shared = ImageDownloads()

    private struct Download {
        let id: UUID
        let task: Task<Data, Error>
        var waiters: Int
    }

    private var downloads: [URL: Download] = [:]

    /// Downloads `url` and stores it in the disk cache, or joins a download of it already under way.
    /// The download is cancelled only when every caller waiting on it has been cancelled.
    func data(from url: URL) async throws -> Data {
        let download: Download
        if var existing = downloads[url] {
            existing.waiters += 1
            download = existing
        } else {
            download = Download(id: UUID(), task: Task {
                let (data, _) = try await URLSession.shared.data(from: url)
                await DiskCache.shared.store(data, for: url)
                return data
            }, waiters: 1)
        }
        downloads[url] = download

        let id = download.id
        defer {
            if downloads[url]?.id == id { downloads[url] = nil }
        }
        return try await withTaskCancellationHandler {
            try await download.task.value
        } onCancel: {
            Task { await self.leave(url, id: id) }
        }
    }

    private func leave(_ url: URL, id: UUID) {
        guard var download = downloads[url], download.id == id else { return }
        download.waiters -= 1
        if download.waiters > 0 {
            downloads[url] = download
        } else {
            download.task.cancel()
            downloads[url] = nil
        }
    }
}
