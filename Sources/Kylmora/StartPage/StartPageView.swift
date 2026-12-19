import AppKit

/// Kylmora's new-tab page with bookmarks and recent pages.
///
/// A native view over the (blank) web view, like the error page: a page
/// cannot draw over it, nothing is fetched to show it, and it needs no
/// `data:` URL that would end up in history.
@MainActor
final class StartPageView: NSView {
    var onOpen: ((URL) -> Void)?
    var onRemoveBookmark: ((StartPageModel.Link) -> Void)?
    var onRefresh: (() -> Void)?
    /// A bookmark icon was dropped at a new place: the link, and the index it
    /// now sits at in the bookmark list.
    var onMoveBookmark: ((StartPageModel.Link, Int) -> Void)?

    private static let pageSize = 50
    private(set) var bookmarkLimit = 24
    private(set) var historyLimit = 50
    private(set) var isHistoryExpanded = false
    private(set) var model = StartPageModel()
    private let scroll = NSScrollView()
    private let column = NSStackView()
    private var bookmarkScroll: NSScrollView?
    private var bookmarkScrollTarget: CGFloat?
    private lazy var historyButton: NSButton = {
        let button = NSButton(title: "HISTORY", target: self, action: #selector(toggleHistory))
        button.isBordered = false
        button.font = .systemFont(ofSize: 11, weight: .semibold)
        button.contentTintColor = .secondaryLabelColor
        button.imagePosition = .imageTrailing
        button.setAccessibilityLabel("History")
        return button
    }()
    private var historyMoreButton: NSButton?
    private var isLoadingHistory = false

    /// The history and other text rows on screen, for tests.
    private(set) var rowCount = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // Always black, with light text: the appearance is forced to dark so
        // the semantic label colors read on it in light mode too.
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 18
        column.translatesAutoresizingMaskIntoConstraints = false

        let document = TopDownView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(column)
        scroll.documentView = document

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            column.topAnchor.constraint(equalTo: document.topAnchor, constant: 32),
            column.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -32),
            column.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
            column.leadingAnchor.constraint(greaterThanOrEqualTo: document.leadingAnchor, constant: 32),
            column.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -32)
        ])
        let preferred = column.widthAnchor.constraint(equalToConstant: 760)
        preferred.priority = .defaultLow
        preferred.isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("StartPageView is created in code only")
    }

    /// The page's content, for tests: where the column ended up inside the
    /// scroll view's document.
    var contentFrame: NSRect { column.frame }

    /// Whether the content hangs from the top of the page.
    ///
    /// An `NSScrollView` lays its document out from the bottom-left, so a start
    /// page with less content than the window is tall sat at the *bottom* of
    /// the window with a screen of nothing above it -- and a brand new space,
    /// whose page is a heading and one line, read as a blank tab. A flipped
    /// document fills from the top, like every other list in the app.
    var fillsFromTheTop: Bool { scroll.documentView?.isFlipped ?? false }

    func configure(with model: StartPageModel) {
        guard model != self.model || column.arrangedSubviews.isEmpty else { return }
        self.model = model
        rebuildSections()
    }

    private func rebuildSections() {
        let restoreHistoryFocus = window?.firstResponder === historyButton
        let bookmarkOrigin = bookmarkScrollTarget ?? bookmarkScroll?.contentView.bounds.minX ?? 0
        historyMoreButton = nil
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowCount = 0

        if model.isPrivate {
            column.addArrangedSubview(note("Private Space: nothing is kept after these tabs close.", symbol: "eye.slash"))
        }

        let moreBookmarks = model.hasMoreBookmarks
            ? showMoreButton(#selector(showMoreBookmarks), label: "Show more bookmarks") : nil
        bookmarkScroll = addBookmarkSection(model.bookmarks, more: moreBookmarks)

        if !model.isPrivate {
            column.addArrangedSubview(makeHistorySection())
            if restoreHistoryFocus { window?.makeFirstResponder(historyButton) }
        }
        if !model.readingList.isEmpty {
            column.addArrangedSubview(section("Reading list", rows(Array(model.readingList.prefix(5)), symbol: "book")))
        }
        needsLayout = true
        if bookmarkOrigin > 0 {
            layoutSubtreeIfNeeded()
            scrollIconStrip(bookmarkScroll, to: bookmarkOrigin)
        }
        bookmarkScrollTarget = nil
    }

    func finishLoadingHistory() {
        isLoadingHistory = false
        historyMoreButton?.isEnabled = true
    }

    @objc private func showMoreBookmarks() {
        guard model.hasMoreBookmarks, let onRefresh else { return }
        bookmarkScrollTarget = CGFloat(model.bookmarks.count) * StartPageIconButton.pitch
        bookmarkLimit += Self.pageSize
        onRefresh()
    }

    @objc private func toggleHistory() {
        guard !model.isPrivate, let onRefresh else { return }
        isHistoryExpanded.toggle()
        rebuildSections()
        onRefresh()
    }

    @objc private func showMoreHistory() {
        guard isHistoryExpanded, model.hasMoreHistory, !isLoadingHistory, let onRefresh else { return }
        isLoadingHistory = true
        historyMoreButton?.isEnabled = false
        historyLimit += Self.pageSize
        onRefresh()
    }

    @objc private func deleteBookmark(_ item: NSMenuItem) {
        guard let link = item.representedObject as? StartPageModel.Link else { return }
        onRemoveBookmark?(link)
    }

    // MARK: - Pieces

    private func makeHistorySection() -> NSView {
        let chevron = isHistoryExpanded ? "chevron.down" : "chevron.right"
        historyButton.image = NSImage(systemSymbolName: chevron, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        historyButton.setAccessibilityExpanded(isHistoryExpanded)

        let stack = NSStackView(views: [historyButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        if isHistoryExpanded, let history = model.history {
            stack.addArrangedSubview(history.isEmpty ? note("No recent visits.", symbol: "clock") : rows(history, symbol: "clock"))
            if model.hasMoreHistory {
                let more = showMoreButton(#selector(showMoreHistory), label: "Show more history")
                more.isEnabled = !isLoadingHistory
                historyMoreButton = more
                stack.addArrangedSubview(more)
            }
        }
        return stack
    }

    private func section(_ title: String, _ content: NSView, more: NSButton? = nil) -> NSView {
        let label = NSTextField(labelWithString: title.uppercased())
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [label, content])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        if let more { stack.addArrangedSubview(more) }
        return stack
    }

    private func showMoreButton(_ action: Selector, label: String) -> NSButton {
        let button = NSButton(title: "Show more", target: self, action: action)
        button.bezelStyle = .inline
        button.controlSize = .small
        button.setAccessibilityLabel(label)
        return button
    }

    private func addBookmarkSection(_ links: [StartPageModel.Link], more: NSButton?) -> NSScrollView? {
        let title = "Bookmarks"
        guard !links.isEmpty else {
            let emptySection = section(title, note("No bookmarks yet.", symbol: "bookmark"))
            column.addArrangedSubview(emptySection)
            emptySection.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            return nil
        }
        let buttons = links.map { link in
            let menu = NSMenu()
            let remove = menu.addItem(withTitle: "Delete Bookmark", action: #selector(deleteBookmark(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = link
            return StartPageIconButton(link: link, isPrivate: model.isPrivate, menu: menu,
                                       open: { [weak self] in self?.onOpen?(link.url) })
        }
        let row = StartPageIconRow(frame: .zero)
        row.onMove = { [weak self] id, index in
            guard let self, let link = self.model.bookmarks.first(where: { $0.id == id }) else { return }
            self.onMoveBookmark?(link, index)
        }
        buttons.forEach { row.addArrangedSubview($0) }
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = StartPageIconButton.spacing
        row.frame = NSRect(x: 0, y: 0,
                           width: CGFloat(buttons.count) * StartPageIconButton.pitch - row.spacing,
                           height: StartPageIconButton.side)

        let strip = NSScrollView()
        strip.drawsBackground = false
        let scroller = StartPageIconScroller()
        scroller.iconRow = row
        strip.horizontalScroller = scroller
        strip.hasHorizontalScroller = true
        strip.autohidesScrollers = true
        strip.scrollerStyle = .overlay
        strip.verticalScrollElasticity = .none
        strip.documentView = row
        strip.setAccessibilityLabel(title)
        let iconSection = section(title, strip, more: more)
        column.addArrangedSubview(iconSection)
        NSLayoutConstraint.activate([
            strip.heightAnchor.constraint(equalToConstant: StartPageIconButton.side),
            strip.widthAnchor.constraint(equalTo: iconSection.widthAnchor),
            iconSection.widthAnchor.constraint(equalTo: column.widthAnchor)
        ])
        return strip
    }

    private func scrollIconStrip(_ strip: NSScrollView?, to origin: CGFloat) {
        guard origin > 0, let strip, let row = strip.documentView else { return }
        let trailing = max(0, row.frame.width - strip.contentView.bounds.width)
        strip.contentView.scroll(to: NSPoint(x: min(origin, trailing), y: 0))
        strip.reflectScrolledClipView(strip.contentView)
    }

    private func note(_ text: String, symbol: String) -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.contentTintColor = .secondaryLabelColor
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 600
        let stack = NSStackView(views: [icon, label])
        stack.orientation = .horizontal
        stack.alignment = .firstBaseline
        stack.spacing = 8
        return stack
    }

    private func rows(_ links: [StartPageModel.Link], symbol: String) -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        for link in links {
            rowCount += 1
            stack.addArrangedSubview(StartPageRow(link: link, symbol: symbol) { [weak self] url in self?.onOpen?(url) })
        }
        return stack
    }
}

/// The bookmark icons in their strip. An icon dragged along it is dropped at
/// the slot under the pointer, shown by a bar between the icons.
@MainActor
final class StartPageIconRow: NSStackView {
    static let pasteboardType = NSPasteboard.PasteboardType("app.kylmora.start-page.bookmark")

    /// The dragged icon's link id, and the index it moves to.
    var onMove: ((String, Int) -> Void)?
    private var dropSlot: Int?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([Self.pasteboardType])
    }

    required init?(coder: NSCoder) {
        fatalError("StartPageIconRow is created in code only")
    }

    private var icons: [StartPageIconButton] { arrangedSubviews.compactMap { $0 as? StartPageIconButton } }

    /// Moves the icon with `id` to the slot before icon `slot` (0 to the count,
    /// where the count is after the last one). Returns whether it moved.
    @discardableResult
    func moveIcon(withID id: String, toSlot slot: Int) -> Bool {
        guard let from = icons.firstIndex(where: { $0.link.id == id }) else { return false }
        // Removing the icon first shifts every later slot down by one.
        let target = slot > from ? slot - 1 : slot
        guard target != from else { return false }
        onMove?(id, target)
        return true
    }

    private func slot(for sender: NSDraggingInfo) -> Int? {
        guard let id = sender.draggingPasteboard.string(forType: Self.pasteboardType),
              icons.contains(where: { $0.link.id == id }) else { return nil }
        let point = convert(sender.draggingLocation, from: nil)
        return icons.firstIndex { point.x < $0.frame.midX } ?? icons.count
    }

    private func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        let target = self.slot(for: sender)
        if target != dropSlot {
            dropSlot = target
            needsDisplay = true
        }
        return target == nil ? [] : .move
    }

    private func clearDrop() {
        guard dropSlot != nil else { return }
        dropSlot = nil
        needsDisplay = true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { clearDrop() }
    override func draggingEnded(_ sender: NSDraggingInfo) { clearDrop() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { dropSlot != nil }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearDrop() }
        guard let slot = dropSlot, let id = sender.draggingPasteboard.string(forType: Self.pasteboardType) else { return false }
        return moveIcon(withID: id, toSlot: slot)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let slot = dropSlot, let first = icons.first, let last = icons.last else { return }
        let gap = StartPageIconButton.spacing
        let x = slot < icons.count ? icons[slot].frame.minX - gap / 2 : last.frame.maxX + gap / 2
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: x - 1.5, y: first.frame.minY, width: 3, height: first.frame.height),
                     xRadius: 1.5, yRadius: 1.5).fill()
    }
}

