import AppKit
import Testing
@testable import Kylmora

// The ranker is the part of the command bar with judgement in it, so it is the
// part these tests are mostly about: which row is first, and why. The view is
// exercised only where it makes a decision of its own -- what collapses, what
// the arrow keys select, and how many rows fit -- never for its pixels.

private func tab(
    _ title: String,
    _ address: String,
    id: UUID = UUID(),
    isActive: Bool = false
) -> TabCandidate {
    TabCandidate(
        id: id,
        title: title,
        address: address,
        url: URL(string: "https://\(address)")!,
        isActive: isActive
    )
}

private func history(
    _ title: String,
    _ key: String,
    visits: Int = 1
) -> HistoryCandidate {
    HistoryCandidate(url: URL(string: "https://\(key)")!, title: title, key: key, visitCount: visits)
}

@Suite("Command bar ranking")
struct CommandRankerTests {
    @Test("An empty query has no answer, so it produces no rows")
    func emptyQueryRanksNothing() {
        let ranked = CommandRanker.rank(
            query: "   ",
            tabs: [tab("Example", "example.com")],
            history: [history("Example", "example.com")]
        )
        #expect(ranked.isEmpty)
    }

    @Test("Candidates that do not match are dropped, not ordered last")
    func nonMatchesAreExcluded() {
        let ranked = CommandRanker.rank(
            query: "zebra",
            tabs: [tab("Example", "example.com")],
            history: [history("Apple", "apple.com")]
        )
        #expect(ranked.isEmpty)
    }

    @Test("A query that is the whole host beats a query that is merely a prefix")
    func exactHostWinsOverPrefix() {
        let ranked = CommandRanker.rank(
            query: "apple.com",
            tabs: [],
            history: [
                history("Apple Developer", "developer.apple.com/docs"),
                history("Apple", "apple.com")
            ]
        )
        #expect(ranked.first?.subtitle == "apple.com")
    }

    @Test("An open tab outranks a history row of the same match quality")
    func openTabsOutrankHistory() {
        let ranked = CommandRanker.rank(
            query: "swift",
            // Same match quality on both sides, and the history row carries
            // the largest frequency bonus there is.
            tabs: [tab("Swift Forums", "swift.org/forums")],
            history: [history("Swift Docs", "swift.org/documentation", visits: 5_000)]
        )
        #expect(ranked.count == 2)
        #expect(ranked[0].kind == .openTab)
        #expect(ranked[1].kind == .history)
    }

    @Test("Frequency lifts a history row but cannot overturn a better match")
    func frequencyIsCappedBelowMatchQuality() {
        let ranked = CommandRanker.rank(
            query: "doc",
            tabs: [],
            history: [
                // Matches only inside a word, but visited constantly.
                history("Reference", "example.com/api-doc", visits: 5_000),
                // Matches from the first character of the address.
                history("Docs", "doc.example.com", visits: 1)
            ]
        )
        #expect(ranked.first?.subtitle == "doc.example.com")
        // The frequent one still ranks, and still got its full bonus.
        #expect(ranked.count == 2)
        #expect(ranked[1].score == CommandRanker.Tier.wordPrefix + CommandRanker.maximumFrequencyBonus)
    }

    @Test("The tab you are already looking at is not offered as somewhere to go")
    func activeTabIsExcluded() {
        let ranked = CommandRanker.rank(
            query: "example",
            tabs: [
                tab("Example", "example.com", isActive: true),
                tab("Example Two", "example.org")
            ],
            history: []
        )
        #expect(ranked.count == 1)
        #expect(ranked[0].subtitle == "example.org")
    }

    @Test("A history row for a page that is already open is folded into the tab")
    func historyDoesNotRepeatAnOpenTab() {
        let id = UUID()
        let ranked = CommandRanker.rank(
            query: "example",
            tabs: [tab("Example", "example.com", id: id)],
            history: [history("Example", "example.com", visits: 40)]
        )
        #expect(ranked.count == 1)
        #expect(ranked[0].action == .switchToTab(id))
    }

    @Test("Scheme and www are noise: pasting a full URL still matches its history row")
    func matchingIgnoresSchemeAndWWW() {
        let ranked = CommandRanker.rank(
            query: "https://www.example.com",
            tabs: [],
            history: [history("Example", "example.com")]
        )
        #expect(ranked.count == 1)
        #expect(ranked[0].score >= CommandRanker.Tier.exactHost)
    }

