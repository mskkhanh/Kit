import AppKit
import Foundation
import Testing
@testable import Kylmora

@Suite("Tab bar above the page")
@MainActor
struct TabStripTests {
    @Test("The strip shows one cell per tab, marks the active one, and reports clicks")
    func cells() {
        let strip = TabStripView(frame: NSRect(x: 0, y: 0, width: 800, height: TabStripView.height))
        let tabs = [
            Tab(url: URL(string: "https://a.example/")!, identity: .standard),
            Tab(url: URL(string: "https://b.example/")!, identity: .standard),
            Tab(url: URL(string: "https://c.example/")!, identity: .standard)
        ]
        strip.show(tabs, activeID: tabs[1].id, isPrivate: false)
        #expect(strip.cells.count == 3)
        #expect(strip.cells.map(\.isActive) == [false, true, false])
        #expect(strip.cells[0].accessibilityLabel() == "a.example")

        var selected: Tab?
        var closed: Tab?
        strip.onSelect = { selected = $0 }
        strip.onClose = { closed = $0 }
        #expect(strip.cells[2].accessibilityPerformPress())
        strip.cells[0].onClose?()
        #expect(selected === tabs[2])
        #expect(closed === tabs[0])

        strip.refresh(activeID: tabs[2].id)
        #expect(strip.cells.map(\.isActive) == [false, false, true])
        strip.show([], activeID: nil, isPrivate: false)
        #expect(strip.cells.isEmpty)
    }

    @Test("The entire inactive tab switches tabs, including its background")
    func compactTabHitTargets() throws {
        let strip = TabStripView(frame: NSRect(x: 0, y: 0, width: 800, height: TabStripView.height))
        let address = AddressField()
        strip.setInlineAddressField(address)
        let first = Tab(url: URL(string: "https://first.example/")!, identity: .standard)
        let second = Tab(url: URL(string: "https://second.example/")!, identity: .standard)
        strip.show([first, second], activeID: second.id, isPrivate: false)
        strip.layoutSubtreeIfNeeded()

        let firstCell = strip.cells[0]
        #expect(!firstCell.mouseDownCanMoveWindow)
        #expect(firstCell.acceptsFirstMouse(for: nil))
        let icon = try #require(firstCell.subviews.first(where: { $0 is FaviconImageView }))
        let title = try #require(firstCell.subviews.compactMap { $0 as? NSTextField }
            .first(where: { $0.stringValue == first.displayTitle }))

