#if !os(tvOS)
import AVKit
import SwiftUI

#if os(macOS)
public typealias SMVPlatformView = NSView
public typealias SMVMenuElement = NSMenuItem
#else
public typealias SMVPlatformView = UIView
public typealias SMVMenuElement = UIMenuElement
#endif

/// One photo, video, recording or PDF in a layout: ``SMVMediaTile`` for AppKit and UIKit.
///
/// A photo or a video's poster fills the tile, cropped to its shape. Tapping it
/// opens its gallery's viewer there. On the Mac, a video that has its gallery to
/// itself plays in place instead. A recording shows a player. While the tile
/// loads it's filled with ``fillColor``, and what can't load shows its label.
public final class SMVMediaTileView: SMVPlatformView {
    /// Nil shows the label, as for something that can't be loaded at all. What
    /// failed to load is tried again when it's set after a while, even if it's the same.
    public var media: SMVMedia? {
        didSet {
            // A size that's now known changes nothing here.
            if hasContent, media?.url == oldValue?.url, media?.kind == oldValue?.kind,
               media?.posterURL == oldValue?.posterURL, media?.title == oldValue?.title,
               media?.pageCount == oldValue?.pageCount, media?.byteCount == oldValue?.byteCount {
                loadIfNeeded()
            } else {
                mediaDidChange()
            }
        }
    }

    /// What shows in place of something that can't be loaded.
    public var label = "" {
        didSet {
            guard label != oldValue else { return }
            unavailableLabel?.text = label
            updateAccessibility()
        }
    }

    public var labelFont = SMVPlatformFont.systemFont(ofSize: 12) {
        didSet { if labelFont != oldValue { unavailableLabel?.font = labelFont } }
    }

    public var fillColor: SMVPlatformColor = .quaternarySystemFill {
        didSet { if fillColor != oldValue { updatePicture() } }
    }

    /// The largest size a picture is loaded at, in pixels.
    public var targetSize = 1600

    /// The gallery its viewer pages through. Without one, tapping does nothing.
    public weak var gallery: SMVTileGallery? {
        didSet {
            guard gallery !== oldValue else { return }
            oldValue?.remove(self)
            gallery?.add(self)
            if let media, media.kind == .pdf {
                show(.embedded(documentView(for: media)))
            } else if let media, media.kind == .audio, let gallery, gallery.positions !== audioPositions {
                show(.embedded(audioView(for: media)))
            }
            updateAccessibility()
        }
    }

    /// Tiles laid out by one view, in an order only it knows, give that view
    /// and their place in it. Otherwise a gallery goes by where its tiles are.
    public weak var galleryContainer: SMVPlatformView?
    public var galleryIndex = 0

    /// What its menu offers ahead of Copy Image.
    public var menuElements: (@MainActor () -> [SMVMenuElement])?

    /// Called when a picture has loaded or failed, which can change the size
    /// ``SMVPictures`` gives for it.
    public var onLoad: (@MainActor () -> Void)?

    private enum Content {
        case loading, picture(SMVPicture), unavailable, embedded(SMVPlatformView)
    }

    private var content = Content.loading
    private var hasContent = false
    /// Where the recording resumes from, which its player was made with.
    private weak var audioPositions: SMVPlaybackPositions?
    private var loading: Task<Void, Never>?
    private var unavailableIcon: PlatformImageView?
    private var unavailableLabel: PlatformLabel?
    private var playBadge: PlayBadge?
    #if os(macOS)
    private var inlinePlayer: InlinePlayerView?
    private var mouseDownLocation: CGPoint?
    private var cursorArea: NSTrackingArea?
    #else
    private let tap = UITapGestureRecognizer()
    private var drag: UIDragInteraction?
    #endif

    private static let cornerRadius: CGFloat = 8

