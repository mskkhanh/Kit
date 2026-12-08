import AppKit

/// The active Space's tabs and the selected tab's address field.
@MainActor
final class TabStripView: NSView {
    static let height: CGFloat = 34 * Style.Metrics.compactTopBarScale
    private static let cellWidth: CGFloat = 180
    private static let inlineCellWidth: CGFloat = 124
    private static let minimumAddressWidth: CGFloat = 100
    private static let maximumAddressWidth: CGFloat = 410
    private static let cellSpacing: CGFloat = 4
    private static let inset: CGFloat = 8

    weak var session: BrowserSession?
    var onSelect: ((Tab) -> Void)?
    var onClose: ((Tab) -> Void)?
    /// A cell was dragged from one position to another. `to` is a
    /// pre-removal insertion index, the way a table drop reports one.
    var onReorder: ((Int, Int) -> Void)?

    /// The line drawn at the gap a dragged cell would land in.
    private let dropIndicator = NSView()

    private let scroll = NSScrollView()
    private let row = NSStackView()
    private let hairline = NSBox()
    private var pointerTracking: NSTrackingArea?
    private weak var hoveredCell: TabStripCell?
    private var cellWidths: [NSLayoutConstraint] = []
    private var cellHeights: [NSLayoutConstraint] = []
    private(set) var cells: [TabStripCell] = []

    private var inlineAddressField: AddressField?
    private weak var addressCell: TabStripCell?
    private let emptyAddressSlot = NSView()
    private var addressConstraints: [NSLayoutConstraint] = []
    private lazy var emptyAddressWidth = emptyAddressSlot.widthAnchor.constraint(equalToConstant: Self.maximumAddressWidth)

    private var isInline: Bool { inlineAddressField != nil }
    private var cellWidth: CGFloat { isInline ? Self.inlineCellWidth : Self.cellWidth }
    private var cellHeight: CGFloat { isInline ? Self.height : Self.height - 8 }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = Self.cellSpacing
        row.edgeInsets = NSEdgeInsets(top: 0, left: Self.inset, bottom: 0, right: Self.inset)
        row.translatesAutoresizingMaskIntoConstraints = false
        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(row)
        scroll.documentView = document

        dropIndicator.wantsLayer = true
        dropIndicator.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        dropIndicator.layer?.cornerRadius = 1
        dropIndicator.isHidden = true
        addSubview(dropIndicator)

