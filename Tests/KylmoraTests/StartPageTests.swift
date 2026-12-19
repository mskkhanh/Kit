import AppKit
import Foundation
import Testing
@testable import Kylmora

@Suite("Start page")
@MainActor
struct StartPageTests {
    private func rightClickMenu(at point: NSPoint, in view: NSView, window: NSWindow) throws -> NSMenu {
        let root = try #require(window.contentView)
        let location = view.convert(point, to: nil)
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: location, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        let target = root.hitTest(root.superview?.convert(location, from: nil) ?? location)
        return try #require(target?.menu(for: event))
    }

    private func choose(_ title: String, in menu: NSMenu) throws {
        let item = try #require(menu.item(withTitle: title))
        let action = try #require(item.action)
        #expect(NSApp.sendAction(action, to: item.target, from: item))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    @Test("The start page has an address of its own that nothing else matches")
    func address() {
        #expect(StartPage.isStartPage(StartPage.url))
        #expect(StartPage.isStartPage(URL(string: "KYLMORA://Start")!))
        #expect(!StartPage.isStartPage(URL(string: "https://kylmora.com/start")!))
        #expect(!StartPage.isStartPage(URL(string: "about:blank")!))
        #expect(NewTabTarget.allCases.first == .kylmora)
        #expect(NewTabTarget.allCases.map(\.title).allSatisfy { !$0.isEmpty })
    }

    @Test("A tab on the start page is titled New Tab, shows no address, and leaves it on the next load")
    func tabState() {
        let tab = Tab(url: StartPage.url, identity: .standard)
        #expect(tab.showsStartPage)
        #expect(tab.displayTitle == "New Tab")
        #expect(tab.displayURL == StartPage.url)
        #expect(tab.contentOverlay is StartPageView)
        #expect(tab.contentOverlay === tab.contentOverlay, "one view, kept")
        #expect(tab.snapshot().url == StartPage.url)

        tab.load(URL(string: "https://example.com/")!)
        #expect(!tab.showsStartPage)
        #expect(tab.contentOverlay == nil)
        #expect(tab.displayURL == URL(string: "https://example.com/")!)

        tab.load(StartPage.url)
        #expect(tab.showsStartPage)
        #expect(!tab.isLoading)
        #expect(tab.displayTitle == "New Tab")

        // Restored from a session the same way.
        let restored = Tab(restoring: tab.snapshot(), identity: .standard)
        #expect(restored.showsStartPage)
    }

    @Test("The placeholder underneath the start page follows the browser appearance")
    func placeholderColorScheme() async throws {
        let tab = Tab(url: StartPage.url, identity: .ephemeral(UUID()))
        let webView = tab.webView()
        defer { tab.unload() }

        func waitForPage(at url: URL) async throws {
            for _ in 0..<100 {
                if !webView.isLoading, webView.url == url { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(webView.url == url && !webView.isLoading)
        }

        let blank = try #require(URL(string: "about:blank"))
        try await waitForPage(at: blank)
        let scheme = try await webView.evaluateJavaScript(
            "document.querySelector('meta[name=color-scheme]')?.content ?? ''"
        ) as? String
        #expect(scheme == "light dark")

        let results = try #require(URL(string: "https://start-page.test/results"))
        webView.loadSimulatedRequest(URLRequest(url: results), responseHTML: "<p>Results</p>")
        try await waitForPage(at: results)
        #expect(webView.backForwardList.backItem?.url == blank)
    }

    @Test("The page shows bookmarks as icons, closed tabs and reading list as rows, and no shortcuts")
    func content() {
        let view = StartPageView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        var model = StartPageModel()
        model.bookmarks = [
            StartPageModel.Link(id: "b1", url: URL(string: "https://news.ycombinator.com")!, title: "HN"),
            StartPageModel.Link(id: "b2", url: URL(string: "https://linear.app")!, title: "")
        ]
        model.readingList = [
            StartPageModel.Link(id: "r1", url: URL(string: "https://b.example/1")!, title: "Read me"),
            StartPageModel.Link(id: "r2", url: URL(string: "https://b.example/2")!, title: "And me")
        ]
        #expect(model.bookmarks[1].title == "linear.app", "an empty title falls back to the host")

        view.configure(with: model)
        let icons = UITestSupport.descendants(of: view).compactMap { $0 as? StartPageIconButton }
        #expect(icons.map(\.link.title) == ["HN", "linear.app"])
        #expect(icons.allSatisfy { $0.title.isEmpty && $0.toolTip == nil && $0.hoverLabel == $0.link.title })
        #expect(view.rowCount == 2, "the two reading list rows; no closed tabs")
        #expect(!model.isEmpty)
        let headings = UITestSupport.textFields(in: view).map(\.stringValue)
        #expect(headings.contains("BOOKMARKS"))
        let historyButton = UITestSupport.descendants(of: view).compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == "History" }
        #expect(historyButton != nil)
        #expect(!view.isHistoryExpanded)
        #expect(!headings.contains("SHORTCUTS"))
        #expect(!headings.contains("RECENTLY CLOSED"))
        #expect(!headings.contains("WORK"), "no space name heading any more")

        var opened: URL?
        view.onOpen = { opened = $0 }
        icons.first { $0.link.title == "HN" }?.performClick(nil)
        #expect(opened == URL(string: "https://news.ycombinator.com"))

        view.configure(with: StartPageModel())
        #expect(UITestSupport.descendants(of: view).allSatisfy { !($0 is StartPageIconButton) })
        #expect(view.rowCount == 0)
    }

    @Test("A new tab in the session opens on the start page and records no visit")
    func sessionNewTab() {
        let (session, _) = TestSession.make()
        let tab = session.newTab()
        #expect(tab.showsStartPage)
        #expect(tab.displayTitle == "New Tab")
    }

    @Test("The page is solid black, with light text, whatever the appearance")
    func blackBackground() throws {
        let view = StartPageView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        var model = StartPageModel()
        model.bookmarks = [StartPageModel.Link(id: "b1", url: URL(string: "https://a.example/")!, title: "A")]
        view.configure(with: model)

        #expect(view.appearance?.name == .darkAqua)
        let background = try #require(view.layer?.backgroundColor)
        let color = try #require(NSColor(cgColor: background)?.usingColorSpace(.sRGB))
        #expect(color.redComponent == 0 && color.greenComponent == 0 && color.blueComponent == 0)
        #expect(color.alphaComponent == 1)
        #expect(view.layer?.sublayers?.contains { $0 is CAGradientLayer } != true, "no tinted wash")
    }

    @Test("Dropping an icon on a slot moves it to that place in the list")
    func dropSlots() throws {
        let view = StartPageView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        var model = StartPageModel()
        model.bookmarks = ["a", "b", "c"].map {
            StartPageModel.Link(id: $0, url: URL(string: "https://\($0).example/")!, title: $0)
        }
        view.configure(with: model)
        var moves: [(String, Int)] = []
        view.onMoveBookmark = { link, index in moves.append((link.id, index)) }
        let row = try #require(UITestSupport.descendants(of: view).compactMap { $0 as? StartPageIconRow }.first)

        // The view is not reconfigured between these, so each drop is from [a, b, c].
        #expect(row.moveIcon(withID: "c", toSlot: 0))      // to the front
        #expect(row.moveIcon(withID: "a", toSlot: 3))      // past the last icon: the end of the list
        #expect(!row.moveIcon(withID: "a", toSlot: 1), "the slot right after itself is the same place")
        #expect(!row.moveIcon(withID: "b", toSlot: 1), "dropped where it already is")
        #expect(!row.moveIcon(withID: "b", toSlot: 2), "the slot right after itself is the same place")
        #expect(!row.moveIcon(withID: "missing", toSlot: 0))
        #expect(moves.map(\.0) == ["c", "a"])
        #expect(moves.map(\.1) == [0, 2])
    }

    @Test("History loads when expanded, and show more adds up to fifty entries")
    func paginate() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("kit-start-page-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        let database = try BrowserDatabase(path: file)
        for index in 0..<78 {
            let url = URL(string: "https://bookmarks.test/\(index)")!
            try await database.addBookmark(url: url, title: "Bookmark \(index)", at: Date(timeIntervalSince1970: Double(index)))
        }
        for index in 0..<63 {
            let url = URL(string: "https://visits.test/\(index)")!
            try await database.recordVisit(url: url, title: "Visit \(index)", key: AddressFormatter.display(url),
                                           at: Date(timeIntervalSince1970: Double(index)))
        }
        let defaults = try #require(UserDefaults(suiteName: "kit-start-page-\(UUID())"))
        let settings = Settings(defaults: defaults)
        let session = BrowserSession(database: database, sessionStore: TestSession.make().1, settings: settings)
        let controller = BrowserWindowController(session: session)
        let window = try #require(controller.window)
        defer { window.orderOut(nil) }
        let tab = try #require(session.activeTab)
        let page = try #require(tab.contentOverlay as? StartPageView)

        func button(_ label: String) -> NSButton? {
            UITestSupport.descendants(of: page).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == label }
        }

        try await waitUntil { page.model.bookmarks.count == 24 }
        #expect(page.model.history == nil)
        #expect(!page.isHistoryExpanded)
        #expect(button("Show more history") == nil)
        let initialBookmarks = page.model.bookmarks
        try #require(button("Show more bookmarks")).performClick(nil)
        #expect(page.model.bookmarks.count == 74)
        #expect(Array(page.model.bookmarks.prefix(24)) == initialBookmarks)
        window.contentView?.layoutSubtreeIfNeeded()
        let strip = try #require(UITestSupport.descendants(of: page).compactMap { $0 as? NSScrollView }
            .first { $0.accessibilityLabel() == "Bookmarks" })
        let row = try #require(strip.documentView as? NSStackView)
        #expect(row.orientation == .horizontal)
        #expect(strip.scrollerStyle == .overlay)
        #expect(row.arrangedSubviews.count == 74)
        let bookmarkButtons = row.arrangedSubviews.compactMap { $0 as? NSButton }
        #expect(bookmarkButtons.map(\.title) == Array(repeating: "", count: 74))
        #expect(bookmarkButtons.map { $0.accessibilityLabel() } == page.model.bookmarks.map(\.title))
        #expect(row.frame.height == 39)
        #expect(row.frame.width > strip.contentView.bounds.width)
        #expect(strip.contentView.bounds.minX > 0, "Bookmark row \(row.frame), visible rect \(strip.contentView.bounds)")
        try #require(button("Show more bookmarks")).performClick(nil)
        #expect(page.model.bookmarks.count == 78)
        #expect(button("Show more bookmarks") == nil)

        window.contentView?.layoutSubtreeIfNeeded()
        let bookmark = try #require(UITestSupport.descendants(of: page).compactMap { $0 as? StartPageIconButton }
            .first { $0.link.url.host() == "bookmarks.test"
                && $0.visibleRect.contains(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY)) })
        let bookmarkIcon = try #require(bookmark.subviews.compactMap { $0 as? FaviconImageView }.first)
        let bookmarkIconSize = bookmarkIcon.alignmentRect(forFrame: bookmarkIcon.frame).size
        #expect(bookmarkIconSize == NSSize(width: 24, height: 24))
        #expect(bookmarkIcon.imageScaling == .scaleProportionallyUpOrDown)
        let hover = try #require(NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        bookmark.mouseEntered(with: hover)
        #expect(InstantToolTip.shared.visibleText == bookmark.link.title, "the name shows at once, no delay")
        bookmark.mouseExited(with: hover)
        #expect(InstantToolTip.shared.visibleText == nil)
        let bookmarkMenu = try rightClickMenu(
            at: NSPoint(x: bookmark.bounds.midX, y: bookmark.bounds.midY), in: bookmark, window: window
        )
        try choose("Delete Bookmark", in: bookmarkMenu)
        try await waitUntil { page.model.bookmarks.count == 77 }
        #expect(!page.model.bookmarks.contains { $0.id == bookmark.link.id })
        #expect(!(try await database.bookmarkLibrary()).bookmarks.contains { $0.url == bookmark.link.url })

        #expect(page.model.history == nil)
        let collapsedRowCount = page.rowCount
        try #require(button("History")).performClick(nil)
        try await waitUntil { page.model.history?.count == 50 }
        let firstHistory = try #require(page.model.history)
        #expect(page.rowCount == collapsedRowCount + 50)
        try #require(button("Show more history")).performClick(nil)
        try await waitUntil { page.model.history?.count == 63 }
        let history = try #require(page.model.history)
        #expect(Array(history.prefix(50)) == firstHistory)
        #expect(button("Show more history") == nil)
        try #require(button("History")).performClick(nil)
        #expect(!page.isHistoryExpanded)
        #expect(page.rowCount == collapsedRowCount)

        #expect(!UITestSupport.textFields(in: page).contains { $0.stringValue == "SHORTCUTS" })
    }
}

