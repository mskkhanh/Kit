import AppKit
import Testing
import WebKit
@testable import Kylmora

@Suite("Web page presentation")
@MainActor
struct WebPresentationTests {
    @Test("Closing the selected tab does not recreate its web view")
    func closeDoesNotReloadActivePage() async throws {
        let session = TestSession.make().0
        let tab = try #require(session.activeTab)
        let controller = WebContentViewController(session: session)
        _ = controller.view
        try #require(tab.isLoaded)
        weak let closedView = tab.currentWebView

        #expect(session.closeTab(tab))
        #expect(!tab.isLoaded)
        #expect(session.activeTab == nil)
        #expect(session.recentClosedTabs.count == 1)
        for _ in 0..<50 where closedView != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(closedView == nil)
    }

    @Test("A page gives up the keyboard before it leaves the window, so Secure Input ends with it")
    func outgoingPageResignsKeyboard() {
        final class RecordingWebView: WKWebView {
            var resignedInWindow = false
            override func resignFirstResponder() -> Bool {
                resignedInWindow = resignedInWindow || window != nil
                return super.resignFirstResponder()
            }
        }
        let container = WebContainerView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: container.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        defer { window.close() }
        let first = RecordingWebView(frame: .zero)
        let second = WKWebView(frame: .zero)

        container.show(first, failure: nil, url: nil, onRetry: nil)
        #expect(window.firstResponder === first)
        container.show(second, failure: nil, url: nil, onRetry: nil)

        #expect(first.resignedInWindow)
        #expect(window.firstResponder === second)
    }