        hairline.boxType = .separator
        hairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairline)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: document.topAnchor),
            row.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.heightAnchor.constraint(equalTo: scroll.heightAnchor),
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel("Tab bar")
    }

    required init?(coder: NSCoder) {
        fatalError("TabStripView is created in code only")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerTracking { removeTrackingArea(pointerTracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate],
            owner: self
        )
        addTrackingArea(area)
        pointerTracking = area
    }

    func setHoveredCell(_ cell: TabStripCell?) {
        guard hoveredCell !== cell else { return }
        hoveredCell?.setHovered(false)
        hoveredCell = cell
        cell?.setHovered(true)
    }

    func visibleCell(at location: NSPoint) -> TabStripCell? {
        guard visibleRect.contains(convert(location, from: nil)) else { return nil }
        return cells.first { cell in
            !cell.isHiddenOrHasHiddenAncestor
                && cell.visibleRect.contains(cell.convert(location, from: nil))
        }
    }

    func setInlineAddressField(_ field: AddressField?) {
        guard field !== inlineAddressField else { return }
        unmountAddress()
        inlineAddressField = field
        hairline.isHidden = isInline
        for height in cellHeights { height.constant = cellHeight }
        mountAddress()
        updateWidths()
    }

    override func layout() {
        super.layout()
        if isInline { updateWidths() }
    }

    private func mountAddress() {
        guard let field = inlineAddressField else { return }
        let selected = cells.first(where: \.isActive)
        let host: NSView = selected ?? emptyAddressSlot
        guard field.superview !== host else { return }

        unmountAddress()
        addressCell = selected
        selected?.showsInlineAddress = true
        if selected == nil {
            emptyAddressSlot.translatesAutoresizingMaskIntoConstraints = false
            row.insertArrangedSubview(emptyAddressSlot, at: 0)
        }
        if let selected {
            selected.mountAddressField(field)
        } else {
            host.addSubview(field)
        }
        addressConstraints = [
            field.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 2),
            field.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -2),
            field.centerYAnchor.constraint(equalTo: host.centerYAnchor)
        ]
        if selected == nil {
            addressConstraints.append(emptyAddressWidth)
            addressConstraints.append(emptyAddressSlot.heightAnchor.constraint(equalToConstant: cellHeight))
        }
        NSLayoutConstraint.activate(addressConstraints)
        updateWidths()
        if let selected { scrollToActiveSoon(selected) }
    }

    private func unmountAddress() {
        NSLayoutConstraint.deactivate(addressConstraints)
        addressConstraints.removeAll()
        inlineAddressField?.finishEditing()
        inlineAddressField?.removeFromSuperview()
        addressCell?.showsInlineAddress = false
        addressCell = nil
        emptyAddressSlot.removeFromSuperview()
    }

    private func updateWidths() {
        // Keep a neighboring tab partly visible on a narrow window, while
        // reserving enough space for the address and its controls.
        let neighbor = cells.count > 1 ? Self.cellSpacing + 64 : 0
        let room = scroll.contentView.bounds.width - 2 * Self.inset - neighbor
        let addressWidth = min(Self.maximumAddressWidth, max(Self.minimumAddressWidth, room))
        for (cell, constraint) in zip(cells, cellWidths) {
            let width = cell === addressCell ? addressWidth : cellWidth
            if constraint.constant != width { constraint.constant = width }
        }
        if emptyAddressWidth.constant != addressWidth { emptyAddressWidth.constant = addressWidth }
    }

    private func scrollToActiveSoon(_ cell: TabStripCell) {
        DispatchQueue.main.async { [weak self, weak cell] in
            guard let self, let cell, cell.isActive, self.cells.contains(where: { $0 === cell }) else { return }
            self.layoutSubtreeIfNeeded()
            self.scrollToVisible(cell)
            (self.window as? BrowserWindow)?.refreshTabHover()
        }
    }

    /// The tabs the strip is currently showing, so the next fill can tell an
    /// arrival from a redraw.
    private var shownIDs: Set<UUID> = []
    private var showsPrivateTabs = false

    /// Rebuilds the cells. Tens of tabs, not thousands, so cheap enough on
    /// every change.
    func show(_ tabs: [Tab], activeID: UUID?, isPrivate: Bool) {
        // Session changes can refresh a tab between mouse-down and mouse-up.
        // Keep the views handling that click whenever the tab order is the same.
        if showsPrivateTabs == isPrivate, cells.count == tabs.count,
           zip(cells, tabs).allSatisfy({ $0.0.tab === $0.1 }) {
            refresh(activeID: activeID)
            return
        }
        showsPrivateTabs = isPrivate
        // Which tabs are genuinely new, worked out before the cells are thrown
        // away. Every cell is rebuilt on every change, so without this a tab
        // that merely changed its title would spring in beside one that was
        // actually just opened, and the movement would stop meaning anything.
        //
        // Nothing arrives on a first fill, and nothing arrives when the strip
        // and its previous contents have no tab at all in common: that is a
        // different space's list rather than this one's list changing, and
        // animating it sends every cell across the strip at once. A space
        // switch has its own transition and does not want this one on top.
        let ids = Set(tabs.map(\.id))
        let arrived = ids.isDisjoint(with: shownIDs) ? [] : ids.subtracting(shownIDs)
        shownIDs = ids

        setHoveredCell(nil)
        unmountAddress()
        for cell in cells { cell.removeFromSuperview() }
        cellWidths.removeAll(keepingCapacity: true)
        cellHeights.removeAll(keepingCapacity: true)
        cells = tabs.map { tab in
            let cell = TabStripCell(tab: tab, isPrivate: isPrivate)
            cell.isActive = tab.id == activeID
            cell.session = session
            cell.onSelect = { [weak self] in self?.onSelect?(tab) }
            cell.onClose = { [weak self] in self?.onClose?(tab) }
            cell.onDrag = { [weak self, weak cell] point in
                guard let self, let cell else { return }
                self.showDropIndicator(at: self.dropIndex(forPointerX: self.convert(point, from: cell).x))
            }
            cell.onDrop = { [weak self, weak cell] point in
                guard let self, let cell else { return }
                self.dropIndicator.isHidden = true
                guard let from = self.cells.firstIndex(where: { $0 === cell }) else { return }
                let to = self.dropIndex(forPointerX: self.convert(point, from: cell).x)
                guard to != from, to != from + 1 else { return }
                self.onReorder?(from, to)
            }
            row.addArrangedSubview(cell)
            let width = cell.widthAnchor.constraint(equalToConstant: cellWidth)
            cellWidths.append(width)
            width.isActive = true
            let height = cell.heightAnchor.constraint(equalToConstant: cellHeight)
            cellHeights.append(height)
            height.isActive = true
            if arrived.contains(tab.id) {
                SpringPresence.slideIn(
                    cell, from: CGVector(dx: -Style.Motion.entrySlide, dy: 0), fading: true
                )
            }
            return cell
        }
        mountAddress()
        if !isInline, let active = cells.first(where: \.isActive) { scrollToActiveSoon(active) }
    }

    private func scrollToVisible(_ cell: NSView) {
        guard let document = scroll.documentView else { return }
        document.layoutSubtreeIfNeeded()
        let frame = cell.convert(cell.bounds, to: document)
        document.scrollToVisible(frame.insetBy(dx: -Self.cellSpacing * 2, dy: 0))
    }

    /// Where a pointer at `x` (in the strip's coordinates) would drop: the
    /// number of cells whose midpoint lies to its left.
    func dropIndex(forPointerX x: CGFloat) -> Int {
        let midpoints = cells.map { cell -> CGFloat in
            let frame = convert(cell.bounds, from: cell)
            return frame.midX
        }
        return Self.dropIndex(pointerX: x, midpoints: midpoints)
    }

    static func dropIndex(pointerX x: CGFloat, midpoints: [CGFloat]) -> Int {
        midpoints.filter { $0 < x }.count
    }

    private func showDropIndicator(at index: Int) {
        guard !cells.isEmpty else { return }
        let x: CGFloat
        if index >= cells.count {
            x = convert(cells[cells.count - 1].bounds, from: cells[cells.count - 1]).maxX + Self.cellSpacing / 2
        } else {
            x = convert(cells[index].bounds, from: cells[index]).minX - Self.cellSpacing / 2
        }
        dropIndicator.frame = NSRect(x: x - 1, y: 5, width: 2, height: bounds.height - 10)
        dropIndicator.isHidden = false
    }

    /// Refreshes titles, favicons and state without rebuilding.
    func refresh(activeID: UUID?) {
        for cell in cells {
            cell.isActive = cell.tab.id == activeID
            cell.refresh()
        }
        mountAddress()
    }
}