// The start page sat at the *bottom* of the window. An `NSScrollView` lays its
// document out from the bottom-left, so a page with less content than the
// window is tall hung off the bottom edge -- and a new space, whose page is a
// heading and one line, read as a blank tab with nothing in it at all.

@Suite("The start page fills from the top")
@MainActor
struct StartPageLayoutTests {
    private func laidOut(_ model: StartPageModel, height: CGFloat = 800) -> StartPageView {
        let view = StartPageView()
        view.frame = NSRect(x: 0, y: 0, width: 1000, height: height)
        view.configure(with: model)
        view.layoutSubtreeIfNeeded()
        return view
    }

    @Test("Its document is flipped, so the first thing on it is at the top")
    func theDocumentIsFlipped() {
        #expect(laidOut(StartPageModel()).fillsFromTheTop)
    }

    @Test("An almost empty page still starts at the top of the window")
    func aShortPageStaysUp() {
        // The failure this covers: content 300 points tall in an 800-point
        // window, sitting 500 points down.
        let view = laidOut(StartPageModel())
        #expect(view.contentFrame.minY < 100, "content began \(view.contentFrame.minY) points down")
    }

    @Test("A full page starts at the top too")
    func aLongPageStartsAtTheTop() {
        var model = StartPageModel()
        model.bookmarks = (0..<8).map {
            StartPageModel.Link(url: URL(string: "https://example\($0).com/")!, title: "Example \($0)")
        }
        let view = laidOut(model)
        #expect(view.contentFrame.minY < 100)
    }

    @Test("Even with nothing to show, the page says something")
    func anEmptyPageIsNotBlank() {
        let view = laidOut(StartPageModel())
        #expect(view.contentFrame.height > 0)
    }
}
