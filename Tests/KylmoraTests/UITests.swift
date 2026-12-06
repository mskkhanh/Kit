import AppKit
import Testing
@testable import Kylmora

// These views are plain AppKit with no session behind them, which is the whole
// point of the UI layer: everything below is exercised with values, not with
// a running browser.

@Suite("Browser chrome metrics")
@MainActor
struct StyleTests {
    @Test("The selection pill fits inside the row it is drawn in")
    func pillFitsRow() {
        #expect(Style.Metrics.rowPillHeight < Style.Metrics.rowHeight)
        // An odd difference would put the pill half a point off centre.
        let slack = Style.Metrics.rowHeight - Style.Metrics.rowPillHeight
        #expect(slack > 0)
    }

    @Test("A tab row's favicon slot matches the one the existing sidebar uses")
    func faviconSlotsAgree() {
        #expect(Style.Metrics.faviconSide == FaviconImageView.side)
    }

    @Test("The corner radius never exceeds half the shape it rounds")
    func radiiAreDrawable() {
        #expect(Style.Metrics.rowCornerRadius <= Style.Metrics.rowPillHeight / 2)
        #expect(Style.Metrics.tileCornerRadius <= Style.Metrics.tileHeight / 2)
    }

    @Test("The traffic lights are clear of everything else on the titlebar row")
    func trafficLightsHaveRoom() {
        // Measured centre of the green button plus its radius, in points.
        #expect(Style.Metrics.trafficLightWidth > 71)
    }
}

@Suite("Breadcrumb")
@MainActor
struct BreadcrumbTests {
    @Test("A site and a title are joined; the address stays reachable")
    func showsSiteAndTitle() {
        let view = BreadcrumbView()
        view.show(site: "Example", title: "Welcome", address: "https://example.com/")
        #expect(view.toolTip == "https://example.com/")
        #expect(view.accessibilityValue() as? String == "https://example.com/")
        #expect(view.isEnabled)
    }

    @Test("A missing site name takes the separator with it")
    func omitsSeparatorWithoutSite() {
        let view = BreadcrumbView()
        view.show(site: nil, title: "Welcome", address: "https://example.com/")
        let text = (view.subviews.compactMap { $0 as? NSTextField }.first?.stringValue) ?? ""
        #expect(text == "Welcome")
        #expect(!text.contains("/"))
    }

    @Test("With no address there is nothing to disclose, so the control is inert")
    func inertWithoutAddress() {
        let view = BreadcrumbView()
        var activated = false
        view.onActivate = { activated = true }
        view.show(site: nil, title: "New Tab", address: nil)
        #expect(!view.isEnabled)
        #expect(view.accessibilityPerformPress() == false)
        #expect(!activated)
    }

    @Test("Activating the breadcrumb is what reveals the real address")
    func activatesWhenAddressed() {
        let view = BreadcrumbView()
        var activated = false
        view.onActivate = { activated = true }
        view.show(site: "Example", title: "Welcome", address: "https://example.com/")
        #expect(view.accessibilityPerformPress())
        #expect(activated)
    }
}

@Suite("Content top bar")
@MainActor
struct ContentTopBarTests {
    @Test("Reload and Stop Loading are absent from the toolbar")
    func hidesReloadButton() {
        let labels = UITestSupport.buttons(in: ContentTopBar()).compactMap { $0.accessibilityLabel() }
        #expect(!labels.contains("Reload"))
        #expect(!labels.contains("Stop Loading"))
    }

    @Test("History buttons follow the page, not the pointer")
    func historyButtonsFollowState() {
        let bar = ContentTopBar()
        bar.update(canGoBack: true, canGoForward: false)
        #expect(bar.backButton.isEnabled)
        #expect(!bar.forwardButton.isEnabled)
    }

    @Test("With no page, nothing on the bar pretends to be actionable")
    func disabledWithoutPage() {
        let bar = ContentTopBar()
        bar.update(canGoBack: false, canGoForward: false)
        #expect(!bar.forwardButton.isEnabled)
        #expect(!bar.backButton.isEnabled)
    }

