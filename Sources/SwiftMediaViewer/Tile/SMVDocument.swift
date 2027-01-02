#if !os(tvOS)
import CoreGraphics
import SwiftUI

/// A PDF's cover is a separate image. Only opening it reads the original.
public struct SMVDocument: View {
    #if os(macOS)
    public nonisolated static let height: CGFloat = 60
    #else
    public nonisolated static let height: CGFloat = 68
    #endif
    public nonisolated static let maxWidth: CGFloat = 360
    private let media: SMVMedia
    public init(_ media: SMVMedia) { self.media = media }

    public var body: some View {
        DocumentCard(media: media).id(media).smvGalleryIfNeeded()
    }
}

private struct DocumentCard: View {
    let media: SMVMedia
    @Environment(\.smvTileGallery) private var gallery
    @State private var loading = false
    @State private var failed = false

    private var details: String {
        if failed { return String(localized: "Couldn't open. Retry") }
        var parts = ["PDF"]
        if let count = media.pageCount {
            parts.append(count == 1 ? String(localized: "1 page") : String(localized: "\(count) pages"))
        }
        if let bytes = media.byteCount {
            parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

    public var body: some View {
        Button {
            loading.toggle()
        } label: {
            HStack(spacing: 10) {
                CachedAsyncImage(url: media.posterURL, targetSize: 144) {
                    Image(systemName: "doc.richtext").font(.title2).foregroundStyle(.secondary)
                }
                .scaledToFit()
                .frame(width: 34, height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(media.title).font(MediaCardFont.title).truncationMode(.middle)
                    ViewThatFits(in: .horizontal) {
                        Text(details).fixedSize()
                        Text(failed ? "Retry" : "PDF")
                    }
                    .font(MediaCardFont.detail).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if loading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: failed ? "arrow.clockwise" : "chevron.forward")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: SMVDocument.maxWidth)
            .frame(height: SMVDocument.height)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(loading ? "Cancel download" : "Open PDF")
        .task(id: loading) {
            guard loading else { return }
            failed = false
            do {
                let document = try await PDFPreview.load(media)
                try Task.checkCancellation()
                gallery?.open(document: document)
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            loading = false
        }
    }
}

/// The temporary file lives until Quick Look closes or the card goes away.
final class PDFPreview: Sendable {
    let file: URL

    private init(file: URL) { self.file = file }

    @concurrent
    static func load(_ media: SMVMedia) async throws -> PDFPreview {
        guard media.kind == .pdf, let original = OriginalFile(media) else { throw URLError(.badURL) }
        let preview = PDFPreview(file: try await original.writeToTemporaryFolder())
        try Task.checkCancellation()
        guard let pdf = CGPDFDocument(preview.file as CFURL), pdf.isUnlocked, pdf.numberOfPages > 0 else {
            throw URLError(.cannotDecodeContentData)
        }
        return preview
    }

    deinit { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}
#endif
