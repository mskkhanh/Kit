import AppKit
import Testing
import WebKit
@testable import Kylmora

@Suite("YouTube Theater mode")
@MainActor
struct YouTubeTheaterModeTests {
    @Test("Only plain horizontal arrows returned by the Theater player are handled silently")
    func seekArrowFallback() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let pane = WebContainerView()
        window.contentView = pane
        let webView = WKWebView()
        pane.show(webView, failure: nil, url: nil, onRetry: nil)
        let next = KeyRecorder()
        pane.nextResponder = next
        try #require(window.makeFirstResponder(webView))

        func send(_ key: NSEvent.SpecialKey, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
            let characters = String(key.unicodeScalar)
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers.union([.function, .numericPad]),
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ))
            pane.keyDown(with: event)
        }

        pane.isYouTubeTheaterMode = true
        try send(.leftArrow, code: 123)
        try send(.rightArrow, code: 124)
        #expect(next.keys.isEmpty)

        try send(.rightArrow, code: 124, modifiers: .option)
        try send(.upArrow, code: 126)
        try #require(window.makeFirstResponder(nil))
        try send(.leftArrow, code: 123)
        try #require(window.makeFirstResponder(webView))
        pane.isYouTubeTheaterMode = false
        try send(.rightArrow, code: 124)
        #expect(next.keys == [124, 126, 123, 124])
    }

    private final class KeyRecorder: NSResponder {
        var keys: [UInt16] = []
        override func keyDown(with event: NSEvent) { keys.append(event.keyCode) }
    }

    @Test("Native Theater mode fills the Kit window and restores the surrounding interface on exit")
    func videoFillsWindow() async throws {
        let policy = SitePolicy()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        policy.attach(configuration.userContentController)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=theater"))
        let (session, _) = TestSession.make()
        let tab = session.adoptLoadedTab(webView, url: url, after: session.activeTab)
        policy.tabResolver = { [weak tab] view in tab?.currentWebView === view ? tab : nil }
        let controller = BrowserWindowController(session: session)
        let window = try #require(controller.window)
        defer { window.orderOut(nil) }
        let container = try #require(window.contentView as? ContentContainerView)
        container.showsBookmarksBar = true
        webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html><body style="background: white">
            <div id="masthead">Search</div>
            <ytd-watch-flexy>
                <div style="transform: translateX(80px); contain: paint">
                    <div id="movie_player" style="width: 320px; height: 180px;">
                        <div class="html5-video-container"><video class="html5-main-video"></video></div>
                        <button class="ytp-size-button" onclick="this.closest('ytd-watch-flexy').toggleAttribute('theater')">Theater</button>
                    </div>
                </div>
                <div id="related">Suggestions</div>
                <div id="below">Description</div>
            </ytd-watch-flexy></body>
            """)

        for _ in 0..<100 {
            if (try? await webView.evaluateJavaScript("!!document.getElementById('kylmora-youtube-theater-style')") as? Bool) == true {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        let windowFrame = window.frame
        _ = try await webView.evaluateJavaScript("document.querySelector('.ytp-size-button').click(); 0")
        for _ in 0..<100 where !tab.isYouTubeTheaterMode { try await Task.sleep(for: .milliseconds(20)) }
        #expect(tab.isYouTubeTheaterMode)
        #expect(container.topBar.isHidden)
        #expect(container.bookmarksBar.isHidden)
        #expect(window.frame == windowFrame)
        let checks = try await webView.evaluateJavaScript("""
            (() => {
                const player = document.getElementById('movie_player');
                const rect = player.getBoundingClientRect();
                return rect.x === 0 && rect.y === 0 && rect.width === innerWidth && rect.height === innerHeight &&
                    getComputedStyle(player).backgroundColor === 'rgb(0, 0, 0)' &&
                    getComputedStyle(player.querySelector('video')).objectFit === 'contain' &&
                    ['masthead', 'related', 'below'].every(id => !document.getElementById(id).getClientRects().length);
            })()
            """) as? Bool
        #expect(checks == true)

        _ = try await webView.evaluateJavaScript("document.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape'})); 0")
        for _ in 0..<100 where tab.isYouTubeTheaterMode { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!tab.isYouTubeTheaterMode)
        #expect(!container.topBar.isHidden)
        #expect(!container.bookmarksBar.isHidden)
        #expect(try await webView.evaluateJavaScript("document.getElementById('below').getClientRects().length > 0") as? Bool == true)
    }
}