    @Test("Trailing actions are the caller's, and an empty set is a valid one")
    func trailingActionsAreReplaceable() {
        let bar = ContentTopBar()
        var shared = 0
        bar.setActions([
            TopBarAction(symbolName: "square.and.arrow.up", label: "Share") { shared += 1 }
        ])
        let share = UITestSupport.buttons(in: bar).first { $0.accessibilityLabel() == "Share" }
        #expect(share != nil)
        // Invoked directly rather than through `sendAction`, which routes via
        // `NSApplication`. Tests run in parallel, so whether the shared
        // application exists yet depends on which suite got there first, and a
        // test that passes or fails on that ordering is worse than no test.
        if let share, let target = share.target, let action = share.action {
            _ = target.perform(action, with: share)
        }
        #expect(shared == 1)

        bar.setActions([])
        #expect(UITestSupport.buttons(in: bar).allSatisfy { $0.accessibilityLabel() != "Share" })
    }

    @Test("Downloads stays at the upper-right edge even with no optional actions",
          arguments: [600.0, 1400.0])
    func downloadsIsRightmost(width: CGFloat) {
        let bar = ContentTopBar(frame: NSRect(x: 0, y: 0, width: width, height: Style.Metrics.compactTopBarHeight))
        bar.setActions([TopBarAction(symbolName: "square.and.arrow.up", label: "Share") {}])
        bar.layoutSubtreeIfNeeded()
        let downloads = bar.downloadsButton
        #expect(downloads.accessibilityLabel() == "Downloads")
        #expect(abs(width - downloads.frame.maxX - Style.Metrics.topBarTrailingInset) < 1)
        #expect(abs(downloads.frame.midY - bar.bounds.midY) < 1)
        let share = bar.actionButton(labelled: "Share")
        #expect(share.map { bar.convert($0.bounds, from: $0).maxX < downloads.frame.minX } == true)
        bar.setActions([])
        bar.layoutSubtreeIfNeeded()
        #expect(!downloads.isHiddenOrHasHiddenAncestor)
        #expect(abs(width - downloads.frame.maxX - Style.Metrics.topBarTrailingInset) < 1)
    }
}

@Suite("The archive list")
@MainActor
struct ArchiveListTests {
    private func entry(_ title: String, space: String? = "Work") -> ArchiveListView.Entry {
        ArchiveListView.Entry(
            record: BrowserSession.ArchivedTab(
                snapshot: SessionSnapshot.Tab(url: URL(string: "https://example.com/\(title)")!, title: title),
                spaceID: UUID(),
                archivedAt: .now
            ),
            spaceName: space
        )
    }

    private func text(in list: ArchiveListView) -> String {
        UITestSupport.textFields(in: list).map(\.stringValue).joined(separator: " ")
    }

    private func clearButton(in list: ArchiveListView) -> NSButton? {
        UITestSupport.buttons(in: list).first { $0.title == "Clear" }
    }

    private func restoreAllButton(in list: ArchiveListView) -> NSButton? {
        UITestSupport.buttons(in: list).first { $0.title == "Put Back All" }
    }

    @Test("With archiving off, an empty list says where to turn it on")
    func emptyStatePointsAtTheSetting() {
        let list = ArchiveListView()
        list.show([], isArchivingEnabled: false)

        #expect(list.isEmpty)
        #expect(list.count == 0)
        #expect(text(in: list).contains("Nothing is archived"))
        #expect(text(in: list).contains("Settings"))
        // Nothing to clear, so the button that would is inert.
        #expect(clearButton(in: list)?.isEnabled == false)
    }

    @Test("With archiving on, the empty state promises sleeping tabs instead")
    func emptyStateWithArchivingOn() {
        let list = ArchiveListView()
        list.show([], isArchivingEnabled: true)
        #expect(text(in: list).contains("Nothing is archived yet"))
        #expect(!text(in: list).contains("Settings"))
    }

    @Test("Rows are listed, and the empty state gives way to them")
    func rowsReplaceTheEmptyState() {
        let list = ArchiveListView()
        list.show([entry("one"), entry("two")], isArchivingEnabled: true)

        #expect(!list.isEmpty)
        #expect(list.count == 2)
        let table = UITestSupport.descendants(of: list).compactMap { $0 as? NSTableView }.first
        #expect(table?.numberOfRows == 2)
        #expect(clearButton(in: list)?.isEnabled == true)
        #expect(restoreAllButton(in: list)?.isEnabled == true)
    }

    @Test("Put Back All is the way out of the archive that Clear is not")
    func putBackAllIsOfferedBesideClear() {
        let list = ArchiveListView()
        var restored = 0
        list.onRestoreAll = { restored += 1 }

        list.show([], isArchivingEnabled: true)
        // Nothing listed, nothing to put back.
        #expect(restoreAllButton(in: list)?.isEnabled == false)

        list.show([entry("one"), entry("two")], isArchivingEnabled: true)
        guard let button = restoreAllButton(in: list) else {
            Issue.record("the list offers no way to put everything back")
            return
        }
        #expect(button.isEnabled)
        button.performClick(nil)
        #expect(restored == 1)
    }

