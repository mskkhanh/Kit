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
        let view = WebsiteBlockedView()
        let stack = try #require(view.subviews.compactMap { $0 as? NSStackView }.first)
        let labels = stack.arrangedSubviews.compactMap { $0 as? NSTextField }
        let label = try #require(labels.first)
        let date = try #require(labels.last)
        view.frame.size = NSSize(width: 1_200, height: 650)
        view.layoutSubtreeIfNeeded()
        #expect(label.font == .monospacedDigitSystemFont(ofSize: 100, weight: .ultraLight))
        #expect(date.font?.pointSize == 22)
        let timeTop = view.convert(NSPoint(x: 0, y: label.bounds.midY), from: label)
        let dateTop = view.convert(NSPoint(x: 0, y: date.bounds.midY), from: date)
        #expect(dateTop.y < timeTop.y)

        view.frame.size = NSSize(width: 220, height: 110)
        view.layoutSubtreeIfNeeded()
        #expect(label.font?.pointSize ?? 100 < 100)
        #expect(stack.fittingSize.width <= view.bounds.width)
        #expect(stack.fittingSize.height <= view.bounds.height)
    }

    @Test("The clock shows local 24-hour time and a zero-padded day and month")
    func clockText() throws {
        let instant = try #require(ISO8601DateFormatter().date(from: "2026-03-02T17:03:00Z"))
        let offset = try #require(TimeZone(secondsFromGMT: 7 * 3600))
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        #expect(WebsiteBlockedView.clockText(at: instant, timeZone: utc).time == "17:03")
        let local = WebsiteBlockedView.clockText(at: instant, timeZone: offset)
        #expect(local.time == "00:03")
        #expect(local.date == "03/03")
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

    @Test("Blocked visits issue no HTTP request and render only the native clock")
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
        #expect(UITestSupport.textFields(in: clock).map(\.stringValue) == [clockText.time, clockText.date])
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

    @Test("Page menu toggles the live pane and the New Tab prompt shows the lock")
    func menuAndNewTabPrompt() async throws {
        let server = try WebsiteBlockTestServer()
        defer { server.stop() }
        let port = try await server.port()
        let url = URL(string: "http://localhost:\(port)/page")!
        let blocks = WebsiteBlocks.shared
        try #require(!blocks.contains(url))
        defer { if blocks.contains(url) { blocks.toggle(url) } }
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
        #expect(NSApp.sendAction(try #require(block.action), to: block.target, from: block))
        #expect(tab.isWebsiteBlocked)
        #expect(tab.currentWebView == nil)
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
        let unlock = try #require(controller.makePageMenu()?.items.first { $0.title == "Unblock This Website" })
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