    @Test("Matching ignores case and accents")
    func matchingIsCaseAndDiacriticInsensitive() {
        #expect(CommandRanker.score(query: "CAFE", title: "Café Reviews", address: "example.com") != nil)
        #expect(CommandRanker.score(query: "café", title: "Cafe Reviews", address: "example.com") != nil)
    }

    @Test("The match ladder is ordered, and each rung is reachable")
    func tiersAreOrdered() {
        #expect(CommandRanker.score(query: "example.com", title: "x", address: "example.com/a")
                == CommandRanker.Tier.exactHost)
        #expect(CommandRanker.score(query: "exam", title: "x", address: "example.com/a")
                == CommandRanker.Tier.addressPrefix)
        #expect(CommandRanker.score(query: "wel", title: "Welcome", address: "example.com")
                == CommandRanker.Tier.titlePrefix)
        #expect(CommandRanker.score(query: "docs", title: "x", address: "apple.com/docs")
                == CommandRanker.Tier.wordPrefix)
        #expect(CommandRanker.score(query: "ampl", title: "x", address: "example.com")
                == CommandRanker.Tier.substring)
        #expect(CommandRanker.score(query: "zzz", title: "x", address: "example.com") == nil)
    }

    @Test("On an equal score the shorter, more canonical address comes first")
    func shorterAddressBreaksTies() {
        let ranked = CommandRanker.rank(
            query: "ex",
            tabs: [],
            history: [
                history("Deep", "example.com/a/deep/page"),
                history("Root", "example.com")
            ]
        )
        #expect(ranked.map(\.subtitle) == ["example.com", "example.com/a/deep/page"])
    }

    @Test("A configured address leads its aliases and replaces the homepage result", arguments: ["f", "fa"])
    func preferredAddressReplacesHomepage(query: String) {
        let profile = history("Profile", "www.facebook.com/khanhtdcom/")
        let root = history("Facebook", "www.facebook.com/", visits: 100)
        let otherPage = history("Reel", "www.facebook.com/reel/123")
        let matches = CommandRanker.rank(
            query: query,
            tabs: [tab("Facebook", "facebook.com")],
            history: [root, otherPage, profile],
            sources: CommandSources(topHits: false),
            blockedWebsiteHosts: ["facebook.com"],
            preferredAddress: profile.url
        )
        #expect(matches.first?.action == .openURL(profile.url))
        #expect(matches.first?.completionAddress == "facebook.com/khanhtdcom/")
        #expect(matches.first?.symbolName == "lock.fill")
        #expect(matches.map(\.action) == [.openURL(profile.url), .openURL(otherPage.url)])
        let noHistory = CommandRanker.rank(query: query, tabs: [], history: [], preferredAddress: profile.url)
        #expect(noHistory.first?.action == .openURL(profile.url))
    }

    @Test("Ranking does not depend on the order candidates were gathered in")
    func orderingIsTotal() {
        let entries = [
            history("One", "example.com/one", visits: 3),
            history("Two", "example.com/two", visits: 3),
            history("Three", "example.com/three", visits: 3)
        ]
        let forwards = CommandRanker.rank(query: "example", tabs: [], history: entries)
        let backwards = CommandRanker.rank(query: "example", tabs: [], history: entries.reversed())
        #expect(forwards == backwards)
    }

    @Test("The list is capped, and the cap keeps the best rows")
    func limitKeepsTheStrongestRows() {
        let entries = (0..<20).map { history("Page \($0)", "example.com/page\($0)") }
        let ranked = CommandRanker.rank(
            query: "example",
            tabs: [tab("Example", "example.com")],
            history: entries,
            limit: 3
        )
        #expect(ranked.count == 3)
        #expect(ranked[0].kind == .openTab)
    }

    @Test("Every row carries a stable identity and something to show")
    func rowsAreRenderable() {
        let ranked = CommandRanker.rank(
            query: "example",
            tabs: [tab("Example", "example.com")],
            history: [history("Other", "example.org")]
        )
        #expect(Set(ranked.map(\.id)).count == ranked.count)
        for result in ranked {
            #expect(!result.title.isEmpty)
            #expect(!result.subtitle.isEmpty)
            #expect(NSImage(systemSymbolName: result.symbolName, accessibilityDescription: nil) != nil)
        }
    }

    @Test("A titleless history entry falls back to its address rather than an empty row")
    func untitledHistoryStillReads() {
        let ranked = CommandRanker.rank(
            query: "example",
            tabs: [],
            history: [history("", "example.com")]
        )
        #expect(ranked.first?.title == "example.com")
    }
}

