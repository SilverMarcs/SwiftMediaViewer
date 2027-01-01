import Foundation
import Testing
@testable import SwiftMediaViewer

struct StreamTests {
    // MARK: Playback

    @Test func overlappingReadsShareBlocks() async throws {
        let file = HugeFile()
        let buffer = StreamBuffer { try await file.read($0, $1) }
        async let probe = buffer.read(from: 0, to: 2)
        async let overlap = buffer.read(from: 1, to: 5)
        let (header, slice) = try await (probe, overlap)
        #expect(await file.offsets == [0])
        #expect(header.data == Data([0, 1]) && slice.data == Data([1, 2, 3, 4]))

        let end = header.totalLength
        #expect(try await buffer.read(from: end - 3, to: .max).data.count == 3)
        #expect(try await buffer.read(from: end, to: .max).data.isEmpty)
        let start = try await buffer.read(from: 0, to: .max)
        let size = Int64(start.data.count)
        #expect(try await buffer.read(from: size - 2, to: size + 2).data == start.data.suffix(2))
        #expect(try await buffer.read(from: size, to: size + 2).data == Data([0, 1]))
        let offsets = await file.offsets
        #expect(offsets.count == 3 && Set(offsets).count == 3)

        // A long read starts two more blocks, reused as playback advances.
        _ = try await buffer.read(from: 2 * size, to: .max)
        await file.waitForReads(6)
        let pipeline = await file.offsets
        #expect(pipeline.suffix(3).sorted() == [2 * size, 3 * size, 4 * size])
        _ = try await buffer.read(from: 3 * size, to: 5 * size)
        #expect(await file.offsets == pipeline)
    }

    @Test func failedBlocksAreReadAgain() async throws {
        let size: Int64 = 256 * 1024
        let file = HugeFile(failOnceAt: 3 * size)
        let buffer = StreamBuffer { try await file.read($0, $1) }
        _ = try await buffer.read(from: 0, to: 2)
        _ = try await buffer.read(from: 2 * size, to: .max)
        await file.waitForReads(4)
        #expect(try await buffer.read(from: 3 * size, to: 3 * size + 2).data == Data([0, 1]))
        #expect(await file.offsets.filter { $0 == 3 * size }.count == 2)
    }

    @Test func truncatedBlocksAreRefused() async {
        let buffer = StreamBuffer { _, _ in SMVStream.Part(data: Data(), totalLength: 256, contentType: "public.mpeg-4") }
        await #expect(throws: URLError.self) { try await buffer.read(from: 0, to: 10) }
    }

    // MARK: Copying

    @Test @MainActor func copiesPartsThatArriveOutOfOrder() async throws {
        let destination = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        let file = OutOfOrderFile()
        var progress: [Double] = []
        try await SMVStream { try await file.read($0, $1) }.copy(to: destination) { progress.append($0) }
        #expect(try Data(contentsOf: destination) == file.bytes)
        #expect(progress.last == 1 && zip(progress, progress.dropFirst()).allSatisfy(<))
    }

    @Test(arguments: [false, true]) func refusesAFileThatChangesOrEndsEarly(changes: Bool) async throws {
        let destination = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        let stream = SMVStream { offset, length in
            SMVStream.Part(
                data: Data(count: changes ? length : length - 1),
                totalLength: changes && offset > 0 ? 5_100_000 : 5_000_000, contentType: "public.mpeg-4"
            )
        }
        await #expect(throws: SMVStream.IncompleteError.self) { try await stream.copy(to: destination) }
    }

    @Test func cancelsACopy() async throws {
        let destination = URL.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        let task = Task {
            try await SMVStream { _, length in
                SMVStream.Part(data: Data(count: length), totalLength: 5_000_000, contentType: "public.mpeg-4")
            }.copy(to: destination) { _ in withUnsafeCurrentTask { $0?.cancel() } }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    private actor HugeFile {
        private(set) var offsets: [Int64] = []
        private var failOnceAt: Int64?
        init(failOnceAt: Int64? = nil) { self.failOnceAt = failOnceAt }

        func read(_ offset: Int64, _ length: Int) throws -> SMVStream.Part {
            offsets.append(offset)
            if offset == failOnceAt {
                failOnceAt = nil
                throw URLError(.networkConnectionLost)
            }
            let total: Int64 = 5_000_000_123
            let data = Data((0..<min(length, Int(total - offset))).map { UInt8(truncatingIfNeeded: $0) })
            return SMVStream.Part(data: data, totalLength: total, contentType: "public.mpeg-4")
        }

        func waitForReads(_ count: Int) async {
            for _ in 0..<200 where offsets.count < count { try? await Task.sleep(for: .milliseconds(10)) }
        }
    }

    private actor OutOfOrderFile {
        let bytes = (0..<9).reduce(into: Data()) { result, i in
            result.append(Data(repeating: UInt8(i), count: i == 8 ? 13 : 512 * 1024))
        }
        private var reads = 0

        func read(_ offset: Int64, _ length: Int) async throws -> SMVStream.Part {
            reads += 1
            // Hold the second part until the next two have arrived.
            if offset == length {
                for _ in 0..<100 where reads < 4 { try await Task.sleep(for: .milliseconds(10)) }
            }
            let start = Int(offset)
            return SMVStream.Part(data: bytes.subdata(in: start..<(start + length)), totalLength: Int64(bytes.count), contentType: "public.mpeg-4")
        }
    }
}