    public override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(macOS)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.cornerRadius = Self.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.contentsGravity = .resizeAspectFill
        #else
        clipsToBounds = true
        layer.cornerRadius = Self.cornerRadius
        layer.cornerCurve = .continuous
        layer.contentsGravity = .resizeAspectFill
        tap.addTarget(self, action: #selector(handleTap))
        addGestureRecognizer(tap)
        addInteraction(UIContextMenuInteraction(delegate: self))
        let drag = UIDragInteraction(delegate: self)
        // Off by default on iPhone.
        drag.isEnabled = true
        addInteraction(drag)
        self.drag = drag
        #endif
        updatePicture()
        updateAccessibility()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Content

    /// What's shown, once it has loaded.
    public var picture: SMVPicture? {
        if case .picture(let picture) = content { picture } else { nil }
    }

    /// The size what can't load takes: a symbol and its label on one line.
    public nonisolated static func unavailableSize(label: String, font: SMVPlatformFont, maxWidth: CGFloat) -> CGSize {
        // A little slack for the label's own insets, so it isn't truncated.
        let textWidth = ceil((label as NSString).size(withAttributes: [.font: font]).width) + 4
        let width = unavailablePadding.width * 2 + iconWidth(for: font) + iconSpacing + textWidth
        return CGSize(width: min(width, max(maxWidth, 0)), height: lineHeight(of: font) + unavailablePadding.height * 2)
    }

    private nonisolated static let unavailablePadding = CGSize(width: 10, height: 6)
    private nonisolated static let iconSpacing: CGFloat = 6
    private nonisolated static func iconWidth(for font: SMVPlatformFont) -> CGFloat { ceil(font.pointSize * 1.25) }
    private nonisolated static func lineHeight(of font: SMVPlatformFont) -> CGFloat { ceil(font.ascender - font.descender + font.leading) }

    private func mediaDidChange() {
        hasContent = true
        loading?.cancel()
        loading = nil
        #if os(macOS)
        inlinePlayer?.close()
        inlinePlayer = nil
        #endif
        guard let media else { return show(.unavailable) }
        if media.kind == .audio {
            show(.embedded(audioView(for: media)))
        } else if media.kind == .pdf {
            show(.embedded(documentView(for: media)))
        } else if let picture = SMVPictures.shared.cached(media, targetSize: targetSize) {
            show(.picture(picture))
        } else {
            show(SMVPictures.shared.size(of: media) == .unavailable ? .unavailable : .loading)
            loadIfNeeded()
        }
    }

    /// Loads only while it's in a window. What has loaded stays, even once the
    /// cache lets go of it.
    private func loadIfNeeded() {
        guard window != nil else {
            loading?.cancel()
            loading = nil
            return
        }
        guard loading == nil, picture == nil, let media, media.kind.isVisual, SMVPictures.shared.isWorthLoading(media) else { return }
        if case .unavailable = content { show(.loading) }
        loading = Task { [weak self, targetSize] in
            let picture = await SMVPictures.shared.load(media, targetSize: targetSize)
            guard !Task.isCancelled, let self else { return }
            loading = nil
            show(picture.map(Content.picture) ?? .unavailable)
            onLoad?()
        }
    }

    private func show(_ content: Content) {
        if case .embedded(let view) = self.content { view.removeFromSuperview() }
        self.content = content
        var isUnavailable = false
        switch content {
        case .embedded(let view): addSubview(view)
        case .unavailable: isUnavailable = true
        case .loading, .picture: break
        }
        if isUnavailable { makeUnavailableViewsIfNeeded() }
        unavailableIcon?.isHidden = !isUnavailable
        unavailableLabel?.isHidden = !isUnavailable

        let showsBadge = picture != nil && media?.kind == .video
        if showsBadge, playBadge == nil {
            let badge = PlayBadge()
            addSubview(badge)
            playBadge = badge
        }
        playBadge?.isHidden = !showsBadge
        #if !os(macOS)
        // The player has its own controls.
        let hasControls = media.map { !$0.kind.isVisual } ?? false
        tap.isEnabled = !hasControls
        drag?.isEnabled = !hasControls
        #endif
        updatePicture()
        updateAccessibility()
        layoutContent()
    }

    private func audioView(for media: SMVMedia) -> SMVPlatformView {
        audioPositions = gallery?.positions
        return hosted(SMVAudio(media).smvPlaybackPositions(audioPositions))
    }

    private func documentView(for media: SMVMedia) -> SMVPlatformView {
        hosted(SMVDocument(media).environment(\.smvTileGallery, gallery))
    }

    private func hosted(_ player: some View) -> SMVPlatformView {
        #if os(macOS)
        let view = NSHostingView(rootView: player)
        // The tile decides its size.
        view.sizingOptions = []
        return view
        #else
        let view = UIHostingConfiguration { player }.margins(.all, 0).makeContentView()
        view.backgroundColor = .clear
        return view
        #endif
    }

    private func makeUnavailableViewsIfNeeded() {
        guard unavailableIcon == nil else { return }
        #if os(macOS)
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: labelFont.pointSize, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleProportionallyDown
        let text = NSTextField(labelWithString: label)
        text.lineBreakMode = .byTruncatingMiddle
        text.cell?.truncatesLastVisibleLine = true
        text.textColor = .secondaryLabelColor
        #else
        let icon = UIImageView(image: UIImage(systemName: "photo"))
        icon.preferredSymbolConfiguration = .init(font: labelFont)
        icon.tintColor = .secondaryLabel
        icon.contentMode = .center
        let text = UILabel()
        text.text = label
        text.lineBreakMode = .byTruncatingMiddle
        text.textColor = .secondaryLabel
        #endif
        text.font = labelFont
        addSubview(icon)
        addSubview(text)
        unavailableIcon = icon
        unavailableLabel = text
    }

    private func layoutContent() {
        if case .embedded(let view) = content { view.frame = bounds }
        if let playBadge {
            let side = min(max(min(bounds.width, bounds.height) * 0.22, 28), 64).rounded()
            playBadge.frame = CGRect(x: ((bounds.width - side) / 2).rounded(), y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
        }
        guard let unavailableIcon, let unavailableLabel else { return }
        let padding = Self.unavailablePadding
        let iconWidth = Self.iconWidth(for: labelFont)
        unavailableIcon.frame = CGRect(x: padding.width, y: 0, width: iconWidth, height: bounds.height)
        let labelX = padding.width + iconWidth + Self.iconSpacing
        let labelHeight = Self.lineHeight(of: labelFont)
        unavailableLabel.frame = CGRect(
            x: labelX, y: ((bounds.height - labelHeight) / 2).rounded(),
            width: max(0, bounds.width - labelX - padding.width), height: labelHeight
        )
    }

    private func updateAccessibility() {
        let title = media.map(\.title).flatMap { $0.isEmpty ? nil : $0 } ?? label
        let hasControls = if case .embedded = content { true } else { false }
        #if os(macOS)
        setAccessibilityElement(!hasControls)
        setAccessibilityRole(canOpen ? .button : .image)
        setAccessibilityLabel(title)
        #else
        isAccessibilityElement = !hasControls
        accessibilityLabel = title
        accessibilityTraits = canOpen ? [.image, .button] : .image
        #endif
    }

    // MARK: - Opening

    private var canOpen: Bool { gallery != nil && picture != nil }

    private func open() {
        guard canOpen, let gallery else { return }
        #if os(macOS)
        if media?.kind == .video, gallery.hasOnly(self) {
            playInPlace(positions: gallery.positions)
            return
        }
        #endif
        gallery.open(from: self)
    }

    private func copyImage() {
        guard let image = picture.map({ PlatformImage(smvCGImage: $0.cgImage) }) else { return }
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
        #else
        UIPasteboard.general.image = image
        #endif
    }

    /// The file another app gets when it's dragged there, or nil to give the
    /// picture as it's shown.
    private var originalFile: OriginalFile? { media.flatMap(OriginalFile.init) }

    // MARK: - Platform

    #if os(macOS)
    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    private func updatePicture() {
        needsDisplay = true
    }

    public override func updateLayer() {
        // The appearance is current here, so the fill resolves for it.
        if let picture {
            layer?.contents = picture.cgImage
            layer?.backgroundColor = nil
        } else {
            layer?.contents = nil
            if case .embedded = content { layer?.backgroundColor = nil }
            else { layer?.backgroundColor = fillColor.cgColor }
        }
    }

    public override func layout() {
        super.layout()
        layoutContent()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loadIfNeeded()
        // Stops once the document showing it scrolls away.
        if window == nil {
            inlinePlayer?.close()
            inlinePlayer = nil
        }
    }

    private func playInPlace(positions: SMVPlaybackPositions?) {
        guard inlinePlayer == nil, let media, let session = PlayerSession(media, positions: positions) else { return }
        let view = InlinePlayerView(session: session)
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        inlinePlayer = view
        session.start()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // AppKit keeps an in-visible-rect area's rect up to date itself.
        guard cursorArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        cursorArea = area
    }

    public override func cursorUpdate(with event: NSEvent) {
        (canOpen && inlinePlayer == nil ? NSCursor.pointingHand : .arrow).set()
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func mouseDown(with event: NSEvent) {
        // Claim the click so it doesn't start a text selection underneath.
        mouseDownLocation = event.locationInWindow
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownLocation, let picture else { return }
        let location = event.locationInWindow
        guard hypot(location.x - start.x, location.y - start.y) >= 4 else { return }
        mouseDownLocation = nil
        let item = NSDraggingItem(pasteboardWriter: pasteboardWriter(for: picture))
        item.setDraggingFrame(bounds, contents: dragImage(of: picture))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    public override func mouseUp(with event: NSEvent) {
        // A drag that began doesn't end in a click.
        guard mouseDownLocation != nil else { return }
        mouseDownLocation = nil
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        open()
    }

    /// The file when there is one, which also offers the picture as shown to
    /// apps that take image data rather than files.
    private func pasteboardWriter(for picture: SMVPicture) -> NSPasteboardWriting {
        let image = PlatformImage(smvCGImage: picture.cgImage)
        guard let file = originalFile else { return image }
        return FilePromise(file: file, image: file.contentType.conforms(to: .image) ? image : nil)
    }

    /// The picture as it's drawn: filling the tile, cropped to its shape.
    private func dragImage(of picture: SMVPicture) -> NSImage {
        let image = picture.cgImage
        let size = CGSize(width: image.width, height: image.height)
        guard bounds.width > 0, bounds.height > 0, size.width > 0, size.height > 0 else { return PlatformImage(smvCGImage: image) }
        let scale = max(bounds.width / size.width, bounds.height / size.height)
        let crop = CGRect(
            x: (size.width - bounds.width / scale) / 2, y: (size.height - bounds.height / scale) / 2,
            width: bounds.width / scale, height: bounds.height / scale
        ).integral
        return NSImage(cgImage: image.cropping(to: crop) ?? image, size: bounds.size)
    }

    public override func accessibilityPerformPress() -> Bool {
        guard canOpen else { return false }
        open()
        return true
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        var ancestorMenu: NSMenu?
        var ancestor = superview
        while ancestorMenu == nil, let view = ancestor {
            ancestorMenu = view.menu
            ancestor = view.superview
        }
        var items = menuElements?() ?? []
        if picture != nil {
            let item = NSMenuItem(title: String(localized: "Copy Image"), action: #selector(copyImage(_:)), keyEquivalent: "")
            item.target = self
            items.append(item)
        }
        guard !items.isEmpty else { return ancestorMenu }

        let menu = (ancestorMenu?.copy() as? NSMenu) ?? NSMenu()
        if !menu.items.isEmpty {
            menu.insertItem(.separator(), at: 0)
        }
        for item in items.reversed() {
            menu.insertItem(item, at: 0)
        }
        return menu
    }

    @objc private func copyImage(_ sender: NSMenuItem) {
        copyImage()
    }
    #else
    private func updatePicture() {
        layer.contents = picture?.cgImage
        if case .embedded = content { backgroundColor = nil }
        else { backgroundColor = picture == nil ? fillColor : nil }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layoutContent()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        loadIfNeeded()
    }

    @objc private func handleTap() {
        open()
    }

    public override func accessibilityActivate() -> Bool {
        guard canOpen else { return false }
        open()
        return true
    }
    #endif
}

#if os(macOS)
public typealias SMVPlatformFont = NSFont
public typealias SMVPlatformColor = NSColor
private typealias PlatformImageView = NSImageView
private typealias PlatformLabel = NSTextField

private extension NSTextField {
    var text: String {
        get { stringValue }
        set { stringValue = newValue }
    }
}

extension SMVMediaTileView: NSDraggingSource {
    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

/// Promises the file, written once an app takes it, and offers the picture as
/// shown to apps that take image data.
private final class FilePromise: NSFilePromiseProvider, NSFilePromiseProviderDelegate {
    let file: OriginalFile
    let image: NSImage?

    init(file: OriginalFile, image: NSImage?) {
        self.file = file
        self.image = image
        super.init()
        fileType = file.contentType.identifier
        delegate = self
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + (image == nil ? [] : [.tiff])
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == .tiff ? image?.tiffRepresentation : super.pasteboardPropertyList(forType: type)
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        file.name
    }

    func filePromiseProvider(
        _ provider: NSFilePromiseProvider, writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        // AppKit calls it once, from any thread.
        nonisolated(unsafe) let completion = completionHandler
        Task { [file] in
            do {
                try await file.write(to: url)
                completion(nil)
            } catch {
                completion(error)
            }
        }
    }
}

/// A video playing over its poster.
private final class InlinePlayerView: AVPlayerView {
    private let session: PlayerSession

    init(session: PlayerSession) {
        self.session = session
        super.init(frame: .zero)
        controlsStyle = .inline
        showsFullScreenToggleButton = true
        player = session.player
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func close() {
        session.stop()
        removeFromSuperview()
    }
}
#else
public typealias SMVPlatformFont = UIFont
public typealias SMVPlatformColor = UIColor
private typealias PlatformImageView = UIImageView
private typealias PlatformLabel = UILabel

extension SMVMediaTileView: UIDragInteractionDelegate {
    public func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        guard let picture else { return [] }
        let provider = NSItemProvider()
        let file = originalFile
        if let file {
            provider.suggestedName = (file.name as NSString).deletingPathExtension
            provider.registerFileRepresentation(for: file.contentType) { completionHandler in
                // UIKit calls it once, from any thread.
                nonisolated(unsafe) let completion = completionHandler
                let progress = Progress(totalUnitCount: 1)
                let task = Task {
                    do {
                        let url = try await file.writeToTemporaryFolder()
                        completion(url, false, nil)
                        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                    } catch {
                        completion(nil, false, error)
                    }
                    progress.completedUnitCount = 1
                }
                progress.cancellationHandler = { task.cancel() }
                return progress
            }
        }
        // The picture as shown, for apps that take images rather than files. A
        // video's poster isn't the video, so it isn't offered in its place.
        if file == nil || file?.contentType.conforms(to: .image) == true {
            provider.registerObject(PlatformImage(smvCGImage: picture.cgImage), visibility: .all)
        }
        return [UIDragItem(itemProvider: provider)]
    }

    public func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
        let parameters = UIDragPreviewParameters()
        parameters.visiblePath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius)
        return UITargetedDragPreview(view: self, parameters: parameters)
    }
}

extension SMVMediaTileView: UIContextMenuInteractionDelegate {
    public func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        var elements = menuElements?() ?? []
        if picture != nil {
            elements.append(UIAction(title: String(localized: "Copy Image"), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                self?.copyImage()
            })
        }
        guard !elements.isEmpty else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in UIMenu(children: elements) })
    }
}
#endif

/// Marks a poster as a video.
private final class PlayBadge: SMVPlatformView {
    private let symbol = PlatformImageView()

    init() {
        super.init(frame: .zero)
        #if os(macOS)
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0, alpha: 0.5)
        symbol.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
        symbol.contentTintColor = .white
        symbol.imageScaling = .scaleProportionallyUpOrDown
        setAccessibilityElement(false)
        #else
        backgroundColor = UIColor(white: 0, alpha: 0.5)
        isUserInteractionEnabled = false
        symbol.image = UIImage(systemName: "play.fill")
        symbol.tintColor = .white
        symbol.contentMode = .scaleAspectFit
        #endif
        addSubview(symbol)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func layoutSymbol() {
        let side = bounds.width * 0.42
        // Looks centered a little to the right, as the triangle is heavier on its left.
        symbol.frame = CGRect(x: (bounds.width - side) / 2 + bounds.width * 0.03, y: (bounds.height - side) / 2, width: side, height: side)
    }

    #if os(macOS)
    /// Clicks go to the tile.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.width / 2
        layoutSymbol()
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.width / 2
        layoutSymbol()
    }
    #endif
}
#endif
