import Foundation
import UniformTypeIdentifiers

/// The file a photo or video is, for an app it's dragged to.
struct OriginalFile: Sendable {
    let name: String
    let contentType: UTType
    private let media: SMVMedia

    /// Nil when its name doesn't say what it is, or its bytes can't be read.
    init?(_ media: SMVMedia) {
        // A web image's name may hold an encoded slash.
        let name = media.url.smvFileName.replacing("/", with: "-")
        guard !name.isEmpty, let type = UTType(filenameExtension: media.url.pathExtension),
              type.conforms(to: .image) || type.conforms(to: .movie),
              SMVStreamSources.source(for: media.url) != nil || ["http", "https", "file"].contains(media.url.scheme?.lowercased()) else { return nil }
        self.name = name
        contentType = type
        self.media = media
    }

    /// Writes it to `destination`, which doesn't exist yet.
    @concurrent
    func write(to destination: URL) async throws {
        if let source = SMVStreamSources.source(for: media.url) {
            guard let stream = await source(media.url) else { throw URLError(.fileDoesNotExist) }
            try await stream.copy(to: destination)
        } else if media.url.isFileURL {
            try FileManager.default.copyItem(at: media.url, to: destination)
        } else {
            let (download, _) = try await URLSession.shared.download(from: media.url)
            try FileManager.default.moveItem(at: download, to: destination)
        }
    }

    /// Writes it to a folder of its own, for an app that takes a file at a
    /// URL. Remove the folder when it's been read.
    func writeToTemporaryFolder() async throws -> URL {
        let folder = URL.temporaryDirectory.appending(component: "SwiftMediaViewer-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(component: name)
        do {
            try await write(to: file)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return file
    }
}