private func leftClick() -> NSEvent {
    NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: .zero,
        modifierFlags: [],
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1
    )!
}

@Suite("Command bar")
@MainActor
struct CommandBarViewTests {
    private func results(_ count: Int) -> [CommandResult] {
        CommandRanker.rank(
            query: "example",
            tabs: [],
            history: (0..<count).map { history("Page \($0)", "example.com/page\($0)") },
            limit: count
        )
    }

    private func bar(height: CGFloat = 800) -> CommandBar {
        let bar = CommandBar()
        bar.frame = NSRect(x: 0, y: 0, width: 1_200, height: height)
        bar.layoutSubtreeIfNeeded()
        return bar
    }

    @Test("The address panel stays opaque black over a light page")
    func opaqueBlackPanel() throws {
        let bar = bar()
        bar.appearance = NSAppearance(named: .aqua)
        bar.open()
        defer { bar.close() }
        let views = UITestSupport.descendants(of: bar)
        #expect(!views.contains { $0 is NSVisualEffectView })
        let panel = try #require(views.first { $0.layer?.backgroundColor == NSColor.black.cgColor })
        #expect(panel.layer?.backgroundColor?.alpha == 1)
        #expect(panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    @Test("With nothing to show the panel is one row: the list is collapsed")
    func emptyResultsCollapseTheList() {
        let bar = bar()
        bar.setResults([])
        #expect(bar.visibleResults.isEmpty)
        #expect(bar.selectedIndex == nil)
    }

    @Test("Only removable rows reveal a history button on hover")
    func historyButtonAppearsOnHover() throws {
        let row = CommandRowView()
        let button = try #require(row.subviews.compactMap { $0 as? IconButton }.first)
        let entered = try #require(NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        ))
        let exited = try #require(NSEvent.enterExitEvent(
            with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        ))
        row.mouseEntered(with: entered)
        #expect(button.isHidden)
        row.mouseExited(with: exited)

