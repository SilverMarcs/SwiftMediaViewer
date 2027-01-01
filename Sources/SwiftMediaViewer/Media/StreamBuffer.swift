import Foundation

/// Per player. AVFoundation probes the header, often jumps to the file's
/// index at the end, then resumes at an offset it may already have requested.
/// Keep recent blocks (including reads in progress) across those cancellations.
actor StreamBuffer {
    private static let blockSize: Int64 = 256 * 1024
    private let fetch: SMVStream.Read
    private var blocks: [(offset: Int64, id: UUID, read: Task<SMVStream.Part, Error>)] = []
    private var totalLength: Int64?

    init(fetch: @escaping SMVStream.Read) {
        self.fetch = fetch
    }

    /// Returns the part of one block within the requested interval.
    func read(from offset: Int64, to end: Int64) async throws -> SMVStream.Part {
        try Task.checkCancellation()
        guard offset >= 0, end >= offset else { throw URLError(.badURL) }
        let start = offset - offset % Self.blockSize
        let read = block(at: start)
        // Leave room for an index seek after the first block. From the third
        // block on, overlap two more reads to hide network round trips.
        if let totalLength, start >= 2 * Self.blockSize {
            let limit = min(end, totalLength)
            for distance in [Self.blockSize, 2 * Self.blockSize] where distance < limit - start {
                _ = block(at: start + distance)
            }
        }

        let part = try await read.value
        let data = part.data.dropFirst(Int(offset - start)).prefix(Int(end - offset))
        return SMVStream.Part(data: data, totalLength: part.totalLength, contentType: part.contentType)
    }

    private func block(at offset: Int64) -> Task<SMVStream.Part, Error> {
        if let index = blocks.firstIndex(where: { $0.offset == offset }) {
            let block = blocks.remove(at: index)
            blocks.append(block)
            return block.read
        }
        let id = UUID()
        let read = Task {
            do {
                let part = try await fetch(offset, Int(Self.blockSize))
                guard part.totalLength >= 0, totalLength == nil || totalLength == part.totalLength,
                      part.data.count == min(Self.blockSize, max(0, part.totalLength - offset)) else {
                    throw URLError(.badServerResponse)
                }
                totalLength = part.totalLength
                return part
            } catch {
                // A failed prefetch has no waiter. Evict it immediately so a
                // later playback request can try again after a network change.
                blocks.removeAll { $0.id == id }
                throw error
            }
        }
        if blocks.count == 16 { blocks.removeFirst() } // 4 MiB per player
        blocks.append((offset, id, read))
        return read
    }
}
