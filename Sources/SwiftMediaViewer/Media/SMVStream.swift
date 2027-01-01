import Foundation
import Synchronization

/// Reads a file over an app's own connection in parts, so a video or recording
/// of any size plays without first arriving whole.
public struct SMVStream: Sendable {
    /// Part of a file.
    public struct Part: Sendable {
        public let data: Data
        /// The whole file's length.
        public let totalLength: Int64
        /// The file's type, as a uniform type identifier such as `public.mpeg-4`.
        public let contentType: String

        public init(data: Data, totalLength: Int64, contentType: String) {
            self.data = data
            self.totalLength = totalLength
            self.contentType = contentType
        }
    }

    /// Returns `length` bytes from `offset`, or fewer only where the file ends.
    public typealias Read = @Sendable (_ offset: Int64, _ length: Int) async throws -> Part

    /// The file ended early, or changed while it was read.
    public struct IncompleteError: Error {}

    let startsImmediately: Bool
    let read: Read

    /// - Parameters:
    ///   - startsImmediately: Whether the connection is fast enough to start
    ///     playing at once, without first measuring it, such as on a local network.
    ///   - read: Reads part of the file. Asked for at most 1 MB at a time.
    public init(startsImmediately: Bool = false, read: @escaping Read) {
        self.startsImmediately = startsImmediately
        self.read = read
    }

    /// Copies the whole file to `destination`, which must not exist yet. It
    /// keeps at most three parts ahead of what's written, even if later ones
    /// arrive first.
    @concurrent
    public func copy(to destination: URL, progress: @MainActor @Sendable (Double) -> Void = { _ in }) async throws {
        try Data().write(to: destination, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        let partSize: Int64 = 1024 * 1024
        try await withThrowingTaskGroup(of: (Int64, Part).self) { group in
            var total: Int64?
            var requested: Int64 = 0
            var written: Int64 = 0
            var ready: [Int64: Data] = [:]
            repeat {
                try Task.checkCancellation()
                // The first reply tells the length.
                let limit = total ?? partSize
                while requested < limit, requested - written < 3 * partSize {
                    let offset = requested
                    let length = min(partSize, limit - offset)
                    group.addTask { [read] in
                        try Task.checkCancellation()
                        return (offset, try await read(offset, Int(length)))
                    }
                    requested += length
                }

                guard let (offset, part) = try await group.next(),
                      part.totalLength > offset, total == nil || total == part.totalLength,
                      part.data.count == min(partSize, part.totalLength - offset)
                else { throw IncompleteError() }
                total = part.totalLength
                ready[offset] = part.data
                while let data = ready.removeValue(forKey: written) {
                    try Task.checkCancellation()
                    try handle.write(contentsOf: data)
                    written += Int64(data.count)
                    await progress(Double(written) / Double(part.totalLength))
                }
            } while written != total
        }
    }
}

/// Lets an app play videos and recordings at URLs in its own scheme, such as
/// files fetched over its own connection, which AVFoundation can't reach.
/// ``SMVImageSources`` does the same for images.
public enum SMVStreamSources {
    /// The stream for a URL, or nil when it can't be reached. Called each time
    /// something at the URL is about to play.
    public typealias Source = @MainActor @Sendable (_ url: URL) -> SMVStream?

    private static let sources = Mutex<[String: Source]>([:])

    /// Plays every video and recording whose URL has `scheme` through `source`.
    public static func register(scheme: String, _ source: @escaping Source) {
        sources.withLock { $0[scheme.lowercased()] = source }
    }

    static func source(for url: URL) -> Source? {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        return sources.withLock { $0[scheme] }
    }
}