/// One tab in the strip: favicon, title, and a close button that appears on
/// hover; a speaker when the tab is playing sound.
@MainActor
final class TabStripCell: NSView {
    let tab: Tab
    weak var session: BrowserSession?
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    /// The pointer moved while dragging the cell; the point is in the
    /// cell's coordinates.
    var onDrag: ((NSPoint) -> Void)?
    /// The drag ended at this point (cell coordinates).
    var onDrop: ((NSPoint) -> Void)?
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            updateLook()
        }
    }
    var showsInlineAddress = false {
        didSet {
            // In the address pill the page menu takes the left side, so
            // close moves to the right, where it is easier to reach.
            closeLeading.isActive = !showsInlineAddress
            closeTrailing.isActive = showsInlineAddress
            refresh()
        }
    }
    private var pressPoint: NSPoint?
    private var isDragging = false

    private let favicon = FaviconImageView(side: FaviconImageView.side * Style.Metrics.compactTopBarScale)
    private let title = NSTextField(labelWithString: "")
    private let audio = NSImageView()
    private let emoji = NSTextField(labelWithString: "")
    private let close = IconButton(symbolName: "xmark.circle.fill", label: "Close Tab", side: 24,
                                   symbolScale: Style.Metrics.compactTopBarScale)
    private var hovering = false
    private lazy var closeLeading = close.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 18)
    private lazy var closeTrailing = close.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -17)

    init(tab: Tab, isPrivate: Bool) {
        self.tab = tab
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 7 * Style.Metrics.compactTopBarScale
        layer?.cornerCurve = .continuous

        favicon.translatesAutoresizingMaskIntoConstraints = false
        favicon.show(for: tab.displayURL, in: tab.currentWebView, isPrivate: isPrivate)
        emoji.font = .systemFont(ofSize: 13 * Style.Metrics.compactTopBarScale)
        emoji.alignment = .center
        emoji.translatesAutoresizingMaskIntoConstraints = false
        emoji.isHidden = true
        title.font = .systemFont(ofSize: 12)
        title.lineBreakMode = .byTruncatingTail
        title.translatesAutoresizingMaskIntoConstraints = false
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        audio.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Playing sound")
        audio.symbolConfiguration = .init(pointSize: 10 * Style.Metrics.compactTopBarScale, weight: .medium)
        audio.contentTintColor = .secondaryLabelColor
        audio.translatesAutoresizingMaskIntoConstraints = false
        close.translatesAutoresizingMaskIntoConstraints = false
        close.contentTintColor = Style.Colors.primaryText
        close.setClickHandler { [weak self] in self?.onClose?() }
        close.isHidden = true
        for view in [favicon, title, audio, close, emoji] { addSubview(view) }

        NSLayoutConstraint.activate([
            favicon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 33),
            favicon.centerYAnchor.constraint(equalTo: centerYAnchor),
            emoji.centerXAnchor.constraint(equalTo: favicon.centerXAnchor),
            emoji.centerYAnchor.constraint(equalTo: favicon.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: favicon.trailingAnchor, constant: 6),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: audio.leadingAnchor, constant: -4),
            audio.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            audio.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeLeading,
            close.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        toolTip = tab.displayURL.absoluteString
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("TabStripCell is created in code only")
    }

    func refresh() {
        title.stringValue = tab.displayTitle
        emoji.stringValue = tab.emoji ?? ""
        title.isHidden = showsInlineAddress
        audio.isHidden = showsInlineAddress || !tab.isPlayingAudio
        setAccessibilityLabel(tab.displayTitle)
        updateLook()
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onSelect else { return false }
        onSelect()
        return true
    }

    private func updateLook() {
        let selected = showsInlineAddress
            ? NSColor(white: 0.5, alpha: 0.10)
            : NSColor.controlAccentColor.withAlphaComponent(0.16)
        let hover = NSColor.labelColor.withAlphaComponent(0.06)
        layer?.backgroundColor = isActive ? selected.cgColor : (hovering ? hover.cgColor : NSColor.clear.cgColor)
        title.textColor = isActive ? .labelColor : .secondaryLabelColor
        title.font = .systemFont(ofSize: 12, weight: isActive ? .medium : .regular)
        close.isHidden = !hovering
        favicon.isHidden = showsInlineAddress || tab.emoji != nil
        emoji.isHidden = showsInlineAddress || tab.emoji == nil
        addressField?.setHovered(hovering)
    }

    private var addressField: AddressField? {
        subviews.first(where: { $0 is AddressField }) as? AddressField
    }

    func mountAddressField(_ field: AddressField) {
        addSubview(field, positioned: .below, relativeTo: close)
        field.setHovered(hovering)
    }

    func toolbarButton(at location: NSPoint) -> IconButton? {
        if !close.isHidden, close.frame.contains(convert(location, from: nil)) {
            return close
        }
        return addressField?.toolbarButton(at: location)
    }

    func setHovered(_ isHovered: Bool) {
        guard hovering != isHovered else { return }
        hovering = isHovered
        updateLook()
    }

    func beginAddressEditing(at location: NSPoint) -> Bool {
        addressField?.beginEditing(at: location) ?? false
    }

    func pointerCursor(at location: NSPoint) -> NSCursor {
        if !isActive || toolbarButton(at: location) != nil { return .pointingHand }
        return addressField?.textCursor(at: location) ?? .arrow
    }

    // Compact tabs sit in the title bar. AppKit must send them the press
    // without treating it as a window drag or an activation-only click.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // All of the tab's background is interactive. Let the close button and
    // the address editor keep their own hit targets, including their children.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        guard !isHidden, bounds.contains(localPoint) else { return nil }
        if !close.isHidden, close.frame.contains(localPoint) { return close }
        // Route inactive tab titles and icons directly to the cell.
        guard isActive else { return self }
        if let hit = addressField?.hitTest(localPoint) { return hit }
        return self
    }

    /// The squeeze the tab gives under a click. See `SpringPress`.
    private lazy var press = SpringPress(view: self)

    override func mouseDown(with event: NSEvent) {
        pressPoint = event.locationInWindow
        isDragging = false
        if acceptsSpringPress { press.down() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressPoint else { return }
        if !isDragging, abs(event.locationInWindow.x - pressPoint.x) < 6 { return }
        isDragging = true
        onDrag?(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        defer { pressPoint = nil; isDragging = false }
        guard pressPoint != nil else {
            press.cancel()
            return
        }
        if isDragging {
            // A tab that was dragged into a new position has not been clicked,
            // and springing would say it had.
            press.cancel()
            onDrop?(point)
        } else if bounds.insetBy(dx: -3, dy: -3).contains(point) {
            press.up()
            onSelect?()
        } else {
            press.cancel()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let session else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
        }

        add("Reload Tab", #selector(reloadTab))
        add("Duplicate Tab", #selector(duplicateTab))
        add(session.isPinned(tab) ? "Unpin Tab" : "Pin Tab", #selector(togglePin))
        add(tab.isMuted ? "Unmute Tab" : "Mute Tab", #selector(toggleMute))
        menu.addItem(.separator())
        add(tab.isLocked ? "Unlock Tab" : "Lock Tab", #selector(toggleLock))
        add(tab.keepsAwake ? "Allow Sleep" : "Keep Awake", #selector(toggleKeepsAwake))
        add(tab.keepsInSidebar ? "Allow Archiving" : "Prevent Archiving", #selector(toggleKeepsInTabBar),
            enabled: !tab.isLocked)
        add("Sleep Now", #selector(sleepTab))
        add("Archive Tab", #selector(archiveTab), enabled: !tab.isLocked && !session.activeSpace.isPrivate)
        menu.addItem(.separator())
        add("Close Tab", #selector(closeTab), enabled: !tab.isLocked)
        return menu
    }

    @objc private func reloadTab() { tab.reload() }
    @objc private func duplicateTab() { _ = session?.duplicate(tab) }
    @objc private func togglePin() {
        guard let session else { return }
        if session.isPinned(tab) { session.unpin(tab) } else { session.pin(tab) }
    }
    @objc private func toggleMute() { tab.setMuted(!tab.isMuted) }
    @objc private func toggleLock() { tab.setLocked(!tab.isLocked) }
    @objc private func toggleKeepsAwake() { tab.setKeepsAwake(!tab.keepsAwake) }
    @objc private func toggleKeepsInTabBar() { tab.setKeepsInSidebar(!tab.keepsInSidebar) }
    @objc private func sleepTab() { session?.suspend([tab]) }
    @objc private func archiveTab() { session?.archive([tab]) }
    @objc private func closeTab() { onClose?() }

    override func otherMouseDown(with event: NSEvent) {
        // Middle click closes, like everywhere else.
        if event.buttonNumber == 2 { onClose?() }
    }
}
