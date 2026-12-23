import AppKit
import Network
import Testing
import WebKit
@testable import Kylmora

@Suite("Website blocking", .serialized)
@MainActor
struct WebsiteBlocksTests {
    @Test("The clock uses ultra-light 100-point digits and fits a narrow pane")
    func clockFitsPane() throws {
        let suite = "kit.website-block-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let blocks = WebsiteBlocks(defaults: defaults)
        blocks.setNote("Take a breath.\n\nCome back to the next task.")
        let view = WebsiteBlockedView(websiteBlocks: blocks)
        let labels = view.subviews.compactMap { $0 as? NSTextField }
        #expect(labels.count == 1)
        let label = try #require(labels.first)
        view.frame.size = NSSize(width: 1_200, height: 650)
        view.layoutSubtreeIfNeeded()
        #expect(label.font == .monospacedDigitSystemFont(ofSize: 100, weight: .ultraLight))
        let clockCenter = view.convert(NSPoint(x: 0, y: label.bounds.midY), from: label)
        #expect(abs(clockCenter.y - (view.bounds.height * 2 / 3)) < 1)
        let note = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
        #expect(label.frame.minY - note.frame.maxY >= 40)
        let editor = try #require(note.documentView as? NSTextView)
        #expect(abs(editor.frame.width - note.contentSize.width) < 1)
        let calendar = try #require(view.subviews.compactMap { $0 as? WebsiteBlockCalendarView }.first)
        #expect(!calendar.isHidden)
        #expect(calendar.isCompact)
        #expect(calendar.frame.minY - label.frame.maxY >= 10)

        view.frame.size.height = 820
        view.layoutSubtreeIfNeeded()
        #expect(!calendar.isCompact)
        #expect(calendar.frame.maxY <= view.bounds.maxY - 8)

        view.frame.size = NSSize(width: 220, height: 110)
        view.layoutSubtreeIfNeeded()
        #expect(label.font?.pointSize ?? 100 < 100)
        #expect(label.fittingSize.width <= view.bounds.width)
        #expect(label.fittingSize.height <= view.bounds.height)
        #expect(note.frame.height >= 31)
        #expect(abs(editor.frame.width - note.contentSize.width) < 1)
        #expect(calendar.isHidden)
    }