/// The overlay scrollbar can cover part of a compact icon while scrolling.
@MainActor
private final class StartPageIconScroller: NSScroller {
    weak var iconRow: NSView?

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        if let iconRow, let clip = iconRow.superview {
            let point = clip.convert(event.locationInWindow, from: nil)
            if let menu = iconRow.hitTest(point)?.menu(for: event) { return menu }
        }
        return super.menu(for: event)
    }
}

/// An icon-only bookmark with its name shown the instant the pointer is on
/// it, and available to VoiceOver.
@MainActor
final class StartPageIconButton: NSButton, NSDraggingSource {
    static let side: CGFloat = 39
    static let spacing: CGFloat = 4
    static let pitch = side + spacing

    private let favicon = FaviconImageView(side: 24)
    let link: StartPageModel.Link
    private let isPrivate: Bool
    private let open: () -> Void
    private var requestedIcon = false
    private var trackingArea: NSTrackingArea?
    /// Where a press began, and whether it has become a drag. A press that
    /// does not move opens the bookmark on release.
    private var pressOrigin: NSPoint?
    private var isDragging = false
    private static let dragThreshold: CGFloat = 4

    /// The name shown on hover, at once rather than after AppKit's delay.
    var hoverLabel: String { link.title }

    init(link: StartPageModel.Link, isPrivate: Bool, menu: NSMenu, open: @escaping () -> Void) {
        self.link = link
        self.isPrivate = isPrivate
        self.open = open
        super.init(frame: .zero)
        title = ""
        isBordered = false
        imagePosition = .noImage
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityLabel(link.title)
        self.menu = menu
        target = self
        action = #selector(activate)

        favicon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(favicon)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.side),
            heightAnchor.constraint(equalToConstant: Self.side),
            favicon.centerXAnchor.constraint(equalTo: centerXAnchor),
            favicon.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("StartPageIconButton is created in code only")
    }

    /// The favicon is decoration: a click or right-click on it is one on the button.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        guard !requestedIcon, !visibleRect.isEmpty else { return }
        requestedIcon = true
        favicon.show(for: link.url, in: nil, isPrivate: isPrivate)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingArea = installHoverTracking(replacing: trackingArea)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        InstantToolTip.shared.show(hoverLabel, below: self)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        InstantToolTip.shared.hide(for: self)
    }

    /// Not `super`: NSButton would run its own tracking loop and swallow the
    /// drag. The click is taken on release instead, in `mouseUp`.
    override func mouseDown(with event: NSEvent) {
        InstantToolTip.shared.hide(for: self)
        pressOrigin = convert(event.locationInWindow, from: nil)
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDragging, let origin = pressOrigin else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - origin.x, point.y - origin.y) > Self.dragThreshold else { return }
        isDragging = true
        InstantToolTip.shared.hide(for: self)
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(link.id, forType: StartPageIconRow.pasteboardType)
        let item = NSDraggingItem(pasteboardWriter: pasteboardItem)
        item.setDraggingFrame(bounds, contents: dragImage())
        alphaValue = 0.4
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressOrigin = nil }
        guard !isDragging, pressOrigin != nil else { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) { activate() }
    }

    private func dragImage() -> NSImage {
        let image = NSImage(size: bounds.size)
        if let rep = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: rep)
            image.addRepresentation(rep)
        }
        return image
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .move
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        alphaValue = 1
        pressOrigin = nil
        isDragging = false
    }

    override func rightMouseDown(with event: NSEvent) {
        InstantToolTip.shared.hide(for: self)
        super.rightMouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        InstantToolTip.shared.hide(for: self)
        super.scrollWheel(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { InstantToolTip.shared.hide(for: self) }
        super.viewWillMove(toWindow: newWindow)
    }

    @objc private func activate() { open() }
}

/// One line on the start page: a symbol, the title, the host.
@MainActor
final class StartPageRow: NSControl {
    let link: StartPageModel.Link
    private let open: (URL) -> Void

    init(link: StartPageModel.Link, symbol: String, open: @escaping (URL) -> Void) {
        self.link = link
        self.open = open
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = link.url.absoluteString
        setAccessibilityRole(.button)
        setAccessibilityLabel(link.title)

        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.contentTintColor = .tertiaryLabelColor
        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
        let title = NSTextField(labelWithString: link.title)
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let host = NSTextField(labelWithString: link.url.host() ?? "")
        host.font = .systemFont(ofSize: 11)
        host.textColor = .tertiaryLabelColor
        let stack = NSStackView(views: [icon, title, host])
        stack.orientation = .horizontal
        stack.alignment = .firstBaseline
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: 760)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("StartPageRow is created in code only")
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { activate() }
    }

    func activate() { open(link.url) }
}

/// A document view that fills from the top: `NSScrollView` places its document
/// at the bottom-left otherwise, which puts a short page at the bottom of the
/// window.
@MainActor
private final class TopDownView: NSView {
    override var isFlipped: Bool { true }
}