        var removed = false
        var opened = false
        row.onRemove = { removed = true }
        row.onClick = { opened = true }
        #expect(button.isHidden)
        row.mouseEntered(with: entered)
        #expect(!button.isHidden)
        button.performClick(nil)
        #expect(removed)
        #expect(!opened)
        row.mouseExited(with: exited)
        #expect(button.isHidden)
    }

    @Test("New Tab gives the placeholder and field editor the full input width", arguments: [360, 1_200])
    func newTabInputUsesThePanel(width: Int) throws {
        let size = NSRect(x: 0, y: 0, width: width, height: 500)
        let host = NSView(frame: size)
        let window = NSWindow(contentRect: size, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        let bar = CommandBar()
        bar.install(in: host)

        func fields(in view: NSView) -> [NSTextField] {
            view.subviews.flatMap { child in
                (child as? NSTextField).map { [$0] } ?? fields(in: child)
            }
        }

        bar.open(openInNewTab: true)
        let input = fields(in: bar).first { $0.isEditable }
        let field = try #require(input)
        #expect(field.placeholderString == "Search or enter address")
        #expect(abs(field.bounds.width - (min(bar.bounds.width - 2 * CommandBarMetrics.minimumSideGap,
                                              CommandBarMetrics.panelWidth) - 2 * CommandBarMetrics.fieldInset)) < 5)
        let editor = try #require(field.currentEditor() as? NSTextView)
        #expect(editor.visibleRect.width >= field.bounds.width - 12)
        editor.insertText("https://example.com/articles/latest", replacementRange: editor.selectedRange())
        #expect(editor.string == "https://example.com/articles/latest")
    }

    @Test("Rows appear when there is something to show")
    func resultsPopulateTheList() {
        let bar = bar()
        bar.setResults(results(3))
        #expect(bar.visibleResults.count == 3)
    }

    @Test("The command palette leaves results unselected")
    func commandPaletteDoesNotPreselect() {
        let bar = bar()
        bar.open(text: "example")
        bar.setResults(results(3))
        #expect(bar.selectedIndex == nil)
    }

    @Test("The address prompt selects the shortest match and ignores hover from rebuilt rows",
          arguments: [true, false])
    func addressPromptSelectsBestMatch(openInNewTab: Bool) throws {
        let bar = bar()
        let field = try #require(UITestSupport.textFields(in: bar).first { $0.delegate === bar })
        let home = history("Tủ Sách Nhỏ — những ghi chép", "tusachnho.pages.dev/")
        let pages = [
            history("Nháp — Bài học — Tủ Sách Nhỏ", "tusachnho.pages.dev/hoc/nhap/", visits: 40),
            history("Học — Tủ Sách Nhỏ", "tusachnho.pages.dev/hoc/", visits: 30),
            home
        ]
        bar.open(text: "t", openInNewTab: openInNewTab, websiteOnly: true)
        bar.setResults(CommandRanker.rank(query: "t", tabs: [], history: pages))
        #expect(bar.selectedIndex == 0)
        bar.moveSelection(by: 1)
        #expect(bar.selectedIndex == 1)

        field.stringValue = "tu"
        bar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        bar.setResults(CommandRanker.rank(query: "tu", tabs: [], history: pages))
        let rows = UITestSupport.descendants(of: bar).compactMap { $0 as? CommandRowView }
        let hovered = try #require(rows.last)
        hovered.mouseEntered(with: try #require(NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        )))
        #expect(rows.first?.isSelected == true)
        #expect(!hovered.isSelected)
        #expect(bar.selectedIndex == 0)
        #expect(bar.inlineCompletionSuffix == "sachnho.pages.dev")

        var performed: CommandAction?
        bar.onRun = { performed = $0 }
        bar.submit()
        #expect(performed == .openURL(home.url))
    }

    @Test("A complete address takes precedence over a similar history result")
    func completeAddressOpensAsTyped() {
        let bar = bar()
        let address = "https://example.com/news"
        bar.open(text: address, openInNewTab: true)
        let matches = CommandRanker.rank(
            query: address, tabs: [],
            history: [history("Latest news", "example.com/new-search")]
        )
        #expect(!matches.isEmpty)
        bar.setResults(matches)
        #expect(bar.selectedIndex == nil)
        var performed: CommandAction?
        bar.onRun = { performed = $0 }
        bar.submit()
        #expect(performed == .openURL(URL(string: address)!))
    }

    @Test("Down walks the list and stops at the end rather than wrapping")
    func downArrowWalksAndStops() {
        let bar = bar()
        bar.setResults(results(3))
        bar.moveSelection(by: 1)
        #expect(bar.selectedIndex == 0)
        bar.moveSelection(by: 1)
        bar.moveSelection(by: 1)
        #expect(bar.selectedIndex == 2)
        bar.moveSelection(by: 1)
        #expect(bar.selectedIndex == 2)
    }

    @Test("Up off the first row returns to the query line")
    func upArrowReturnsToTheQuery() {
        let bar = bar()
        bar.setResults(results(3))
        bar.moveSelection(by: 1)
        bar.moveSelection(by: -1)
        #expect(bar.selectedIndex == nil)
    }

    @Test("Up from the query line selects the last row")
    func upArrowFromTheQueryWrapsToTheEnd() {
        let bar = bar()
        bar.setResults(results(3))
        bar.moveSelection(by: -1)
        #expect(bar.selectedIndex == 2)
    }

    @Test("Arrows do nothing when there is no list")
    func arrowsAreInertWithoutResults() {
        let bar = bar()
        bar.setResults([])
        bar.moveSelection(by: 1)
        bar.moveSelection(by: -1)
        #expect(bar.selectedIndex == nil)
    }

    @Test("A new list drops the old selection rather than carrying a stale one")
    func newResultsClearTheSelection() {
        let bar = bar()
        bar.setResults(results(3))
        bar.moveSelection(by: 1)
        bar.setResults(results(2))
        #expect(bar.selectedIndex == nil)
    }

    @Test("The list is clipped to what fits the window, and grows when it can")
    func rowCountFollowsTheWindowHeight() {
        let tall = CommandBar.maximumVisibleRows(inHeight: 900)
        let short = CommandBar.maximumVisibleRows(inHeight: 300)
        #expect(tall > short)
        #expect(short >= 0)
        // The window's own minimum height must still leave the panel usable.
        #expect(CommandBar.maximumVisibleRows(inHeight: 460) >= 4)

        let bar = bar(height: 460)
        bar.setResults(results(8))
        #expect(bar.visibleResults.count == min(8, CommandBar.maximumVisibleRows(inHeight: 460)))
    }

    @Test("A window too short for even one row still shows the query field")
    func aVeryShortWindowShowsNoRows() {
        #expect(CommandBar.maximumVisibleRows(inHeight: 120) == 0)
        let bar = bar(height: 120)
        bar.setResults(results(4))
        #expect(bar.visibleResults.isEmpty)
    }

    @Test("Selecting by index is bounds-checked, so a stale row cannot be chosen")
    func selectionIsBoundsChecked() {
        let bar = bar()
        bar.setResults(results(2))
        bar.select(5)
        #expect(bar.selectedIndex == nil)
        bar.select(1)
        #expect(bar.selectedIndex == 1)
        bar.select(nil)
        #expect(bar.selectedIndex == nil)
    }

    @Test("Return with no row selected resolves the typed text the way the omnibox does")
    func returnWithoutSelectionNavigates() {
        let bar = bar()
        var performed: CommandAction?
        bar.onRun = { performed = $0 }
        bar.open(text: "example.com")
        bar.submit()
        #expect(performed == .openURL(URL(string: "https://example.com")!))
    }

    @Test("A faded completion keeps the typed prefix and Return opens the original address")
    func inlineCompletionOpensHistory() throws {
        let bar = bar()
        let entry = history("YouTube", "www.youtube.com/", visits: 3)
        let field = try #require(UITestSupport.textFields(in: bar).first { $0.delegate === bar })
        var performed: CommandAction?
        bar.onRun = { performed = $0 }
        bar.open(text: "y")
        bar.setResults(CommandRanker.rank(query: "y", tabs: [], history: [entry]))
        #expect(bar.queryText == "y")
        #expect(bar.inlineCompletionSuffix == "outube.com")

        field.stringValue = "you"
        bar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        #expect(bar.inlineCompletionSuffix == nil)
        bar.setResults(CommandRanker.rank(query: "you", tabs: [], history: [entry]))
        #expect(bar.inlineCompletionSuffix == "tube.com")
        bar.submit()
        #expect(performed == .openURL(entry.url))
    }

    @Test("Return before the debounce uses the current query's address suggestion")
    func rapidReturnAcceptsCompletion() async throws {
        let bar = bar()
        let entry = history("YouTube", "www.youtube.com/")
        var requestedWebsitesOnly = false
        bar.resultsProvider = { query, websiteOnly in
            requestedWebsitesOnly = websiteOnly
            return CommandRanker.rank(query: query, tabs: [], history: [entry])
        }
        var performed: CommandAction?
        var usedNewTab = false
        bar.onRun = {
            performed = $0
            usedNewTab = bar.isNewTabMode
        }
        bar.open(text: "y", openInNewTab: true)
        bar.submit()
        for _ in 0..<100 {
            if performed != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(performed == .openURL(entry.url))
        #expect(requestedWebsitesOnly)
        #expect(usedNewTab)
    }

    @Test("Closing every tab opens the start page with the address field focused")
    func closingLastTabOpensStartPage() async throws {
        let (_, store) = TestSession.make()
        let defaults = try #require(UserDefaults(suiteName: "kylmora.last-tab-test.\(UUID())"))
        let session = BrowserSession(database: nil, sessionStore: store, settings: Settings(defaults: defaults))
        session.newTab(url: URL(string: "about:blank"))
        let controller = BrowserWindowController(session: session)
        let window = try #require(controller.window)
        let root = try #require(window.contentView)
        let bar = try #require(UITestSupport.descendants(of: root).compactMap { $0 as? CommandBar }.first)
        defer { bar.close(); window.orderOut(nil) }

        session.closeAllTabs(in: session.activeSpace)
        for _ in 0..<100 where session.activeTab == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let tab = try #require(session.activeTab)
        #expect(session.activeSpace.tabs.count == 1)
        #expect(tab.showsStartPage)
        let address = try #require(UITestSupport.descendants(of: root).compactMap { $0 as? AddressField }.first)
        let field = try #require(UITestSupport.textFields(in: address).first { $0.delegate === bar })
        #expect(field.currentEditor() != nil)
        #expect(window.firstResponder === field.currentEditor())

        // Closing the lone start page keeps it rather than cycling tabs.
        controller.closeTab(nil)
        #expect(session.activeTab === tab)
        #expect(field.currentEditor() != nil)
    }

    @Test("New Tab opens the start page and types website suggestions in the toolbar")
    func browserNewTabOnlySuggestsWebsites() async throws {
        let databaseURL = FileManager.default.temporaryDirectory.appendingPathComponent("kit-omnibox-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let database = try BrowserDatabase(path: databaseURL)
        let site = try #require(URL(string: "https://www.youtube.com/"))
        try await database.recordVisit(url: site, title: "YouTube", key: AddressFormatter.display(site))
        try await database.addBookmark(url: URL(string: "https://favorite.test")!, title: "Saved page")
        let (_, store) = TestSession.make()
        let defaults = try #require(UserDefaults(suiteName: "kylmora.start-page-test.\(UUID())"))
        let session = BrowserSession(database: database, sessionStore: store, settings: Settings(defaults: defaults))
        let oldTab = try #require(session.activeTab)
        let count = session.activeSpace.tabs.count
        let controller = BrowserWindowController(session: session)
        let window = try #require(controller.window)
        let windowButtons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for button in windowButtons {
            #expect(window.standardWindowButton(button)?.isHidden == true)
        }
        let root = try #require(window.contentView)
        let bar = try #require(UITestSupport.descendants(of: root).compactMap { $0 as? CommandBar }.first)
        controller.newTab(nil)
        defer { bar.close(); window.orderOut(nil) }
        let newTab = try #require(session.activeTab)
        #expect(newTab !== oldTab)
        #expect(session.activeSpace.tabs.count == count + 1)
        #expect(newTab.showsStartPage)
        let page = try #require(newTab.contentOverlay as? StartPageView)
        let address = try #require(UITestSupport.descendants(of: root).compactMap { $0 as? AddressField }.first)
        let field = try #require(UITestSupport.textFields(in: address).first { $0.delegate === bar })
        #expect(field.placeholderString == "Search or enter address")
        #expect(bar.visibleResults.isEmpty)
        let editor = try #require(field.currentEditor() as? NSTextView)
        #expect(window.firstResponder === editor)
        #expect(editor.selectedRange() == NSRange(location: 0, length: 0))
        let deadline = ContinuousClock.now + .seconds(60)
        while page.model.bookmarks.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(page.model.history == nil)
        #expect(page.model.bookmarks.map(\.title).contains("Saved page"))
        func type(_ text: String) {
            field.stringValue = text
            editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
            bar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        }

        type("z")
        for _ in 0..<100 {
            if bar.results.contains(where: { $0.kind == .search }) { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(bar.results.map(\.kind) == [.search])

        type("y")
        for _ in 0..<100 {
            if bar.inlineCompletionSuffix != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(editor.string == "y")
        #expect(bar.inlineCompletionSuffix == "outube.com")
        #expect(bar.selectedIndex == 0)
        root.layoutSubtreeIfNeeded()
        let row = try #require(UITestSupport.descendants(of: bar).compactMap { $0 as? CommandRowView }.first)
        #expect(row.convert(row.bounds, to: nil).maxY <= address.convert(address.bounds, to: nil).minY)
        bar.submit()
        #expect(newTab.url == site)
        #expect(session.activeSpace.tabs.count == count + 1)
    }

    @Test("Return with a row selected runs that row and nothing else")
    func returnWithSelectionRunsTheRow() {
        let bar = bar()
        var performed: CommandAction?
        bar.onRun = { performed = $0 }
        bar.open(text: "example.com")
        bar.setResults(results(3))
        bar.moveSelection(by: 1)
        let expected = bar.visibleResults[0].action
        bar.submit()
        #expect(performed == expected)
    }

    @Test("Running a row closes the bar, and closing clears what was typed")
    func runningClosesTheBar() {
        let bar = bar()
        bar.onRun = { _ in }
        bar.open(text: "example.com")
        #expect(bar.isOpen)
        bar.setResults(results(2))
        bar.submit()
        #expect(!bar.isOpen)
        #expect(bar.results.isEmpty)
    }

    @Test("Escape dismisses without running anything")
    func escapeDismisses() {
        let bar = bar()
        var performed: CommandAction?
        bar.onRun = { performed = $0 }
        bar.open(text: "example.com")
        bar.cancelOperation(nil)
        #expect(!bar.isOpen)
        #expect(performed == nil)
    }

    @Test("A click outside the panel dismisses; the bar covers the pane to catch it")
    func clickingOutsideDismisses() {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1_200, height: 800))
        let bar = CommandBar()
        bar.install(in: host)
        host.layoutSubtreeIfNeeded()
        #expect(bar.superview === host)
        #expect(bar.frame.size == host.frame.size)

        bar.open()
        bar.mouseDown(with: leftClick())
        #expect(!bar.isOpen)
    }

    @Test("Clicking a result title opens that result while the first row is selected")
    func clickingResultRunsItsAction() throws {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1_200, height: 800))
        let bar = CommandBar()
        bar.install(in: host)
        var performed: CommandAction?
        bar.onRun = { performed = $0 }
        bar.open(text: "example", websiteOnly: true)
        bar.setResults(results(2))
        host.layoutSubtreeIfNeeded()
        #expect(bar.selectedIndex == 0)
        let expected = bar.visibleResults[1].action
        let row = try #require(UITestSupport.descendants(of: bar).compactMap { $0 as? CommandRowView }.last)
        let title = try #require(UITestSupport.textFields(in: row).first { $0.stringValue == "Page 1" })
        let location = title.convert(NSPoint(x: title.bounds.midX, y: title.bounds.midY), to: nil)
        let target = try #require(bar.hitTest(location))
        #expect(target === row)
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
            ))
            if type == .leftMouseDown {
                target.mouseDown(with: event)
                #expect(bar.isOpen)
                #expect(performed == nil)
            } else {
                target.mouseUp(with: event)
            }
        }
        #expect(performed == expected)
        #expect(!bar.isOpen)
    }

    @Test("Empty text resolves to nothing, so Return on an empty bar is inert")
    func emptyReturnDoesNothing() {
        let bar = bar()
        var ran = false
        bar.onRun = { _ in ran = true }
        bar.open()
        bar.submit()
        #expect(!ran)
        #expect(bar.isOpen)
    }

    @Test("Toggling opens and closes the same bar rather than stacking panels")
    func toggleIsSymmetric() {
        let bar = bar()
        bar.toggle()
        #expect(bar.isOpen)
        bar.toggle()
        #expect(!bar.isOpen)
    }

    @Test("Opening with openInNewTab sets isNewTabMode and closing resets it")
    func openInNewTabMode() {
        let bar = bar()
        bar.open(openInNewTab: true)
        #expect(bar.isNewTabMode)
        bar.close()
        #expect(!bar.isNewTabMode)
    }

    @Test("Tab key on a selected row completes the row value into the query field")
    func tabKeyCompletesSelection() {
        let bar = bar()
        bar.open(text: "ex")
        bar.setResults(results(2))
        bar.select(0)
        let expected = bar.visibleResults[0].subtitle
        let handled = bar.control(
            NSControl(),
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertTab(_:))
        )
        #expect(handled)
        #expect(bar.queryText == expected)
    }
}