    @Test("The blocked page calendar aligns the month and highlights today in both layouts")
    func calendarShowsToday() throws {
        let view = WebsiteBlockCalendarView(frame: .zero)
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = .gmt
        calendar.firstWeekday = 2
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 13)))
        view.show(now, using: calendar)

        let grid = try #require(UITestSupport.descendants(of: view).compactMap { $0 as? NSGridView }.first)
        let first = try #require(grid.cell(atColumnIndex: 1, rowIndex: 1).contentView as? NSTextField)
        let today = try #require(grid.cell(atColumnIndex: 6, rowIndex: 2).contentView as? NSTextField)
        #expect(first.stringValue == "1")
        #expect(today.stringValue == "13")
        #expect(today.layer?.backgroundColor != nil)
        #expect(!grid.row(at: 5).isHidden)
        #expect(grid.row(at: 6).isHidden)

        view.isCompact = true
        #expect(!grid.row(at: 2).isHidden)
        #expect(grid.row(at: 1).isHidden)
        #expect(grid.row(at: 3).isHidden)

        let next = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        view.show(next, using: calendar)
        #expect(grid.row(at: 2).isHidden)
        #expect(!grid.row(at: 3).isHidden)
        #expect(today.layer?.backgroundColor == nil)
    }

    @Test("The clock shows only the local 24-hour time")
    func clockText() throws {
        let instant = try #require(ISO8601DateFormatter().date(from: "2026-03-02T17:03:00Z"))
        let offset = try #require(TimeZone(secondsFromGMT: 7 * 3600))
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        #expect(WebsiteBlockedView.clockText(at: instant, timeZone: utc) == "17:03")
        #expect(WebsiteBlockedView.clockText(at: instant, timeZone: offset) == "00:03")
    }

    @Test("Existing notes migrate once and the shared note persists after editing or clearing")
    func migratesSharedNote() throws {
        let suite = "kit.website-block-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = "Mở trang này để làm gì?\nQuay lại việc đang làm."
        let second = "Đọc một trang sách."
        defaults.set(["a.test": first, "b.test": second, "c.test": first, "d.test": " \n"],
                     forKey: "blockedWebsiteNotes")
        let blocks = WebsiteBlocks(defaults: defaults)
        #expect(blocks.note == first + "\n\n" + second)
        blocks.setNote(second)
        let reopened = WebsiteBlocks(defaults: defaults)
        #expect(reopened.note == second)
        reopened.setNote(" \n")
        #expect(WebsiteBlocks(defaults: defaults).note.isEmpty)
    }

    @Test("Editing the shared note updates open and future blocked tabs even on a different website")
    func editsBlockedNote() throws {
        let suite = "kit.website-block-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let blocks = WebsiteBlocks(defaults: defaults)
        let firstURL = URL(string: "https://example.test/")!
        let secondURL = URL(string: "https://another.test/")!
        blocks.block(firstURL)
        blocks.block(secondURL)
        blocks.setNote("Một việc thôi.")
        let firstTab = Tab(url: firstURL, identity: .makeEphemeral(), websiteBlocks: blocks)
        let secondTab = Tab(url: secondURL, identity: .makeEphemeral(), websiteBlocks: blocks)
        let view = try #require(firstTab.contentOverlay as? WebsiteBlockedView)
        let secondView = try #require(secondTab.contentOverlay as? WebsiteBlockedView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 460),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = view
        defer { window.orderOut(nil) }
        let editor = try #require(UITestSupport.descendants(of: view).compactMap { $0 as? NSTextView }.first)
        let secondEditor = try #require(UITestSupport.descendants(of: secondView).compactMap { $0 as? NSTextView }.first)
        #expect(editor.string == "Một việc thôi.")
        #expect(secondEditor.string == editor.string)
        let gesture = try #require(view.gestureRecognizers.compactMap { $0 as? NSClickGestureRecognizer }.first)
        let action = try #require(gesture.action)
        #expect(gesture.numberOfClicksRequired == 2)
        #expect(!editor.isEditable)
        _ = view.perform(action, with: gesture)
        #expect(editor.isEditable)
        editor.string = "Đọc một trang sách."
        view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        #expect(blocks.note == "Đọc một trang sách.")
        #expect(secondEditor.string == blocks.note)
        #expect(view.textView(editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(!editor.isEditable)
        #expect(!editor.isHiddenOrHasHiddenAncestor)

        let futureTab = Tab(url: secondURL.appending(path: "feed"), identity: .makeEphemeral(), websiteBlocks: blocks)
        let futureView = try #require(futureTab.contentOverlay as? WebsiteBlockedView)
        let futureEditor = try #require(UITestSupport.descendants(of: futureView).compactMap { $0 as? NSTextView }.first)
        #expect(futureEditor.string == blocks.note)
        blocks.setNote("")
        #expect(editor.string.isEmpty && editor.isHiddenOrHasHiddenAncestor)
        #expect(secondEditor.string.isEmpty && secondEditor.isHiddenOrHasHiddenAncestor)
    }

    @Test("A block is saved, includes subdomains, and can be removed on a subdomain")
    func persistsAcrossLaunches() throws {
        let suite = "kit.website-block-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let www = URL(string: "https://www.Example.test./browse")!
        let subdomain = URL(string: "https://m.example.test/")!
        let blocks = WebsiteBlocks(defaults: defaults)

        blocks.toggle(www)
        let reopened = WebsiteBlocks(defaults: defaults)
        #expect(reopened.hosts == ["example.test"])
        #expect(reopened.contains(subdomain))
        #expect(!reopened.contains(URL(string: "https://notexample.test")!))
        #expect(!reopened.contains(URL(string: "https://example.test.other.test")!))
        #expect(!reopened.contains(URL(string: "file://example.test/file")!))

        reopened.toggle(subdomain)
        #expect(!WebsiteBlocks(defaults: defaults).contains(www))
    }

    @Test("The address prompt marks open tabs, history, bookmarks and sites without a visit")
    func suggestionsCarryLocks() throws {
        let url = URL(string: "https://www.example.test/")!
        let tab = TabCandidate(id: UUID(), title: "Example", address: "www.example.test", url: url, isActive: false)
        let history = HistoryCandidate(url: URL(string: "https://example.test/history")!,
                                       title: "Example history", key: "example.test/history", visitCount: 3)
        let bookmark = BookmarkCandidate(url: URL(string: "https://m.example.test/favourite")!,
                                         title: "Example favourite", key: "m.example.test/favourite")
        let results = CommandRanker.rank(
            query: "example", tabs: [tab], history: [history], bookmarks: [bookmark],
            sources: CommandSources(commands: false), blockedWebsiteHosts: ["example.test"]
        )
        #expect(results.count == 3)
        #expect(results.allSatisfy { $0.symbolName == "lock.fill" })
        #expect(results.contains { $0.action == .switchToTab(tab.id) })

        let fresh = CommandRanker.rank(query: "exa", tabs: [], history: [], blockedWebsiteHosts: ["example.test"])
        let row = try #require(fresh.first)
        #expect(row.kind == .blockedWebsite)
        #expect(row.symbolName == "lock.fill")
        #expect(row.completionAddress == "example.test")
        #expect(row.action == .openURL(URL(string: "https://example.test/")!))
    }

    @Test("Timed rules persist and share one deadline across visits to a host")
    func countdownRules() async throws {
        let suite = "kit.website-block-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = URL(string: "https://www.example.test/home")!
        let otherPage = URL(string: "https://example.test/feed")!
        let unrelated = URL(string: "https://elsewhere.test/")!
        let now = Date.now
        let blocks = WebsiteBlocks(defaults: defaults)
        blocks.setDelay(.ten, for: url)

        let reopened = WebsiteBlocks(defaults: defaults)
        #expect(reopened.delay(for: otherPage) == .ten)
        #expect(reopened.startCountdown(for: unrelated, at: now) == nil)
        let deadline = try #require(reopened.startCountdown(for: url, at: now))
        #expect(deadline == now.addingTimeInterval(600))
        #expect(reopened.startCountdown(for: otherPage, at: now.addingTimeInterval(120)) == deadline)
        reopened.expireCountdowns(at: deadline.addingTimeInterval(-1))
        #expect(!reopened.contains(url))
        reopened.expireCountdowns(at: deadline)
        #expect(reopened.contains(otherPage))
        #expect(reopened.startCountdown(for: url, at: deadline) == nil)
        #expect(WebsiteBlocks(defaults: defaults).contains(url))

        reopened.toggle(url)
        #expect(reopened.startCountdown(for: url, at: deadline) == deadline.addingTimeInterval(600))
        reopened.setDelay(nil, for: url)
        reopened.expireCountdowns(at: deadline.addingTimeInterval(900))
        #expect(!reopened.contains(url))
        #expect(WebsiteBlocks(defaults: defaults).delay(for: url) == nil)

        reopened.setDelay(.three, for: url)
        let almostElapsed = Date.now.addingTimeInterval(0.25 - WebsiteBlocks.Delay.three.seconds)
        _ = reopened.startCountdown(for: url, at: almostElapsed)
        for _ in 0..<75 where !reopened.contains(url) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(reopened.contains(url))
    }

    @Test("Blocked visits issue no HTTP request and render the native blocked page")
    func blocksBeforeLoading() async throws {
        let suite = "kit.website-block-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let blocks = WebsiteBlocks(defaults: defaults)
        let server = try WebsiteBlockTestServer()
        defer { server.stop() }
        let port = try await server.port()
        let blocked = URL(string: "http://localhost:\(port)/blocked")!
        let source = URL(string: "http://127.0.0.1:\(port)/link")!
        let redirect = URL(string: "http://127.0.0.1:\(port)/redirect")!
        blocks.toggle(blocked)

        let tab = Tab(url: blocked, identity: .makeEphemeral(), websiteBlocks: blocks)
        let clock = try #require(tab.contentOverlay as? WebsiteBlockedView)
        let container = WebContainerView()
        container.show(tab.webViewForPresentation(), document: clock, failure: nil, url: blocked, onRetry: nil)
        #expect(container.visibleContent === clock)
        #expect(clock.layer?.backgroundColor == NSColor.black.cgColor)
        let clockText = WebsiteBlockedView.clockText(at: .now)
        #expect(clock.subviews.compactMap { ($0 as? NSTextField)?.stringValue } == [clockText])
        let restored = Tab(restoring: tab.snapshot(), identity: tab.identity, websiteBlocks: blocks)
        #expect(restored.webViewForPresentation() == nil)
        tab.reload()
        #expect(server.requests.isEmpty)

        tab.load(source)
        let webView = try #require(tab.webViewForPresentation())
        try await wait("load source", tab: tab, server: server) {
            !webView.isLoading && webView.url == source && tab.hasCommittedWebPage
        }
        _ = try await webView.evaluateJavaScript("document.querySelector('a').click()")
        try await wait("block link", tab: tab, server: server) { tab.isWebsiteBlocked }
        #expect(tab.displayURL == blocked)
        #expect(tab.currentWebView == nil)

        tab.load(redirect)
        _ = try #require(tab.webViewForPresentation())
        try await wait("block redirect", tab: tab, server: server) { tab.isWebsiteBlocked }
        #expect(tab.displayURL == blocked)
        #expect(tab.currentWebView == nil)
        #expect(server.requests == ["/link", "/redirect"])

        blocks.toggle(blocked)
        #expect(tab.contentOverlay == nil)
        let opened = try #require(tab.webViewForPresentation())
        try await wait("load after unlocking", tab: tab, server: server) {
            !opened.isLoading && opened.url == blocked && tab.hasCommittedWebPage
        }
        #expect(server.requests == ["/link", "/redirect", "/blocked"])

        blocks.toggle(blocked)
        #expect(tab.currentWebView == nil)
        #expect(tab.contentOverlay is WebsiteBlockedView)
        #expect(restored.currentWebView == nil)
    }

    @Test("A posting tab passes the block alone, until its time is up or it is reopened")
    func postingPass() async throws {
        let suite = "kit.website-block-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let blocks = WebsiteBlocks(defaults: defaults)
        let server = try WebsiteBlockTestServer()
        defer { server.stop() }
        let port = try await server.port()
        let page = URL(string: "http://localhost:\(port)/post")!
        let other = URL(string: "https://elsewhere.test/")!
        blocks.block(page)
        blocks.block(other)

        let tab = Tab(url: page, identity: .makeEphemeral(), websiteBlocks: blocks)
        #expect(tab.isWebsiteBlocked)
        tab.grantPostingPass(for: 60, hosts: ["localhost"])
        #expect(!tab.isWebsiteBlocked && tab.contentOverlay == nil)
        #expect(!tab.hasPostingPass(for: other))
        let webView = try #require(tab.webViewForPresentation())
        try await wait("load the posting page", tab: tab, server: server) {
            tab.hasCommittedWebPage && !webView.isLoading
        }
        #expect(server.requests == ["/post"])

        // The list is untouched, so every other tab stays blocked.
        #expect(WebsiteBlocks(defaults: defaults).hosts == ["localhost", "elsewhere.test"])
        #expect(Tab(url: page, identity: .makeEphemeral(), websiteBlocks: blocks).isWebsiteBlocked)
        #expect(Tab(restoring: tab.snapshot(), identity: tab.identity, websiteBlocks: blocks).isWebsiteBlocked)

        // Changing the list does not reload the post being written.
        blocks.toggle(other)
        blocks.toggle(page)
        blocks.toggle(page)
        #expect(tab.currentWebView === webView)
        #expect(server.requests == ["/post"])

        tab.grantPostingPass(for: 0.2, hosts: ["localhost"])
        try await wait("end the pass", tab: tab, server: server) { tab.currentWebView == nil }
        #expect(tab.contentOverlay is WebsiteBlockedView)
        #expect(WebsiteBlocks(defaults: defaults).hosts == ["localhost"])

        tab.grantPostingPass(hosts: ["localhost"])
        tab.discard()
        #expect(tab.isWebsiteBlocked)
    }

    @Test("The page menu starts a countdown and the elapsed timer locks the live pane")
    func menuAndNewTabPrompt() async throws {
        let server = try WebsiteBlockTestServer()
        defer { server.stop() }
        let port = try await server.port()
        let url = URL(string: "http://localhost:\(port)/page")!
        let blocks = WebsiteBlocks.shared
        try #require(!blocks.contains(url))
        let priorDelay = blocks.delay(for: url)
        defer {
            blocks.setDelay(nil, for: url)
            if blocks.contains(url) { blocks.toggle(url) }
            blocks.setDelay(priorDelay, for: url)
        }
        let (session, _) = TestSession.make()
        let tab = session.newTab(url: url)
        let controller = BrowserWindowController(session: session)
        let root = try #require(controller.window?.contentView)
        let bar = try #require(UITestSupport.descendants(of: root).compactMap { $0 as? CommandBar }.first)
        defer { bar.close(); controller.window?.orderOut(nil) }
        try await wait("load page", tab: tab, server: server) { tab.hasCommittedWebPage && !tab.isLoading }

        let menu = try #require(controller.makePageMenu())
        let block = try #require(menu.items.first { $0.title == "Block This Website" })
        let readerMode = try #require(menu.items.firstIndex { $0.title == "Reader Mode" })
        #expect(menu.items[readerMode + 1] === block)
        let blockMenu = try #require(block.submenu)
        #expect(blockMenu.items.filter { !$0.isSeparatorItem }.map(\.title) == [
            "Block Now", "3 min", "5 min", "10 min", "15 min", "Off",
        ])
        let timed = try #require(blockMenu.item(withTitle: "10 min"))
        #expect(NSApp.sendAction(try #require(timed.action), to: timed.target, from: timed))
        #expect(blocks.delay(for: url) == .ten)
        let countdown = try #require(UITestSupport.textFields(in: root).first {
            $0.accessibilityLabel() == "Website block countdown"
        })
        #expect(!countdown.isHidden)
        #expect(countdown.stringValue == "10:00")
        #expect(!tab.isWebsiteBlocked)
        let deadline = try #require(blocks.startCountdown(for: url))
        blocks.expireCountdowns(at: deadline)
        #expect(tab.isWebsiteBlocked)
        #expect(tab.currentWebView == nil)
        #expect(countdown.isHidden)
        let pane = try #require(UITestSupport.descendants(of: root).compactMap { $0 as? WebContainerView }.first)
        #expect(pane.visibleContent is WebsiteBlockedView)

        controller.newTab(nil)
        let field = try #require(UITestSupport.textFields(in: root).first { $0.delegate === bar })
        let editor = try #require(field.currentEditor() as? NSTextView)
        field.stringValue = "localh"
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        bar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        try await wait("show lock in address prompt", tab: tab, server: server) {
            bar.results.contains { $0.kind == .blockedWebsite && $0.symbolName == "lock.fill" }
        }
        #expect(!bar.results.contains { $0.kind == .command })
        bar.close()

        session.selectTab(tab)
        let unlock = try #require(
            controller.makePageMenu()?.item(withTitle: "Block This Website")?.submenu?.item(withTitle: "Unblock This Website")
        )
        #expect(NSApp.sendAction(try #require(unlock.action), to: unlock.target, from: unlock))
        try await wait("reload unblocked page", tab: tab, server: server) {
            !tab.isWebsiteBlocked && tab.hasCommittedWebPage && !tab.isLoading
        }
        #expect(pane.visibleContent === tab.currentWebView)
    }

    private func wait(_ step: String, tab: Tab, server: WebsiteBlockTestServer, until condition: () -> Bool) async throws {
        for _ in 0..<150 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition(), "\(step): \(tab.displayURL), \(server.requests), \(String(describing: tab.failure))")
    }
}

