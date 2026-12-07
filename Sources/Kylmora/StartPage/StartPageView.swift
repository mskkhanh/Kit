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
    var onRequestMore: (() -> Void)?

    private static let pageSize = 50
    private(set) var bookmarkLimit = 24
    private(set) var historyLimit = 6
    private(set) var model = StartPageModel()
    private let scroll = NSScrollView()
    private let column = NSStackView()
    private let wash = CAGradientLayer()
    private var bookmarkScroll: NSScrollView?
    private var bookmarkScrollTarget: CGFloat?
    private var historyMoreButton: NSButton?
    private var isLoadingHistory = false

    /// The history and other text rows on screen, for tests.
    private(set) var rowCount = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        wash.startPoint = CGPoint(x: 0.5, y: 1)
        wash.endPoint = CGPoint(x: 0.5, y: 0)
        layer?.addSublayer(wash)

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

    override func layout() {
        super.layout()
        wash.frame = CGRect(x: 0, y: bounds.height - 220, width: bounds.width, height: 220)
    }

    func configure(with model: StartPageModel) {
        guard model != self.model || column.arrangedSubviews.isEmpty else { return }
        self.model = model
        let tint = model.spaceColor ?? .controlAccentColor
        wash.colors = [tint.withAlphaComponent(0.16).cgColor, tint.withAlphaComponent(0).cgColor]

        let bookmarkOrigin = bookmarkScrollTarget ?? bookmarkScroll?.contentView.bounds.minX ?? 0
        historyMoreButton = nil
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowCount = 0

        let heading = NSTextField(labelWithString: model.spaceName.isEmpty ? StartPage.title : model.spaceName)
        heading.font = .systemFont(ofSize: 26, weight: .bold)
        heading.textColor = .labelColor
        column.addArrangedSubview(heading)

        if model.isPrivate {
            column.addArrangedSubview(note("Private Space: nothing is kept after these tabs close.", symbol: "eye.slash"))
        }

        let moreBookmarks = model.hasMoreBookmarks
            ? showMoreButton(#selector(showMoreBookmarks), label: "Show more bookmarks") : nil
        bookmarkScroll = addBookmarkSection(model.bookmarks, more: moreBookmarks)

        if !model.isPrivate {
            let history = model.history.isEmpty ? note("No recent visits.", symbol: "clock") : rows(model.history, symbol: "clock")
            let more = model.hasMoreHistory ? showMoreButton(#selector(showMoreHistory), label: "Show more history") : nil
            more?.isEnabled = !isLoadingHistory
            historyMoreButton = more
            column.addArrangedSubview(section("History", history, more: more))
        }
        if !model.recentlyClosed.isEmpty {
            column.addArrangedSubview(section("Recently closed", rows(Array(model.recentlyClosed.prefix(6)), symbol: "arrow.uturn.backward")))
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
        guard model.hasMoreBookmarks, let onRequestMore else { return }
        bookmarkScrollTarget = CGFloat(model.bookmarks.count) * StartPageIconButton.pitch
        bookmarkLimit += Self.pageSize
        onRequestMore()
    }

    @objc private func showMoreHistory() {
        guard model.hasMoreHistory, !isLoadingHistory, let onRequestMore else { return }
        isLoadingHistory = true
        historyMoreButton?.isEnabled = false
        historyLimit += Self.pageSize
        onRequestMore()
    }

    @objc private func deleteBookmark(_ item: NSMenuItem) {
        guard let link = item.representedObject as? StartPageModel.Link else { return }
        onRemoveBookmark?(link)
    }

    // MARK: - Pieces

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
        let row = NSStackView(views: buttons)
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
final class StartPageIconButton: NSButton {
    static let side: CGFloat = 39
    static let spacing: CGFloat = 4
    static let pitch = side + spacing

    private let favicon = FaviconImageView(side: 24)
    let link: StartPageModel.Link
    private let isPrivate: Bool
    private let open: () -> Void
    private var requestedIcon = false
    private var trackingArea: NSTrackingArea?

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

    override func mouseDown(with event: NSEvent) {
        InstantToolTip.shared.hide(for: self)
        super.mouseDown(with: event)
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