    @Test("The list is not a selection: a click puts the tab back")
    func rowsArePressedNotSelected() {
        let list = ArchiveListView()
        let table = UITestSupport.descendants(of: list).compactMap { $0 as? NSTableView }.first
        guard let table else {
            Issue.record("the list has no table")
            return
        }
        // A selection would be a second state to read on top of the click that
        // already acted.
        #expect(list.tableView(table, shouldSelectRow: 0) == false)
        #expect(table.selectionHighlightStyle == .none)
    }
}

@Suite("The archived row")
@MainActor
struct ArchivedRowTests {
    /// A real event object: the hover handlers take one, and an empty one is
    /// enough for a view that only looks at the pointer's presence.
    private func event() -> NSEvent {
        NSEvent.mouseEvent(
            with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
        )!
    }

    @Test("The remove button arrives with the pointer, not before")
    func removeButtonIsHoverOnly() {
        let row = ArchivedRowView()
        row.onRemove = {}
        let remove = UITestSupport.buttons(in: row).first
        #expect(remove?.isHidden == true)

        row.mouseEntered(with: event())
        #expect(remove?.isHidden == false)
        row.mouseExited(with: event())
        #expect(remove?.isHidden == true)
    }

    @Test("Pressing the row puts the tab back, so the whole row is the target")
    func pressingPicks() {
        let row = ArchivedRowView()
        var picked = 0
        row.onPick = { picked += 1 }
        #expect(row.accessibilityPerformPress())
        #expect(picked == 1)
    }

    @Test("The pill is taller than a tab row's, because the row has two lines")
    func pillFitsTwoLines() {
        let row = ArchivedRowView()
        row.frame = NSRect(x: 0, y: 0, width: 280, height: ArchivedRowView.rowHeight)
        // Inset from the row on every side, and starting where a tab row's pill
        // starts so the two lists line up.
        // Derived, not a literal: the pill starts at the row's own indent plus
        // the margin every pill in the app keeps, so changing the density moves
        // this list and the tab list together.
        let margin = (Style.Metrics.rowHeight - Style.Metrics.rowPillHeight) / 2
        #expect(row.pillRect.minX == Style.Metrics.chromeInset + margin)
        #expect(row.pillRect.height > Style.Metrics.rowPillHeight)
        #expect(row.pillRect.height < row.bounds.height)
    }
}

@Suite("Content container")
@MainActor
struct ContentContainerTests {
    @Test("Content fills the window while the backing material sits beneath it")
    func contentUsesNativeFrame() throws {
        let container = ContentContainerView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        container.layoutSubtreeIfNeeded()
        let material = try #require(container.subviews.compactMap { $0 as? NSVisualEffectView }.first)
        let card = try #require(container.topBar.superview)
        #expect(container.subviews.first === material)
        #expect(material.material == .sidebar)
        #expect(material.blendingMode == .behindWindow)
        #expect(card.frame == container.bounds)
        #expect(card.layer?.borderWidth == 0)
        #expect(card.layer?.cornerRadius == 0)
    }

    @Test("Setting a page twice does not leave the first one behind")
    func pageIsReplaced() {
        let container = ContentContainerView()
        let first = NSView()
        let second = NSView()
        container.setPage(first)
        container.setPage(second)
        #expect(first.superview == nil)
        #expect(second.superview != nil)
        container.setPage(nil)
        #expect(second.superview == nil)
    }
}

/// Walking a view tree is the only way to assert on views a component keeps
/// private, and every suite above needs the same three walks.
@MainActor
enum UITestSupport {
    static func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    static func accessibilityLabels(in view: NSView) -> [String] {
        descendants(of: view).compactMap { $0.accessibilityLabel() }
    }

    static func textFields(in view: NSView) -> [NSTextField] {
        descendants(of: view).compactMap { $0 as? NSTextField }
    }

    static func imageViews(in view: NSView) -> [NSImageView] {
        descendants(of: view).compactMap { $0 as? NSImageView }
    }