/// Counts the requests that actually reach the destination, including after a redirect.
@MainActor
private final class WebsiteBlockTestServer {
    private let listener: NWListener
    private(set) var requests: [String] = []

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            MainActor.assumeIsolated { self?.receive(connection) }
        }
        listener.start(queue: .main)
    }

    func port() async throws -> UInt16 {
        for _ in 0..<100 where (listener.port?.rawValue ?? 0) == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        let number = listener.port?.rawValue ?? 0
        try #require(number > 0)
        return number
    }

    func stop() { listener.cancel() }

    private func receive(_ connection: NWConnection, buffered: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, finished, _ in
            MainActor.assumeIsolated {
                guard let self, let data else { connection.cancel(); return }
                let request = buffered + data
                let text = String(decoding: request, as: UTF8.self)
                if text.contains("\r\n\r\n") {
                    self.respond(to: text, on: connection)
                } else if !finished, request.count < 16_384 {
                    self.receive(connection, buffered: request)
                } else {
                    connection.cancel()
                }
            }
        }
    }

    private func respond(to request: String, on connection: NWConnection) {
        let path = request.split(separator: " ", maxSplits: 2).dropFirst().first.map(String.init) ?? ""
        requests.append(path)
        let target = "http://localhost:\(listener.port?.rawValue ?? 0)/blocked"
        let body = path == "/link" ? "<a href=\"\(target)\">Open blocked site</a>" : "<p>Page loaded</p>"
        let status = path == "/redirect" ? "302 Found\r\nLocation: \(target)" : "200 OK"
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
