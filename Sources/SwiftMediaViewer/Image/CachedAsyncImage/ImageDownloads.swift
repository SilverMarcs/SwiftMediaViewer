import Foundation

/// Shares one download between every view that asks for the same URL at once,
/// so an image shown twice on screen, or in a list and its detail view, is fetched once.
enum ImageDownloads {
    private static let downloads = SharedWork<URL, Data>()

    /// Downloads `url` and stores it in the disk cache, or joins a download of it already under way.
    static func data(from url: URL) async throws -> Data {
        try await downloads.value(for: url) {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let response = response as? HTTPURLResponse, !(200..<300).contains(response.statusCode) {
                throw URLError(.badServerResponse)
            }
            if isWorthStoring(url) { await DiskCache.shared.store(data, for: url) }
            return data
        }
    }

    /// Data URLs and files are already here, and a local server's images
    /// change under the same URL, so neither is kept on disk.
    static func isWorthStoring(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host()?.lowercased() else { return false }
        return !["localhost", "127.0.0.1", "::1", "0.0.0.0"].contains(host) && !host.hasSuffix(".local")
    }
}