@Suite("Command bar sources")
struct CommandSourcesTests {
    private let tab = TabCandidate(id: UUID(), title: "Apple", address: "apple.com", url: URL(string: "https://apple.com/")!, isActive: false)
    private let history = HistoryCandidate(url: URL(string: "https://applenews.example/")!, title: "Apple News", key: "applenews.example", visitCount: 3)
    private let bookmark = BookmarkCandidate(url: URL(string: "https://apple.example/docs")!, title: "Apple Docs", key: "apple.example/docs")
    private let search = SearchCandidate(engineName: "DuckDuckGo", url: URL(string: "https://duckduckgo.com/?q=apple")!)

    @Test("Bookmarks are suggested, and a search row comes last")
    func bookmarksAndSearch() {
        let results = CommandRanker.rank(query: "apple", tabs: [tab], history: [history], bookmarks: [bookmark], search: search)
        #expect(results.contains { $0.kind == .bookmark && $0.title == "Apple Docs" })
        #expect(results.last?.kind == .search)
        #expect(results.last?.title == "Search DuckDuckGo for \u{201c}apple\u{201d}")
    }

    @Test("Each source can be switched off")
    func sourcesGate() {
        var sources = CommandSources()
        sources.openTabs = false
        sources.bookmarks = false
        sources.searchEngine = false
        let results = CommandRanker.rank(query: "apple", tabs: [tab], history: [history], bookmarks: [bookmark], search: search, sources: sources)
        #expect(results.map(\.kind) == [.history])
    }

