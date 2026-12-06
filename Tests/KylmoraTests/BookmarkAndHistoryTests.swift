import AppKit
import Foundation
import Testing
@testable import Kylmora

@Suite("Bookmark Tags, Search, Duplicate Cleanup & History")
struct BookmarkAndHistoryTests {

    private func makeTemporaryDatabase() throws -> (BrowserDatabase, URL) {
        let tempDir = FileManager.default.temporaryDirectory
        let dbURL = tempDir.appendingPathComponent("test-browser-\(UUID().uuidString).sqlite")
        let db = try BrowserDatabase(path: dbURL)
        return (db, dbURL)
    }

    @Test("Removing a history suggestion clears its address variants")
    func removeHistorySuggestion() async throws {
        let (db, file) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: file) }
        let address = try #require(URL(string: "https://www.example.com/login?next=one"))
        let variant = try #require(URL(string: "http://example.com/login?next=one"))
        let neighbour = try #require(URL(string: "https://www.example.com/login?next=two"))
        for url in [address, variant, neighbour] {
            try await db.recordVisit(url: url, title: "Example", key: AddressFormatter.display(url))
        }

        try await db.deleteHistory(for: address)
        #expect(try await db.suggestions(matching: "example").map(\.url) == [neighbour])
        #expect(try await db.searchHistory(query: "Example").map(\.url) == [neighbour])
    }

    @Test("Clearing website history only removes that site's visits")
    func clearWebsiteHistory() async throws {
        let (db, file) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: file) }
        let page = try #require(URL(string: "https://www.example.com/news"))
        let subdomain = try #require(URL(string: "https://shop.example.com:8443/orders"))
        let other = try #require(URL(string: "https://notexample.com/example.com"))
        for url in [page, subdomain, other] {
            try await db.recordVisit(url: url, title: "Article", key: AddressFormatter.display(url))
        }
        try await db.addBookmark(url: page, title: "Saved Article")

        try await db.deleteHistory(forWebsite: "example.com")
        #expect(try await db.recentHistory().map(\.url) == [other])
        #expect(try await db.searchHistory(query: "Article").map(\.url) == [other])
        #expect(try await db.bookmarks().map(\.url) == [page])
    }

    @Test("Bookmark tags can be added, updated, listed, and queried")
    func testBookmarkTags() async throws {
        let (db, dbURL) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: dbURL) }

        let url1 = URL(string: "https://apple.com/swift")!
        let url2 = URL(string: "https://news.ycombinator.com")!

        try await db.addBookmark(url: url1, title: "Swift Programming", folder: "Dev", tags: ["swift", "apple"])
        try await db.addBookmark(url: url2, title: "Hacker News", folder: "", tags: ["news", "tech"])

        let allTags = try await db.allBookmarkTags()
        #expect(allTags.contains("swift"))
        #expect(allTags.contains("apple"))
        #expect(allTags.contains("news"))
        #expect(allTags.contains("tech"))

        // Add tag
        try await db.addBookmarkTag("compiler", to: url1)
        let tagsAfterAdd = try await db.bookmarks().first { $0.url == url1 }?.tags ?? []
        #expect(tagsAfterAdd.contains("compiler"))
        #expect(tagsAfterAdd.contains("swift"))

        // Remove tag
        try await db.removeBookmarkTag("apple", from: url1)
        let tagsAfterRemove = try await db.bookmarks().first { $0.url == url1 }?.tags ?? []
        #expect(!tagsAfterRemove.contains("apple"))
        #expect(tagsAfterRemove.contains("swift"))
    }

    @Test("Bookmarks can be searched by text query and filtered by tag")
    func testSearchBookmarks() async throws {
        let (db, dbURL) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: dbURL) }

        let url1 = URL(string: "https://github.com/apple/swift")!
        let url2 = URL(string: "https://rust-lang.org")!
        let url3 = URL(string: "https://golang.org")!

        try await db.addBookmark(url: url1, title: "Swift Repo", folder: "OpenSource", tags: ["swift", "systems"])
        try await db.addBookmark(url: url2, title: "Rust Language", folder: "OpenSource", tags: ["rust", "systems"])
        try await db.addBookmark(url: url3, title: "Go Language", folder: "Backend", tags: ["go", "web"])

        // Query by title
        let rustResults = try await db.searchBookmarks(query: "Rust")
        #expect(rustResults.count == 1)
        #expect(rustResults.first?.url == url2)

        // Filter by tag
        let systemsResults = try await db.searchBookmarks(query: "", tag: "systems")
        #expect(systemsResults.count == 2)

        // Query within tag
        let swiftInSystems = try await db.searchBookmarks(query: "Swift", tag: "systems")
        #expect(swiftInSystems.count == 1)
        #expect(swiftInSystems.first?.url == url1)

        // Search by folder name
        let folderResults = try await db.searchBookmarks(query: "Backend")
        #expect(folderResults.count == 1)
        #expect(folderResults.first?.url == url3)
    }

    @Test("Duplicate bookmarks are detected across trailing slashes, schemes, and tracking query params")
    func testCanonicalURLAndDuplicateDetection() async throws {
        let urlA = URL(string: "https://example.com/article")!
        let urlB = URL(string: "https://example.com/article/?utm_source=twitter&utm_medium=social")!
        let urlC = URL(string: "http://example.com/article")!

        let keyA = BrowserDatabase.canonicalBookmarkKey(for: urlA)
        let keyB = BrowserDatabase.canonicalBookmarkKey(for: urlB)
        let keyC = BrowserDatabase.canonicalBookmarkKey(for: urlC)

        #expect(keyA == "https://example.com/article")
        #expect(keyB == "https://example.com/article")
        #expect(keyC == "http://example.com/article")
    }

    @Test("cleanupDuplicateBookmarks consolidates duplicates and merges tags")
    func testDuplicateCleanup() async throws {
        let (db, dbURL) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: dbURL) }

        let url1 = URL(string: "https://kylmora.org/docs")!
        let url2 = URL(string: "https://kylmora.org/docs/?utm_source=newsletter")!

        try await db.addBookmark(url: url1, title: "Kylmora Docs", folder: "Browsers", tags: ["browser"])
        try await db.addBookmark(url: url2, title: "Kylmora Documentation", folder: "", tags: ["docs", "mac"])

        let duplicates = try await db.findDuplicateBookmarks()
        #expect(duplicates.count == 1)
        #expect(duplicates[0].count == 2)

        let removedCount = try await db.cleanupDuplicateBookmarks()
        #expect(removedCount == 1)

        let remaining = try await db.bookmarks()
        #expect(remaining.count == 1)
        let keeper = remaining[0]
        #expect(keeper.folder == "Browsers")
        #expect(keeper.tags.contains("browser"))
        #expect(keeper.tags.contains("docs"))
        #expect(keeper.tags.contains("mac"))

        // Re-running cleanup finds nothing
        let removedAgain = try await db.cleanupDuplicateBookmarks()
        #expect(removedAgain == 0)
    }

    @Test("History search matches page titles and addresses")
    func searchHistory() async throws {
        let (db, dbURL) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: dbURL) }

        let physics = URL(string: "https://example.com/physics")!
        let biology = URL(string: "https://example.com/biology")!
        try await db.recordVisit(url: physics, title: "Quantum Mechanics", key: physics.absoluteString)
        try await db.recordVisit(url: biology, title: "Cellular Mitosis", key: biology.absoluteString)

        #expect(try await db.searchHistory(query: "quantum").map(\.url) == [physics])
        #expect(try await db.searchHistory(query: "/biology").map(\.url) == [biology])
        #expect(try await db.searchHistory(query: "%").isEmpty)

        try await db.clearHistory()
        #expect(try await db.searchHistory(query: "quantum").isEmpty)
    }

    @Test("Bookmark and History commands open the correct mode before their menus are displayed")
    @MainActor
    func bookmarkManagerMenu() async throws {
        let (database, path) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: path) }
        let store = SessionStore(fileURL: path.appendingPathExtension("json"))
        let defaults = try #require(UserDefaults(suiteName: "kit.history.\(UUID().uuidString)"))
        let session = BrowserSession(database: database, sessionStore: store, settings: Settings(defaults: defaults))
        let firstURL = try #require(URL(string: "https://history.example/first"))
        let secondURL = try #require(URL(string: "https://history.example/second"))
        try await database.recordVisit(url: firstURL, title: "First Visit", key: firstURL.absoluteString)
        try await database.recordVisit(url: secondURL, title: "Second Visit", key: secondURL.absoluteString)
        let browser = BrowserWindowController(session: session)
        let bookmarks = StoredItemsMenu(kind: .bookmarks, session: session)
        let history = StoredItemsMenu(kind: .history, session: session)
        let tabs = WindowListMenu(kind: .tabs, session: session)
        let pinnedSites = WindowListMenu(kind: .pinnedSites, session: session)
        let menu = MainMenu.build(bookmarks: bookmarks, history: history, tabs: tabs, pinnedSites: pinnedSites)
        let submenu = try #require(menu.item(withTitle: "Bookmarks")?.submenu)
        let item = try #require(submenu.items.first { $0.action == #selector(BrowserWindowController.openBookmarkManager(_:)) })
        let shortcut = try #require(ShortcutManager.shared.effectiveShortcut(for: "search-bookmarks"))
        #expect(item.keyEquivalent == shortcut.key)
        #expect(item.keyEquivalentModifierMask == shortcut.modifiers)

        let existing = Set(NSApplication.shared.windows)
        #expect(NSApplication.shared.sendAction(try #require(item.action), to: browser, from: item))
        let window = try #require(NSApplication.shared.windows.first {
            !existing.contains($0) && $0.windowController is BookmarkManagerWindowController
        })
        defer { window.close() }
        let manager = try #require(window.contentViewController as? BookmarkManagerViewController)
        #expect(window.isVisible)
        #expect(manager.currentMode == .bookmarks)

        func descendants(of view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        let controls = descendants(of: manager.view)
        let search = try #require(controls.compactMap { $0 as? NSSearchField }.first)
        let table = try #require(controls.compactMap { $0 as? NSTableView }.first)
        func expectRows(_ count: Int) async throws {
            for _ in 0..<100 where table.numberOfRows != count {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(table.numberOfRows == count)
        }

        let historyMenu = try #require(menu.item(withTitle: "History")?.submenu)
        let historyItem = try #require(historyMenu.items.first { $0.action == #selector(BrowserWindowController.openHistorySearch(_:)) })
        let historyShortcut = try #require(ShortcutManager.shared.definition(for: "search-history"))
        #expect(historyShortcut.defaultKey == "y")
        #expect(historyShortcut.defaultModifiers == .command)
        #expect(historyItem.keyEquivalent == "y")
        #expect(historyItem.keyEquivalentModifierMask == .command)
        search.stringValue = "Bookmark filter"
        #expect(NSApplication.shared.sendAction(try #require(historyItem.action), to: browser, from: historyItem))
        #expect(window.isVisible)
        #expect(manager.currentMode == .history)
        #expect(search.stringValue.isEmpty)
        try await expectRows(2)
        #expect(table.rowHeight == 24)
        let historyCell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let labels = descendants(of: historyCell).compactMap { $0 as? NSTextField }
        #expect(labels.count == 1)
        #expect(labels.first?.maximumNumberOfLines == 1)
        #expect(labels.first?.lineBreakMode == .byTruncatingTail)
        #expect([firstURL.absoluteString, secondURL.absoluteString].contains(historyCell.toolTip ?? ""))

        search.stringValue = "First Visit"
        #expect(search.sendAction(search.action, to: search.target))
        try await expectRows(1)
        search.stringValue = ""
        #expect(search.sendAction(search.action, to: search.target))
        try await expectRows(2)

        window.close()
        browser.openBookmarkManager(nil)
        #expect(window.isVisible)
        #expect(manager.currentMode == .bookmarks)
        #expect(table.rowHeight == 68)
    }

    @Test("The bookmark manager keeps the delete button in view and removes the selected row with Delete")
    @MainActor
    func bookmarkManagerDelete() async throws {
        let (database, path) = try makeTemporaryDatabase()
        defer { try? FileManager.default.removeItem(at: path) }
        let defaults = UserDefaults(suiteName: "kit.bookmarks.\(UUID().uuidString)")!
        let store = SessionStore(fileURL: path.appendingPathExtension("json"))
        let session = BrowserSession(database: database, sessionStore: store, settings: Settings(defaults: defaults))
        let url = URL(string: "https://delete.example")!
        try await session.saveBookmark(url: url, title: String(repeating: "Long title ", count: 30), folder: "")
        let manager = BookmarkManagerWindowController(session: session)
        manager.present(.bookmarks)
        let window = try #require(manager.window)
        defer { window.close() }

        func descendants(of view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }

        window.setContentSize(window.contentMinSize)
        let root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
        let table = try #require(descendants(of: root).compactMap { $0 as? NSTableView }.first)
        let cell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        cell.layoutSubtreeIfNeeded()
        let trash = try #require(descendants(of: cell).first { $0.accessibilityLabel() == "Delete Bookmark" })
        let buttonRect = trash.convert(trash.bounds, to: table)
        #expect(buttonRect.width >= 24)
        #expect(table.visibleRect.contains(buttonRect),
                "Column: \(table.tableColumns.first?.width ?? 0), cell: \(cell.frame), clip: \(String(describing: table.enclosingScrollView?.contentView.bounds))")

        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        #expect(window.makeFirstResponder(table))
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{7f}",
            charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51
        ))
        table.keyDown(with: event)
        for _ in 0..<50 where !session.bookmarks.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(session.bookmarks.isEmpty)
        #expect(try await database.bookmarks().isEmpty)
    }

    @Test("Escape closes the bookmark manager while its search field is focused")
    @MainActor
    func bookmarkManagerEscape() throws {
        let controller = BookmarkManagerWindowController(session: TestSession.make().0)
        let window = try #require(controller.window)
        defer { window.close() }

        for mode: BookmarkManagerViewController.Mode in [.bookmarks, .history] {
            controller.present(mode)
            #expect(window.isVisible)
            let editor = try #require(window.firstResponder as? NSTextView)
            editor.insertText("test query", replacementRange: editor.selectedRange())

            let escape = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
            ))
            window.sendEvent(escape)
            #expect(!window.isVisible)
        }
    }

    @Test("CommandCatalog and ShortcutManager include bookmarks & history search commands")
    @MainActor
    func testCommandsAndShortcuts() {
        let catalog = CommandCatalog.all

        #expect(catalog.contains { $0.id == "search-bookmarks" })
        #expect(catalog.contains { $0.id == "cleanup-duplicate-bookmarks" })
        #expect(catalog.contains { $0.id == "search-history" })

        let sm = ShortcutManager()
        #expect(sm.definition(for: "search-bookmarks") != nil)
        #expect(sm.definition(for: "search-history") != nil)
    }
}