        let inactiveClose = try #require(firstCell.subviews.first(where: { $0 is IconButton }))
        let oldCloseArea = firstCell.convert(NSPoint(x: inactiveClose.bounds.midX, y: inactiveClose.bounds.midY),
                                            from: inactiveClose)
        let otherTargets = [icon, title].map {
            firstCell.convert(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY), from: $0)
        }
        let card = firstCell.bounds.insetBy(dx: 2, dy: 2)
        let backgroundTargets = [
            NSPoint(x: card.minX, y: card.midY),
            NSPoint(x: card.midX, y: card.minY),
            NSPoint(x: card.midX, y: card.maxY),
            NSPoint(x: card.maxX, y: card.maxY)
        ]
        let gap = strip.convert(NSPoint(x: -1, y: card.midY), from: firstCell)
        #expect(strip.hitTest(gap) !== firstCell)

        let secondCell = strip.cells[1]
        let addressPoint = strip.convert(NSPoint(x: address.bounds.midX, y: address.bounds.midY), from: address)
        let addressTarget = strip.hitTest(addressPoint)
        #expect(addressTarget === address || addressTarget?.isDescendant(of: address) == true)

        let close = try #require(secondCell.subviews.first(where: { $0 is IconButton }))
        secondCell.setHovered(true)
        let closePoint = strip.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), from: close)
        #expect(strip.hitTest(closePoint) === close)
        secondCell.setHovered(false)

        // Each press and release selects the tab and moves the address field.
        strip.onSelect = { [weak strip] tab in strip?.refresh(activeID: tab.id) }
        for localPoint in otherTargets + backgroundTargets + [oldCloseArea] {
            strip.refresh(activeID: second.id)
            strip.layoutSubtreeIfNeeded()
            let point = strip.convert(localPoint, from: firstCell)
            let target = try #require(strip.hitTest(point))
            try #require(target === firstCell)
            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            let up = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 2, clickCount: 1, pressure: 0
            ))
            #expect(inactiveClose.isHidden)
            target.mouseDown(with: down)

            strip.show([first, second], activeID: second.id, isPrivate: false)
            #expect(strip.cells[0] === firstCell)

            let drift = try #require(NSEvent.mouseEvent(
                with: .leftMouseDragged, location: NSPoint(x: point.x + 1, y: point.y + 5),
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 2, clickCount: 1, pressure: 1
            ))
            target.mouseDragged(with: drift)
            target.mouseUp(with: up)
            #expect(firstCell.isActive)
            #expect(address.superview === firstCell)
        }
    }

    @Test("The browser window delivers one click over the favicon, title or background")
    func windowDispatchesTabClick() throws {
        let size = NSRect(x: 0, y: 0, width: 800, height: 500)
        let window = BrowserWindow(
            contentRect: size, styleMask: [.titled, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.titlebarAppearsTransparent = true
        let container = ContentContainerView(frame: size)
        window.contentView = container
        window.tabStrip = container.tabStrip
        defer { window.orderOut(nil) }

        let strip = container.tabStrip
        let first = Tab(url: URL(string: "https://first.example/")!, identity: .standard)
        let second = Tab(url: URL(string: "https://second.example/")!, identity: .standard)
        strip.show([first, second], activeID: second.id, isPrivate: false)
        container.layoutSubtreeIfNeeded()

        let cell = strip.cells[0]
        let icon = try #require(cell.subviews.first { $0 is FaviconImageView })
        let title = try #require(cell.subviews.compactMap { $0 as? NSTextField }
            .first { $0.stringValue == first.displayTitle })
        let points = [icon, title].map {
            cell.convert(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY), from: $0)
        } + [NSPoint(x: cell.bounds.maxX - 5, y: cell.bounds.midY)]
        var selections = 0
        strip.onSelect = { [weak strip] tab in
            selections += 1
            strip?.refresh(activeID: tab.id)
        }

        for (index, localPoint) in points.enumerated() {
            strip.refresh(activeID: second.id)
            container.layoutSubtreeIfNeeded()
            let point = cell.convert(localPoint, to: nil)
            try send(.mouseMoved, to: point, in: window)
            #expect(window.updateTabHover(at: point) === NSCursor.pointingHand)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: index,
                    clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
                ))
                window.sendEvent(event)
            }

            #expect(selections == index + 1)
            #expect(cell.isActive)
            #expect(container.topBar.addressField.superview === cell)
        }
    }

    @Test("Hover reveals Close on both types of tab and leaving hides it")
    func hoverClose() throws {
        let session = TestSession.make().0
        let active = try #require(session.activeTab)
        let other = session.newTab(url: URL(string: "about:blank#inactive")!, select: false)
        let controller = BrowserWindowController(session: session)
        let window = try #require(controller.window as? BrowserWindow)
        window.setContentSize(NSSize(width: 1318, height: 650))
        defer { window.orderOut(nil) }
        let strip = try #require(window.tabStrip)
        let cell = try #require(strip.cells.first)
        let inactiveCell = try #require(strip.cells.first(where: { $0.tab === other }))
        window.contentView?.layoutSubtreeIfNeeded()
        strip.layoutSubtreeIfNeeded()
        cell.layoutSubtreeIfNeeded()
        inactiveCell.layoutSubtreeIfNeeded()

        let close = try #require(cell.subviews.compactMap { $0 as? IconButton }.first)
        let inactiveClose = try #require(inactiveCell.subviews.compactMap { $0 as? IconButton }.first)
        #expect(cell.toolTip == nil && inactiveCell.toolTip == nil)
        #expect(UITestSupport.textFields(in: inactiveCell).contains { $0.toolTip == other.displayURL.absoluteString })
        #expect(close.isHidden)
        try send(.mouseMoved, to: cell.convert(NSPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: nil), in: window)
        #expect(!close.isHidden)
        #expect(close.frame.midX > cell.bounds.maxX - 25)

        let favicon = try #require(inactiveCell.subviews.first(where: { $0 is FaviconImageView }))
        let faviconPoint = NSPoint(x: favicon.frame.midX, y: favicon.frame.midY)
        for point in [faviconPoint, NSPoint(x: inactiveCell.bounds.midX, y: inactiveCell.bounds.midY),
                      NSPoint(x: inactiveCell.bounds.maxX - 2, y: inactiveCell.bounds.midY)] {
            let location = inactiveCell.convert(point, to: nil)
            try send(.mouseMoved, to: location, in: window)
            #expect(window.updateTabHover(at: location) === NSCursor.pointingHand)
            #expect(!inactiveClose.isHidden)
        }
        #expect(!favicon.isHidden)
        #expect(inactiveCell.toolbarButton(at: inactiveCell.convert(faviconPoint, to: nil)) == nil)
        #expect(close.isHidden)
        try send(.mouseMoved, to: inactiveCell.convert(NSPoint(x: -2, y: faviconPoint.y), to: nil), in: window)
        #expect(inactiveClose.isHidden)
        let closePoint = inactiveCell.convert(
            NSPoint(x: inactiveClose.frame.midX, y: inactiveClose.frame.midY), to: nil
        )
        try send(.mouseMoved, to: closePoint, in: window)
        try #require(!inactiveClose.isHidden)
        try click(closePoint, in: window)
        #expect(!session.allTabs.contains { $0 === other })
        #expect(session.activeTab === active)

        let remaining = try #require(strip.cells.first)
        let remainingClose = try #require(remaining.subviews.compactMap { $0 as? IconButton }.first)
        window.contentView?.layoutSubtreeIfNeeded()
        strip.layoutSubtreeIfNeeded()
        remaining.layoutSubtreeIfNeeded()
        let activeClosePoint = remaining.convert(
            NSPoint(x: remainingClose.frame.midX, y: remainingClose.frame.midY), to: nil
        )
        try send(.mouseMoved, to: activeClosePoint, in: window)
        try #require(!remainingClose.isHidden)
        expectNoHoverFeedback(on: remainingClose, label: "Close Tab")
        try click(activeClosePoint, in: window)
        #expect(!session.allTabs.contains { $0 === active })
    }

    @Test("The address centers the favicon and the full link, then edits and copies it",
          arguments: [720, 1318])
    func addressEditorAndMenu(width: Int) async throws {
        let url = try #require(URL(string: "https://example.test/path?q=copy#fragment"))
        let settings = Settings.shared
        let savedFullAddress = settings.showsFullAddress
        settings.showsFullAddress = true
        defer { settings.showsFullAddress = savedFullAddress }
        let session = TestSession.make().0
        let tab = session.newTab(url: url)
        let controller = BrowserWindowController(session: session)
        controller.urlPasteboard = .withUniqueName()
        let window = try #require(controller.window as? BrowserWindow)
        window.setContentSize(NSSize(width: width, height: 650))
        defer { window.orderOut(nil) }
        let strip = try #require(window.tabStrip)
        let cell = try #require(strip.cells.first(where: { $0.tab === tab }))
        let address = try #require(cell.subviews.compactMap { $0 as? AddressField }.first)
        window.contentView?.layoutSubtreeIfNeeded()
        strip.layoutSubtreeIfNeeded()
        address.layoutSubtreeIfNeeded()
        // Compact tabs scroll the selected tab into view after layout.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }

        let summary = try #require(address.subviews.compactMap { $0 as? NSStackView }.first)
        let label = try #require(summary.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
        #expect(label.stringValue == url.absoluteString)
        #expect(summary.toolTip == url.absoluteString)
        settings.showsFullAddress = false
        #expect(label.stringValue == "example.test")
        settings.showsFullAddress = true
        #expect(label.stringValue == url.absoluteString)
        summary.layoutSubtreeIfNeeded()
        let favicon = try #require(summary.arrangedSubviews.first as? FaviconImageView)
        // NSImageView adds alignment insets to its frame around the image.
        let iconRect = favicon.alignmentRect(forFrame: favicon.frame)
        let faviconSide: CGFloat = 10
        #expect(abs(iconRect.width - faviconSide) < 0.5)
        #expect(abs(iconRect.height - faviconSide) < 0.5)
        #expect(address.bounds.contains(address.pageMenuButton.frame))
        #expect((address.layer?.cornerRadius ?? 0) == 0)
        #expect((address.layer?.borderWidth ?? 0) == 0)
        #expect((address.layer?.backgroundColor?.alpha ?? 0) == 0)
        #expect((cell.layer?.backgroundColor?.alpha ?? 0) == 0)
        #expect(abs(summary.frame.midX - address.bounds.midX) < 1)
        #expect(abs(summary.frame.midY - address.bounds.midY) < 0.6)
        #expect(summary.frame.minX > address.pageMenuButton.frame.maxX)
        #expect(!summary.isHidden)
        let toolbar = try #require((window.contentView as? ContentContainerView)?.topBar)
        let addressInBar = address.convert(address.bounds, to: toolbar)
        #expect(abs(addressInBar.minY - toolbar.bounds.minY) < 0.5)
        #expect(abs(addressInBar.maxY - toolbar.bounds.maxY) < 0.5)
        #expect(abs(address.pageMenuButton.frame.midY - address.bounds.midY) < 0.6)
        let center = address.convert(NSPoint(x: address.bounds.midX, y: address.bounds.midY), to: nil)
        let bottom = address.convert(NSPoint(x: address.bounds.midX, y: address.bounds.minY + 1), to: nil)
        try click(bottom, in: window)
        #expect(summary.isHidden)
        #expect((address.layer?.backgroundColor?.alpha ?? 0) == 0)
        #expect(address.convert(address.bounds, to: toolbar) == addressInBar)
        let input = try #require(UITestSupport.textFields(in: address).first { $0.delegate is CommandBar })
        #expect(!input.isHidden)
        let editor = try #require(window.firstResponder as? NSTextView)
        let layout = try #require(editor.layoutManager)
        let textContainer = try #require(editor.textContainer)
        layout.ensureLayout(for: textContainer)
        let line = layout.usedRect(for: textContainer).offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
        let visibleLine = editor.convert(line, to: address)
        #expect(abs(visibleLine.midY - address.bounds.midY) < 0.6)
        #expect(visibleLine.minY > address.bounds.minY)
        #expect(visibleLine.maxY < address.bounds.maxY)
        #expect(input.convert(input.bounds, to: address).minX > address.pageMenuButton.frame.maxX)
        let gray = try #require((editor.selectedTextAttributes[.backgroundColor] as? NSColor)?.usingColorSpace(.sRGB))
        #expect(gray.redComponent == gray.greenComponent && gray.greenComponent == gray.blueComponent)
        #expect(abs(gray.redComponent - 0.25) < 0.01)
        #expect(editor.string == url.absoluteString)
        #expect(editor.selectedRange() == NSRange(location: 0, length: (url.absoluteString as NSString).length))
        editor.string = "https://unfinished.test/"
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(!summary.isHidden)
        #expect(label.stringValue == url.absoluteString)
        #expect((address.layer?.backgroundColor?.alpha ?? 0) == 0)

        var activatedAnchor: NSView?
        address.onOpenPageMenu = { activatedAnchor = $0 }
        let button = address.pageMenuButton
        expectNoHoverFeedback(on: button, label: "Page Menu")
        let menuPoint = address.convert(NSPoint(x: button.frame.midX, y: button.frame.midY), to: nil)
        try #require(strip.visibleCell(at: menuPoint) === cell,
                     "Menu at \(menuPoint), strip \(strip.frame), tab \(cell.frame), visible \(cell.visibleRect)")
        try click(menuPoint, in: window)
        #expect(activatedAnchor === button)
        let menu = try #require(controller.makePageMenu())
        #expect(menu.item(withTitle: "Reader Mode") != nil)
        let copy = try #require(menu.item(withTitle: "Copy Address"))
        try perform(copy)
        #expect(controller.urlPasteboard.string(forType: .string) == url.absoluteString)

        try click(center, in: window)
        let reopenedEditor = try #require(window.firstResponder as? NSTextView)
        reopenedEditor.string = "  https://example.test/next#anchor  "
        reopenedEditor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(session.activeTab?.url == URL(string: "https://example.test/next#anchor"))
        #expect(!summary.isHidden)
        #expect(label.stringValue == "https://example.test/next#anchor")
    }

    @Test("Dividers follow each gap and both ends of the address as tabs change width or close")
    func dividerFollowsTabGap() throws {
        let container = ContentContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 400))
        container.setPage(NSView())
        let strip = container.tabStrip
        let tabs = ["a", "b", "c"].map { Tab(url: URL(string: "https://\($0).example/")!, identity: .standard) }
        strip.show(tabs, activeID: tabs[0].id, isPrivate: false)
        let row = try #require(strip.cells.first?.superview as? TabStripRow)

        for active in [tabs[0], tabs[2]] {
            strip.refresh(activeID: active.id)
            container.layoutSubtreeIfNeeded()
            let address = try #require(strip.cells.first { $0.isActive }).frame
            let edges = row.dividers.filter(\.boundsAddress).map(\.rect)
            #expect(edges.count == 2)
            #expect(edges.first.map { $0.maxX <= address.minX && address.minX - $0.maxX < 4 } == true)
            #expect(edges.last.map { $0.minX >= address.maxX && $0.minX - address.maxX < 4 } == true)
            for (left, right) in zip(strip.cells, strip.cells.dropFirst()) {
                let gap = row.dividers.map(\.rect).filter { $0.minX >= left.frame.maxX && $0.maxX <= right.frame.minX }
                #expect(gap.count == 1)
                let divider = try #require(gap.first)
                #expect(abs(divider.midX - (left.frame.maxX + right.frame.minX) / 2) < 1)
                #expect(abs(divider.midY - row.bounds.midY) < 1)
                #expect(divider.width <= 1 && divider.height > divider.width)
                let point = row.convert(NSPoint(x: divider.midX, y: divider.midY), to: nil)
                #expect(strip.visibleCell(at: point) == nil)
            }
        }

        strip.cells[0].setHovered(true)
        #expect((strip.cells[0].layer?.backgroundColor?.alpha ?? 0) == 0)
        strip.show([tabs[0]], activeID: tabs[0].id, isPrivate: false)
        container.layoutSubtreeIfNeeded()
        // A tab on its own keeps only the line after its address.
        #expect(row.dividers.count == 1)
        let end = try #require(row.dividers.first)
        #expect(end.boundsAddress && end.rect.minX >= strip.cells[0].frame.maxX)

        // No tab selected: the stand-in address slot keeps its ends marked.
        strip.refresh(activeID: nil)
        container.layoutSubtreeIfNeeded()
        #expect(row.dividers.filter(\.boundsAddress).count == 2)
    }

    @Test("Double-clicking empty toolbar space maximizes the browser and restores it on the next double-click")
    func emptyToolbarDoubleClickMaximizes() throws {
        let controller = BrowserWindowController(session: TestSession.make().0)
        let window = try #require(controller.window as? BrowserWindow)
        let screen = try #require(window.screen ?? NSScreen.main)
        let toolbar = try #require((window.contentView as? ContentContainerView)?.topBar)
        let original = screen.visibleFrame.insetBy(dx: 80, dy: 60)
        window.setFrameAutosaveName("")
        window.setFrame(original, display: false)
        defer { window.orderOut(nil) }

        let area = toolbar.inlineTabArea
        let address = toolbar.addressField
        for expected in [screen.visibleFrame, original] {
            window.contentView?.layoutSubtreeIfNeeded()
            let empty = area.convert(NSPoint(x: area.bounds.maxX - 20, y: area.bounds.midY), to: nil)
            try #require(window.tabStrip?.visibleCell(at: empty) == nil)
            let before = window.frame
            try click(empty, in: window)
            #expect(window.frame == before)
            try click(empty, in: window, count: 2)
            #expect(window.frame == expected)
        }

        window.contentView?.layoutSubtreeIfNeeded()
        let center = address.convert(NSPoint(x: address.bounds.midX, y: address.bounds.midY), to: nil)
        try click(center, in: window, count: 2)
        #expect(window.frame == original)
        #expect(window.firstResponder is NSTextView)
    }

    @Test("The page menu saves On and Off for the current website across settings reloads")
    func darkModeFromPageMenu() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("site-settings.json")
        let darkMode = BoostCoordinator(store: BoostStore(folder: folder), siteSettings: SiteSettings(file: file))
        let session = TestSession.make().0
        let article = try #require(URL(string: "https://reading.example/first"))
        let sameWebsite = try #require(URL(string: "https://www.reading.example/second"))
        let other = try #require(URL(string: "https://other.example/"))
        let controller = BrowserWindowController(session: session, boostCoordinator: darkMode)
        defer { controller.window?.orderOut(nil) }
        func toggleItem() throws -> NSMenuItem {
            try #require(controller.makePageMenu()?.item(withTitle: "Dark Mode for This Website"))
        }

        let firstTab = session.newTab(url: article)
        let enable = try toggleItem()
        #expect(enable.state == .off)
        try perform(enable)
        #expect(try toggleItem().state == .on)
        #expect(SiteSettings(file: file).resolve(.darkMode, for: sameWebsite) == "on")

        _ = session.newTab(url: other)
        #expect(try toggleItem().state == .off)
        session.selectTab(firstTab)
        try perform(toggleItem())
        #expect(try toggleItem().state == .off)
        #expect(SiteSettings(file: file).resolve(.darkMode, for: article) == "off")
        #expect(SiteSettings(file: file).resolve(.darkMode, for: other) == "automatic")
    }

    private func perform(_ item: NSMenuItem) throws {
        let action = try #require(item.action)
        #expect(NSApp.sendAction(action, to: item.target, from: item))
    }

    private func expectNoHoverFeedback(on button: IconButton, label: String) {
        button.updateTrackingAreas()
        #expect(button.toolTip == nil)
        #expect(button.accessibilityLabel() == label)
        #expect(!button.trackingAreas.contains { $0.owner === button && $0.options.contains(.mouseEnteredAndExited) })
    }

    private func send(_ type: NSEvent.EventType, to point: NSPoint, in window: BrowserWindow, count: Int = 1) throws {
        let event = try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: count, pressure: type == .leftMouseDown ? 1 : 0
        ))
        window.sendEvent(event)
    }

    private func click(_ point: NSPoint, in window: BrowserWindow, count: Int = 1) throws {
        try send(.leftMouseDown, to: point, in: window, count: count)
        try send(.leftMouseUp, to: point, in: window, count: count)
    }

    @Test("The toolbar collapses and returns without moving tabs out of it")
    func toolbarVisibility() {
        let container = ContentContainerView(frame: NSRect(x: 0, y: 0, width: 700, height: 400))
        let page = NSView()
        container.setPage(page)
        container.layoutSubtreeIfNeeded()
        #expect(container.tabStrip.superview === container.topBar.inlineTabArea)
        let pageHeight = page.frame.height
        #expect(abs(container.topBar.frame.height - Style.Metrics.topBarHeight * 0.75 * 0.80) < 0.5)
        #expect(container.topBar.layer?.backgroundColor == Style.Colors.topBarFill.cgColor)
        for button in [container.topBar.backButton, container.topBar.forwardButton, container.topBar.downloadsButton] {
            let frame = container.topBar.convert(button.bounds, from: button)
            #expect(container.topBar.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }

        container.setToolbarVisibility(hidden: true, automaticallyHides: false)
        container.layoutSubtreeIfNeeded()
        #expect(container.topBar.isHidden)
        #expect(abs(page.frame.height - pageHeight - Style.Metrics.compactTopBarHeight) < 1)

        container.setToolbarVisibility(hidden: false, automaticallyHides: false)
        container.layoutSubtreeIfNeeded()
        #expect(!container.topBar.isHidden)
        #expect(abs(page.frame.height - pageHeight) < 1)
    }

    @Test("The address field moves to the selected compact tab",
          arguments: [720.0, 1318.0])
    func inlineLayout(width: CGFloat) throws {
        let container = ContentContainerView(frame: NSRect(x: 0, y: 0, width: width, height: 500))
        let bar = container.topBar
        bar.setActions((1...7).map { TopBarAction(symbolName: "gear", label: "Action \($0)") {} })
        let page = NSView()
        container.setPage(page)
        container.layoutSubtreeIfNeeded()
        #expect(bar.addressField.isDescendant(of: bar.inlineTabArea))

        let tabs = [
            Tab(url: URL(string: "https://a.example/")!, identity: .standard),
            Tab(url: URL(string: "https://b.example/")!, identity: .standard)
        ]
        container.tabStrip.show(tabs, activeID: tabs[0].id, isPrivate: false)
        container.layoutSubtreeIfNeeded()

        #expect(container.tabStrip.superview === bar.inlineTabArea)
        #expect(bar.addressField.superview === container.tabStrip.cells[0])
        let inactiveTab = container.tabStrip.cells[1]
        let icon = try #require(inactiveTab.subviews.compactMap { $0 as? FaviconImageView }.first)
        let iconRect = icon.alignmentRect(forFrame: icon.frame)
        #expect(abs(iconRect.width - 10) < 0.5 && abs(iconRect.height - 10) < 0.5)
        #expect(abs(inactiveTab.convert(iconRect, to: bar).midY - bar.bounds.midY) < 0.6)
        #expect(bar.addressField.frame.width > 70)
        #expect(abs(bar.convert(bar.backButton.bounds, from: bar.backButton).minX - Style.Metrics.chromeInset) < 1)
        if width == 1318.0 {
            #expect(abs(container.tabStrip.cells[0].frame.width - 205) < 1)
        }
        #expect(container.tabStrip.cells[0].frame.width == inactiveTab.frame.width)
        #expect(abs(page.frame.maxY - bar.frame.minY) < 1)
        let firstX = bar.convert(bar.addressField.bounds, from: bar.addressField).minX

        container.tabStrip.refresh(activeID: tabs[1].id)
        container.layoutSubtreeIfNeeded()
        #expect(bar.addressField.superview === container.tabStrip.cells[1])
        #expect(container.tabStrip.cells[0].frame.width == container.tabStrip.cells[1].frame.width)
        #expect(bar.convert(bar.addressField.bounds, from: bar.addressField).minX > firstX)

    }

    @Test("The top tab strip has no New Tab button")
    func noNewTabButton() {
        let strip = TabStripView()
        let labels = UITestSupport.buttons(in: strip).compactMap { $0.accessibilityLabel() }
        #expect(!labels.contains("New Tab"))
    }

    @Test("The browser menus, settings and command palette have no sidebar controls")
    func removedSidebarCommands() {
        let stub = MenuDelegateStub()
        let menu = MainMenu.build(bookmarks: stub, history: stub, tabs: stub, pinnedSites: stub, spaces: stub)
        func titles(in menu: NSMenu) -> [String] {
            menu.items.flatMap { [$0.title] + ($0.submenu.map(titles(in:)) ?? []) }
        }
        #expect(!titles(in: menu).contains {
            $0.localizedCaseInsensitiveContains("sidebar") || $0.localizedCaseInsensitiveContains("web panel")
        })
        let removed = ["toggle-compact", "open-scratchpad", "toggle-web-panel", "pop-out-web-panel", "add-web-panel"]
        #expect(!CommandCatalog.all.contains { $0.id.contains("sidebar") || removed.contains($0.id) })
        #expect(!ToolbarLayout.catalog.contains { $0.label == "AI Assistant" })
        #expect(ShortcutManager.shared.definition(for: "toggle-sidebar") == nil)
    }
}