    @Test("Closing a loaded tab releases its web view while WebKit is waiting for a paint")
    func closeWhileWaitingForPaint() async throws {
        let session = TestSession.make().0
        let controller = WebContentViewController(session: session)
        _ = controller.view
        defer { withExtendedLifetime(controller) {} }
        let nextTab = try #require(session.activeTab)
        let url = try #require(URL(string: "https://kit-paint-test.invalid/"))
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(
            source: """
                const holdPaint = callback => { globalThis.kitPendingPaint = callback; return 1; };
                globalThis.setTimeout = holdPaint;
                globalThis.requestAnimationFrame = holdPaint;
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient
        ))
        let tab = autoreleasepool {
            let webView = WKWebView(frame: .zero, configuration: config)
            let tab = session.adoptLoadedTab(webView, url: url, after: nextTab)
            webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<!doctype html><p>Waiting for paint</p>")
            return tab
        }
        weak let closedView = tab.currentWebView
        var waitingForPaint = false
        for _ in 0..<100 {
            let result = try? await closedView?.evaluateJavaScript(
                "typeof kitPendingPaint === 'function'", in: nil, contentWorld: .defaultClient
            )
            waitingForPaint = result as? Bool == true
            if waitingForPaint { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(waitingForPaint)

        #expect(session.closeTab(tab))
        #expect(session.activeTab === nextTab)
        #expect(nextTab.isLoaded)
        #expect(session.recentClosedTabs.first?.url == url)
        for _ in 0..<50 where closedView != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(closedView == nil)
    }

    @Test("Replacing the session unloads its tabs even if another object still holds them")
    func replacingSessionDiscardsLoadedTabs() throws {
        let session = TestSession.make().0
        let oldTab = try #require(session.activeTab)
        let controller = WebContentViewController(session: session)
        _ = controller.view
        try #require(oldTab.isLoaded)

        session.replaceWithSnapshot(session.snapshot())

        #expect(session.activeTab !== oldTab)
        #expect(session.activeTab?.isLoaded == true)
        #expect(!oldTab.isLoaded)
        #expect(oldTab.delegate == nil)
    }

    @Test("Fullscreen keeps the same view in WebKit's window and restores its inline size")
    func preservesFullscreenAcrossPageUpdates() throws {
        let container = WebContainerView(frame: NSRect(x: 0, y: 0, width: 360, height: 240))
        let webView = FullscreenWebView()
        container.show(webView, failure: nil, url: nil, onRetry: nil)
        let inlineHost = try #require(webView.superview)
        #expect(webView.frame == inlineHost.bounds)

        let fullscreenHost = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 650))
        webView.removeFromSuperview()
        fullscreenHost.addSubview(webView)
        webView.frame = fullscreenHost.bounds
        for state in [WKWebView.FullscreenState.enteringFullscreen, .inFullscreen, .exitingFullscreen] {
            webView.state = state
            container.show(webView, failure: nil, url: nil, onRetry: nil)
            #expect(webView.superview === fullscreenHost)
            #expect(webView.frame == fullscreenHost.bounds)
            #expect(webView.finishClosing == nil)
        }

        webView.removeFromSuperview()
        inlineHost.addSubview(webView)
        webView.frame = inlineHost.bounds
        webView.state = .notInFullscreen
        container.show(webView, failure: nil, url: nil, onRetry: nil)
        container.setFrameSize(NSSize(width: 600, height: 400))
        container.layoutSubtreeIfNeeded()
        #expect(webView.superview === inlineHost)
        #expect(webView.frame == container.bounds)
    }

    @Test("A tab switch waits for fullscreen to close and then presents the latest tab")
    func waitsForFullscreenBeforeSwitchingTabs() throws {
        let container = WebContainerView(frame: NSRect(x: 0, y: 0, width: 360, height: 240))
        let first = FullscreenWebView()
        let second = WKWebView()
        let third = WKWebView()
        container.show(first, failure: nil, url: nil, onRetry: nil)
        let inlineHost = try #require(first.superview)
        let fullscreenHost = NSView()
        first.state = .inFullscreen
        first.removeFromSuperview()
        fullscreenHost.addSubview(first)

        container.show(second, failure: nil, url: nil, onRetry: nil)
        first.state = .exitingFullscreen
        container.show(third, failure: nil, url: nil, onRetry: nil)
        #expect(first.superview === fullscreenHost)
        #expect(third.superview == nil)
        #expect(first.closeRequests == 1)

        first.removeFromSuperview()
        inlineHost.addSubview(first)
        first.state = .notInFullscreen
        let finish = try #require(first.finishClosing)
        finish()
        #expect(first.superview == nil)
        #expect(second.superview == nil)
        #expect(third.superview === inlineHost)
    }

    @Test("A close that reports back before fullscreen has ended neither recurses nor presents early")
    func waitsWhenCloseFinishesSynchronously() async throws {
        let container = WebContainerView(frame: NSRect(x: 0, y: 0, width: 360, height: 240))
        let first = FullscreenWebView()
        first.finishesImmediately = true
        container.show(first, failure: nil, url: nil, onRetry: nil)
        first.state = .exitingFullscreen

        let blocked = NSView()
        container.show(nil, document: blocked, failure: nil, url: nil, onRetry: nil)
        #expect(first.closeRequests == 1)
        #expect(blocked.superview == nil)

        first.state = .notInFullscreen
        for _ in 0..<50 where blocked.superview == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(container.visibleContent === blocked)
        #expect(first.superview == nil)
        #expect(first.closeRequests == 1)
    }

    private final class FullscreenWebView: WKWebView {
        var finishesImmediately = false
        var state: FullscreenState = .notInFullscreen
        var closeRequests = 0
        var finishClosing: (() -> Void)?
        override var fullscreenState: FullscreenState { state }

        override func closeAllMediaPresentations(completionHandler: (@MainActor () -> Void)? = nil) {
            closeRequests += 1
            finishClosing = completionHandler
            if finishesImmediately { completionHandler?() }
        }
    }

    @Test("An incoming page is covered until commit and render, including when tabs change again")
    func coversOnlyTheUnpaintedPage() async throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 240),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let container = WebContainerView()
        window.contentView = container
        defer { window.orderOut(nil) }

        let first = WKWebView()
        let second = WKWebView()
        first.loadHTMLString("<html><body style='background: #111'>First page</body></html>", baseURL: nil)
        second.loadHTMLString("<html><body style='background: white'>Light page</body></html>", baseURL: nil)
        container.show(first, failure: nil, url: nil, isAwaitingFirstCommit: true, onRetry: nil)
        #expect(container.visibleContent === first)
        #expect(container.isCoveringUnpaintedPage)

        container.show(first, failure: nil, url: nil, onRetry: nil)
        #expect(container.isCoveringUnpaintedPage)
        container.show(second, failure: nil, url: nil, isAwaitingFirstCommit: true, onRetry: nil)
        try await Task.sleep(for: .milliseconds(250))
        #expect(container.visibleContent === second)
        #expect(container.isCoveringUnpaintedPage)

        container.show(second, failure: nil, url: nil, onRetry: nil)
        for _ in 0..<45 where container.isCoveringUnpaintedPage {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!container.isCoveringUnpaintedPage)
        let background = try await second.evaluateJavaScript("getComputedStyle(document.body).backgroundColor") as? String
        #expect(background == "rgb(255, 255, 255)")

        container.show(nil, failure: nil, url: nil, onRetry: nil)
        #expect(!container.isCoveringUnpaintedPage)
    }

    @Test("Gray surfaces are black before Kit reveals a page that is still streaming")
    func revealsDarkPageDuringLoad() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let response = StreamingPage()
        config.setURLSchemeHandler(response, forURLScheme: "kit-slow")
        config.userContentController.addUserScript(WKUserScript(
            source: BoostCoordinator.bootstrapSource(boosts: [], darkModeDefault: "on"),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let webView = WKWebView(frame: .zero, configuration: config)
        let url = try #require(URL(string: "kit-slow://kit-dark-paint-test.invalid/"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 240),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let container = WebContainerView()
        window.contentView = container
        defer {
            webView.stopLoading()
            window.orderOut(nil)
        }
        container.show(webView, failure: nil, url: url, isAwaitingFirstCommit: true, onRetry: nil)
        webView.load(URLRequest(url: url))
        let firstContent = "!!document.querySelector('article') && document.readyState === 'loading'"
        for _ in 0..<100 {
            if (try? await webView.evaluateJavaScript(firstContent)) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await webView.evaluateJavaScript(firstContent) as? Bool == true)
        container.show(webView, failure: nil, url: url, onRetry: nil)
        for _ in 0..<50 where container.isCoveringUnpaintedPage {
            try await Task.sleep(for: .milliseconds(20))
        }

        let paint = try await webView.evaluateJavaScript("""
            (() => {
                const article = getComputedStyle(document.querySelector('article'));
                const sidebar = document.querySelector('aside');
                const overlay = getComputedStyle(sidebar, '::before');
                const root = document.documentElement;
                return [
                    document.readyState, getComputedStyle(document.body).backgroundColor, article.backgroundColor,
                    article.backgroundImage, article.color, getComputedStyle(sidebar).backgroundColor,
                    overlay.backgroundColor, overlay.backgroundImage,
                    getComputedStyle(document.querySelector('button')).backgroundColor,
                    getComputedStyle(root, '::before').backgroundImage, getComputedStyle(root, '::after').backgroundImage
                ];
            })()
            """) as? [String]
        #expect(paint == [
            "loading", "rgb(0, 0, 0)", "rgb(0, 0, 0)", "none", "rgb(229, 231, 235)",
            "rgb(0, 0, 0)", "rgb(0, 0, 0)", "none", "rgb(26, 115, 232)", "none", "none",
        ])
        #expect(!container.isCoveringUnpaintedPage)

        // Reloading in the same web view must wait for its dark document too.
        _ = try await webView.evaluateJavaScript("""
            document.getElementById('\(BoostCoordinator.darkModeElementID)')
                .setAttribute('\(SmartDarkMode.pendingAttribute)', '');
            """)
        container.show(webView, failure: nil, url: url, darkPageCommitCount: 1, onRetry: nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(container.isCoveringUnpaintedPage)
        _ = try await webView.evaluateJavaScript("""
            document.getElementById('\(BoostCoordinator.darkModeElementID)')
                .removeAttribute('\(SmartDarkMode.pendingAttribute)');
            """)
        for _ in 0..<50 where container.isCoveringUnpaintedPage {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!container.isCoveringUnpaintedPage)
    }

    private final class StreamingPage: NSObject, WKURLSchemeHandler {
        func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
            guard let url = urlSchemeTask.request.url else { return }
            if url.path == "/theme.css" {
                let css = Data("""
                    body { background: #19191b; color: #111; }
                    html::before, html::after { content: ''; position: fixed; inset: 0; pointer-events: none; }
                    html::before { background-image: none, radial-gradient(at top left, rgb(180 180 188 / 2.7%), transparent), none; }
                    html::after { background-image: url("data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg'><filter><feTurbulence/><feColorMatrix type='saturate' values='0'/></filter></svg>"); }
                    article { background: radial-gradient(ellipse at top, #303035, rgb(24 24 26 / 55%), transparent); }
                    aside { background: rgb(255 255 255 / 10%); }
                    aside::before { content: ''; display: block; width: 28px; height: 20px;
                        background: linear-gradient(color(display-p3 0.2 0.2 0.2), #161616); }
                    button { background: #1a73e8; }
                    """.utf8)
                urlSchemeTask.didReceive(URLResponse(
                    url: url, mimeType: "text/css", expectedContentLength: css.count, textEncodingName: "utf-8"
                ))
                urlSchemeTask.didReceive(css)
                urlSchemeTask.didFinish()
                return
            }
            urlSchemeTask.didReceive(URLResponse(
                url: url, mimeType: "text/html", expectedContentLength: -1, textEncodingName: "utf-8"
            ))
            // Hold the response open after the first HTML chunk.
            urlSchemeTask.didReceive(Data("""
                <!doctype html><link rel="stylesheet" href="/theme.css">
                <article>Content available during the load</article>
                <aside>Sidebar</aside><button>Continue</button>
                <!-- \(String(repeating: " ", count: 1024)) -->
                """.utf8))
        }

        func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
    }
}