    @Test("The top hit is the shortest address that starts with the query")
    func topHit() {
        let root = HistoryCandidate(url: URL(string: "https://apple.example/")!, title: "Apple", key: "apple.example", visitCount: 1)
        let deep = HistoryCandidate(url: URL(string: "https://apple.example/a/b")!, title: "Apple deep page with a long title", key: "apple.example/a/b", visitCount: 9)
        let results = CommandRanker.rank(query: "apple.ex", tabs: [], history: [deep, root], bookmarks: [], search: nil)
        #expect(results.first?.subtitle == "apple.example")
        var off = CommandSources()
        off.topHits = false
        let plain = CommandRanker.rank(query: "apple.ex", tabs: [], history: [deep, root], bookmarks: [], search: nil, sources: off)
        let promoted = results.first!.score
        let unpromoted = plain.first { $0.subtitle == "apple.example" }!.score
        #expect(promoted == unpromoted + CommandRanker.topHitBonus)
    }

    @Test("Completion follows a tab's real address and respects the Top Hits setting")
    func tabCompletionUsesAddress() throws {
        let url = try #require(URL(string: "https://www.youtube.com/"))
        let tab = TabCandidate(id: UUID(), title: "YouTube", address: "www.youtube.com/", url: url,
                               isActive: false, spaceName: "Personal")
        let result = CommandRanker.rank(query: "Y", tabs: [tab], history: []).first
        #expect(result?.action == .switchToTab(tab.id))
        #expect(result?.completionAddress == "youtube.com")
        #expect(CommandRanker.rank(query: "www.y", tabs: [tab], history: []).first?.completionAddress == "www.youtube.com")
        var sources = CommandSources()
        sources.topHits = false
        #expect(CommandRanker.rank(query: "y", tabs: [tab], history: [], sources: sources).first?.completionAddress == nil)
    }