    /// The glyphs a row draws for itself: its badges, and nothing else.
    ///
    /// Not the favicon, which every row has, and not the face of a button --
    /// an `IconButton` carries its symbol in an image view of its own, because
    /// a symbol drawn by the button cell would sit underneath the button's own
    /// highlight layer. A button is a control the row hosts, not a glyph the
    /// row drew, so counting badges has to skip it. Hidden ancestors count as
    /// hidden: an image view inside a hidden button is not on screen, whatever
    /// its own flag says.
    static func badgeIcons(in view: NSView) -> [NSImageView] {
        imageViews(in: view).filter {
            !($0 is FaviconImageView)
                && !$0.isHiddenOrHasHiddenAncestor
                && !hasButtonAncestor($0, below: view)
        }
    }

    private static func hasButtonAncestor(_ view: NSView, below root: NSView) -> Bool {
        var next = view.superview
        while let current = next, current !== root {
            if current is NSButton { return true }
            next = current.superview
        }
        return false
    }

    static func buttons(in view: NSView) -> [NSButton] {
        descendants(of: view).compactMap { $0 as? NSButton }
    }

    /// A bare pointer-moved event, for driving `mouseEntered`/`mouseExited` on
    /// a view that is not in a window.
    static func hoverEvent() -> NSEvent {
        NSEvent.mouseEvent(
            with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
        )!
    }

    /// Alignment is a claim about frames, and a frame only exists once Auto
    /// Layout has run, so these two put the view in a host of a known width
    /// and resolve it.
    static func host(_ view: NSView, width: CGFloat, height: CGFloat) -> NSView {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.topAnchor.constraint(equalTo: host.topAnchor)
        ])
        host.layoutSubtreeIfNeeded()
        return host
    }



}

@Suite("Brand ring colours")
@MainActor
struct BrandPaletteTests {
    private func swatch(_ colors: [NSColor], side: Int = 8) -> NSImage {
        let image = NSImage(size: NSSize(width: side * colors.count, height: side))
        image.lockFocus()
        for (index, color) in colors.enumerated() {
            color.setFill()
            NSRect(x: index * side, y: 0, width: side, height: side).fill()
        }
        image.unlockFocus()
        return image
    }

    @Test("Grey, white and black are not brand colours")
    func chromaticFilter() {
        #expect(BrandPalette.isChromatic(.white) == false)
        #expect(BrandPalette.isChromatic(.black) == false)
        #expect(BrandPalette.isChromatic(NSColor(white: 0.5, alpha: 1)) == false)
        #expect(BrandPalette.isChromatic(.systemRed))
        #expect(BrandPalette.isChromatic(.systemBlue))
    }

    @Test("A multi-coloured icon yields its colours")
    func findsColors() {
        let found = BrandPalette.colors(in: swatch([.systemRed, .systemBlue, .systemGreen]))
        #expect(found.count >= 2)
    }

    @Test("Shades of one colour count as one, not as several")
    func mergesShades() {
        let red = NSColor.systemRed
        let lighter = red.blended(withFraction: 0.25, of: .white) ?? red
        let found = BrandPalette.colors(in: swatch([red, lighter]))
        #expect(found.count == 1)
    }

    @Test("Reds either side of the hue wrap are one colour, not two")
    func mergesAcrossTheHueSeam() {
        // Red sits at hue 0, so two shades of it can land at 0.998 and 0.004.
        // They are the same red to the eye and must bucket together. Stated as
        // explicit hues rather than .systemRed, whose exact value moves between
        // macOS releases — that drift is what hid this in the first place.
        let below = NSColor(hue: 0.998, saturation: 0.9, brightness: 0.9, alpha: 1)
        let above = NSColor(hue: 0.004, saturation: 0.9, brightness: 0.9, alpha: 1)
        #expect(BrandPalette.colors(in: swatch([below, above])).count == 1)
    }

    @Test("A monochrome icon gets a neutral ring rather than an invented one")
    func monochromeFallsBack() {
        let found = BrandPalette.colors(in: swatch([.white, .black, NSColor(white: 0.5, alpha: 1)]))
        #expect(found.isEmpty)
        #expect(BrandPalette.ringColors(for: nil).count >= 2)
    }

    @Test("The ring always closes, so a conic sweep shows no seam")
    func ringCloses() {
        for image in [swatch([.systemRed, .systemBlue]), swatch([.systemRed])] {
            let ring = BrandPalette.ringColors(for: image)
            #expect(ring.count >= 2)
            #expect(ring.first == ring.last)
        }
    }

    @Test("A single-colour icon still gets a gradient, not a flat line")
    func singleColorStillGradients() {
        let ring = BrandPalette.ringColors(for: swatch([.systemRed]))
        #expect(ring.count == 3)
        #expect(ring[0] != ring[1])
    }
}

