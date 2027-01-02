import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import SwiftMediaViewer

func png(width: Int, height: Int) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

@MainActor
struct MediaTests {
    @Test func kindsComeFromFileExtensions() {
        #expect(SMVMedia(URL(string: "https://a.com/b.PNG?c=d.mp4")!).kind == .image)
        #expect(SMVMedia(URL(string: "https://a.com/report.PDF")!).kind == .pdf)
        #expect(SMVMedia(URL(string: "https://a.com/clip.mp4")!).kind == .video)
        #expect(SMVMedia(URL(string: "https://a.com/live.m3u8")!).kind == .video)
        #expect(SMVMedia(URL(string: "app://host/memo.m4a")!).kind == .audio)
        #expect(SMVMedia(URL(string: "https://a.com/photo")!).kind == .image)
        #expect(SMVMedia(URL(string: "data:image/png;base64,AA/b.mp4")!).kind == .image)
        #expect(SMVMedia(URL(string: "https://a.com/clip.mp4")!).title == "clip.mp4")
    }

    #if !os(tvOS)
    @Test func pdfReadsTheOriginalOnlyWhenOpenedAndRemovesItsCopy() async throws {
        let data = NSMutableData()
        var rect = CGRect(x: 0, y: 0, width: 200, height: 300)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &rect, nil)!
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        let bytes = data as Data
        let scheme = "smv-pdf-test"
        SMVStreamSources.register(scheme: scheme) { _ in
            SMVStream { offset, length in
                #expect(offset == 0 && length >= bytes.count)
                return SMVStream.Part(data: bytes, totalLength: Int64(bytes.count), contentType: UTType.pdf.identifier)
            }
        }
        let media = SMVMedia(URL(string: "\(scheme)://host/notes.pdf")!)
        #expect(await SMVPictures.shared.load(media, targetSize: 200) == nil)
        let file: URL
        do {
            let preview = try await PDFPreview.load(media)
            file = preview.file
            #expect(try Data(contentsOf: preview.file) == bytes)
            let gallery = SMVTileGallery()
            var events: [Bool] = []
            gallery.onPresentationChange = { events.append($0) }
            gallery.open(document: preview)
            #expect(gallery.document?.file == file)
            gallery.closeDocument()
            gallery.closeDocument()
            #expect(gallery.document == nil)
            #expect(events == [true, false])
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let endpoint = SMVMedia(URL(string: "\(scheme)://host/download?id=5")!, kind: .pdf)
        let download = try await PDFPreview.load(endpoint)
        #expect(download.file.lastPathComponent == "download.pdf")
    }
    #endif

    @Test func picturesRememberTheirSizeAndFailures() async throws {
        let scheme = "smv-test-sizes"
        // The app answers with an image smaller than asked for.
        SMVImageSources.register(scheme: scheme) { url, _ in
            guard url.host() == "found" else { throw URLError(.fileDoesNotExist) }
            return png(width: 60, height: 40)
        }
        let pictures = SMVPictures.shared
        let media = SMVMedia(URL(string: "\(scheme)://found/a.png")!)
        #expect(pictures.size(of: media) == .unknown)
        #expect(pictures.cached(media, targetSize: 500) == nil)
        #expect(await pictures.load(media, targetSize: 500)?.pixelSize == CGSize(width: 60, height: 40))
        #expect(pictures.size(of: media) == .known(CGSize(width: 60, height: 40)))
        // In memory now, though it's smaller than asked for.
        #expect(pictures.cached(media, targetSize: 500) != nil)
        #expect(pictures.cached(media, targetSize: 4096) == nil)

        // A size given ahead stands while the picture has its shape.
        #expect(pictures.size(of: SMVMedia(media.url, pixelSize: CGSize(width: 600, height: 400))) == .known(CGSize(width: 600, height: 400)))
        #expect(pictures.size(of: SMVMedia(media.url, pixelSize: CGSize(width: 400, height: 400))) == .known(CGSize(width: 60, height: 40)))

        let missing = SMVMedia(URL(string: "\(scheme)://missing/a.png")!)
        #expect(await pictures.load(missing, targetSize: 500) == nil)
        #expect(pictures.size(of: missing) == .unavailable)
        #expect(!pictures.isWorthLoading(missing))
    }

    @Test func workIsSharedUntilEveryoneLeaves() async throws {
        let work = SharedWork<Int, Int>()
        let (started, continuation) = AsyncStream.makeStream(of: Void.self)
        let perform: @Sendable () async throws -> Int = {
            continuation.yield()
            try await Task.sleep(for: .milliseconds(200))
            return 7
        }
        let first = Task { try await work.value(for: 1, perform) }
        for await _ in started { break }
        let second = Task { try await work.value(for: 1, perform) }
        try await Task.sleep(for: .milliseconds(50))
        first.cancel()
        #expect(try await second.value == 7)
    }
}

#if os(macOS)
import AppKit

@MainActor
struct TileGalleryTests {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    private let gallery = SMVTileGallery()

    private func tile(_ name: String, at frame: CGRect, in view: NSView? = nil) -> SMVMediaTileView {
        let tile = SMVMediaTileView(frame: frame)
        tile.gallery = gallery
        tile.media = SMVMedia(URL(string: "smv-test-gallery://host/\(name)")!)
        (view ?? window.contentView!).addSubview(tile)
        return tile
    }

    private func open(from tile: SMVMediaTileView) -> [String] {
        gallery.open(from: tile)
        return gallery.viewing?.pages.map { $0.media.url.lastPathComponent } ?? []
    }

    @Test func pagesFollowTheLayout() {
        window.isReleasedWhenClosed = false
        // Window coordinates go up, so the highest is first.
        let last = tile("last.png", at: CGRect(x: 0, y: 0, width: 50, height: 50))
        _ = tile("right.mp4", at: CGRect(x: 100, y: 200, width: 50, height: 50))
        _ = tile("left.png", at: CGRect(x: 0, y: 200, width: 50, height: 50))
        _ = tile("memo.m4a", at: CGRect(x: 0, y: 100, width: 50, height: 50))
        // A view that numbers its own tiles has them together, where it is.
        let document = NSView(frame: CGRect(x: 0, y: 300, width: 400, height: 100))
        window.contentView!.addSubview(document)
        for (place, name) in ["second.png", "first.png"].enumerated() {
            let tile = tile(name, at: CGRect(x: place * 60, y: 0, width: 50, height: 50), in: document)
            tile.galleryContainer = document
            tile.galleryIndex = 1 - place
        }
        tile("hidden.png", at: CGRect(x: 0, y: 150, width: 50, height: 50)).isHidden = true

        #expect(open(from: last) == ["first.png", "second.png", "left.png", "right.mp4", "last.png"])
        #expect(gallery.viewing?.startIndex == 4)
        #expect(!gallery.hasOnly(last))
    }

    @Test func menuOffersItsElementsAheadOfTheAncestors() throws {
        let tile = SMVMediaTileView(frame: .zero)
        tile.menuElements = { [NSMenuItem(title: "Reveal in Finder", action: nil, keyEquivalent: "")] }
        let parent = NSView()
        parent.menu = NSMenu()
        parent.menu?.addItem(withTitle: "Reply", action: nil, keyEquivalent: "")
        parent.addSubview(tile)
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let menu = try #require(tile.menu(for: event))
        // Not loaded, so there's nothing to copy.
        #expect(menu.items.map(\.title) == ["Reveal in Finder", "", "Reply"])
    }
}
#endif