    @Test("Spaces are ranked and switch space action is returned")
    func spacesRanking() {
        let spaceID = UUID()
        let space = SpaceCandidate(id: spaceID, name: "Development", isActive: false, tabCount: 5)
        let results = CommandRanker.rank(query: "dev", tabs: [], spaces: [space], history: [])
        #expect(results.contains { $0.kind == .space && $0.title == "Development" && $0.action == .switchToSpace(spaceID) })
        #expect(results.first?.shortcut == "Space")
        #expect(results.first?.subtitle == "Space • 5 tabs")
    }

    @Test("Active space is not offered as somewhere to switch to")
    func activeSpaceIsExcluded() {
        let space = SpaceCandidate(id: UUID(), name: "Work", isActive: true, tabCount: 3)
        let results = CommandRanker.rank(query: "work", tabs: [], spaces: [space], history: [])
        #expect(results.isEmpty)
    }

    @Test("Commands are ranked by title and keywords with shortcut badges")
    func commandsRanking() {
        let cmd = CommandCandidate(
            id: "split-side",
            title: "Split Side by Side",
            subtitle: "Tile two tabs vertically",
            symbolName: "rectangle.split.2x1",
            shortcut: "⌥⌘V",
            keywords: ["split", "dual"]
        )
        let byTitle = CommandRanker.rank(query: "split", tabs: [], commands: [cmd], history: [])
        #expect(byTitle.contains { $0.kind == .command && $0.id == "cmd:split-side" && $0.shortcut == "⌥⌘V" })

        let byKeyword = CommandRanker.rank(query: "dual", tabs: [], commands: [cmd], history: [])
        #expect(byKeyword.contains { $0.kind == .command && $0.id == "cmd:split-side" })
    }

    @Test("All catalog commands have valid SF symbols and non-empty titles")
    @MainActor
    func commandCatalogIntegrity() {
        let all = CommandCatalog.all
        #expect(!all.isEmpty)
        for cmd in all {
            #expect(!cmd.id.isEmpty)
            #expect(!cmd.title.isEmpty)
            #expect(!cmd.symbolName.isEmpty)
            let image = NSImage(systemSymbolName: cmd.symbolName, accessibilityDescription: nil)
            #expect(image != nil)
        }
    }

    @Test("Open tabs display their space name if provided")
    func tabsWithSpaceName() {
        let tabWithSpace = TabCandidate(
            id: UUID(),
            title: "GitHub Pull Requests",
            address: "github.com/pulls",
            url: URL(string: "https://github.com/pulls")!,
            isActive: false,
            spaceName: "Work"
        )
        let results = CommandRanker.rank(query: "github", tabs: [tabWithSpace], history: [])
        #expect(results.first?.subtitle == "Work • github.com/pulls")
        #expect(results.first?.shortcut == "Jump")
    }
}
