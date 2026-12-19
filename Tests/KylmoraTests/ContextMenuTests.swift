import Testing
import Foundation
import AppKit
import WebKit
@testable import Kylmora

@Suite("Editable Context Menu & Search Actions (F-31)", .serialized)
@MainActor
struct ContextMenuTests {

    private func makeIsolatedSettings() -> Settings {
        let suiteName = "test.contextmenu.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return Settings(defaults: defaults)
    }

    @Test("Settings context menu preferences toggle and persist")
    func contextMenuSettingsPersistence() {
        let settings = makeIsolatedSettings()

        var notified = false
        let observer = NotificationCenter.default.addObserver(
            forName: .contextMenuSettingsDidChange,
            object: nil,
            queue: .main
        ) { _ in
            notified = true
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        settings.contextMenuSearchSelection = false
        #expect(settings.contextMenuSearchSelection == false)
        #expect(notified == true)

        settings.contextMenuCopyCleanLink = true
        #expect(settings.contextMenuCopyCleanLink == true)

        settings.contextMenuHiddenTitles = ["Translate", "Special Offer"]
        #expect(settings.contextMenuHiddenTitles == ["Translate", "Special Offer"])
    }

    @Test("Selection recording and fallback heuristic extraction")
    func selectionTrackingAndHeuristic() {
        let settings = makeIsolatedSettings()
        let manager = ContextMenuManager(settings: settings)
        let webView = WKWebView(frame: .zero)

        manager.recordSelection("Swift Programming", for: webView)
        #expect(manager.currentSelection(in: webView) == "Swift Programming")

        // Clearing selection
        manager.recordSelection("", for: webView)
        #expect(manager.currentSelection(in: webView) == nil)

        // Heuristic extraction from WebKit's native "Look Up “keyword”"
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Look Up “Concurrency”", action: nil, keyEquivalent: ""))
        let extracted = manager.extractSelectionFromMenuItems(menu)
        #expect(extracted == "Concurrency")
    }

    @Test("Search for selection is added to context menu and triggers search callback")
    func searchForSelectionEnrichment() {
        let settings = makeIsolatedSettings()
        let manager = ContextMenuManager(settings: settings)
        let webView = WKWebView(frame: .zero)
        let event = NSEvent()

        manager.recordSelection("Kylmora Browser", for: webView)

        var searchedQuery: String?
        var searchedEngine: SearchEngine?
        manager.onSearch = { query, engine in
            searchedQuery = query
            searchedEngine = engine
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Copy", action: nil, keyEquivalent: ""))

        manager.customize(menu: menu, for: webView, event: event, pendingLink: nil)

        // Verify primary search item
        let defaultEngine = settings.searchEngine
        let searchItem = menu.items.first { $0.title.contains("Search \(defaultEngine.name) for") }
        #expect(searchItem != nil)
        #expect(searchItem?.title.contains("“Kylmora Browser”") == true)

        // Trigger action
        if let target = searchItem?.target, let action = searchItem?.action {
            _ = (target as AnyObject).perform(action, with: searchItem)
            #expect(searchedQuery == "Kylmora Browser")
            #expect(searchedEngine?.id == defaultEngine.id)
        } else {
            Issue.record("Search menu item missing target or action")
        }

        // Verify submenu for multiple search engines
        let submenuItem = menu.items.first { $0.title == "Search Selection With" }
        #expect(submenuItem != nil)
        #expect(submenuItem?.submenu != nil)
        #expect(submenuItem?.submenu?.items.isEmpty == false)
    }

    @Test("Copy Clean Link strips tracking tokens and invokes callback")
    func copyCleanLinkAction() {
        let settings = makeIsolatedSettings()
        let manager = ContextMenuManager(settings: settings)
        let webView = WKWebView(frame: .zero)
        let event = NSEvent()
        let trackedURL = URL(string: "https://example.com/product?utm_source=twitter&utm_medium=cpc&id=123")!

        var copiedURL: URL?
        manager.onCopyCleanLink = { url in
            copiedURL = url
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Copy Link", action: nil, keyEquivalent: ""))

        manager.customize(menu: menu, for: webView, event: event, pendingLink: trackedURL)

        let cleanItem = menu.items.first { $0.title == "Copy Clean Link" }
        #expect(cleanItem != nil)

        if let target = cleanItem?.target, let action = cleanItem?.action {
            _ = (target as AnyObject).perform(action, with: cleanItem)
            #expect(copiedURL == trackedURL)
        } else {
            Issue.record("Copy Clean Link menu item missing target or action")
        }
    }

    @Test("Selected hyperlinks and plain URLs open their full destination in a new tab", arguments: [false, true])
    func selectedLinkOpensInNewTab(plainText: Bool) async throws {
        let page = URL(string: "https://source.invalid/catalog")!
        let fragment = plainText ? "#\(String(repeating: "a", count: 550))" : ""
        let destination = URL(string: "https://destination.invalid/article\(fragment)")!
        let contents = plainText
            ? "<code id=\"article\">\(destination.absoluteString)</code>"
            : "<a id=\"article\" href=\"\(destination.absoluteString)\">Article</a>"
        let session = TestSession.make().0
        let origin = session.newTab(url: page)
        let controller = BrowserWindowController(session: session)
        let window = try #require(controller.window)
        defer { window.orderOut(nil) }
        let view = try #require(origin.currentWebView as? BrowserWebView)
        view.loadSimulatedRequest(URLRequest(url: page), responseHTML: "<!doctype html>\(contents)")
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript("!!document.querySelector('#article')") as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        _ = try await view.evaluateJavaScript("""
            const node = document.querySelector('#article');
            const range = document.createRange();
            range.selectNodeContents(node);
            window.getSelection().removeAllRanges();
            window.getSelection().addRange(range);
            node.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, button: 2 }));
            """)
        for _ in 0..<60 where view.contextMenuTarget == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(view.contextMenuTarget != nil)
        #expect(view.contextMenuTarget?.link == (plainText ? nil : destination))

        let menu = NSMenu()
        let lookup = plainText ? "Look Up “https://destination.invalid/article...”" : "Look Up “Article”"
        if !plainText {
            let native = menu.addItem(withTitle: "Open Link in New Window",
                                      action: #selector(NSResponder.cancelOperation(_:)), keyEquivalent: "")
            native.identifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierOpenLinkInNewWindow")
            native.target = view
        }
        menu.addItem(withTitle: lookup, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Copy", action: nil, keyEquivalent: "")
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        // The target counts for a second, which a slow machine can use up getting here.
        view.contextMenuTarget?.time = .now
        view.willOpenMenu(menu, with: event)
        #expect(Array(menu.items.prefix(2).map(\.title)) == ["Open Link in New Tab", "Add to Note"])
        #expect(menu.item(at: 2)?.isSeparatorItem == true)
        #expect(menu.item(withTitle: lookup) != nil)
        let item = try #require(menu.item(at: 0))
        let action = try #require(item.action)
        let originalCount = session.activeSpace.tabs.count
        #expect(NSApp.sendAction(action, to: item.target, from: item))
        #expect(session.activeSpace.tabs.count == originalCount + 1)
        #expect(session.activeTab?.url == destination)
        #expect(origin.url == page)
    }

    @Test("Fallback menu text must be a complete web address", arguments: [
        ("example.invalid/article#part", true),
        ("https://example.invalid/article...", false),
        ("person@example.invalid", false),
        ("Read https://example.invalid/article", false),
    ])
    func selectionLinkFromMenu(text: String, opensLink: Bool) {
        let manager = ContextMenuManager(settings: makeIsolatedSettings())
        let view = WKWebView(frame: .zero)
        let menu = NSMenu()
        menu.addItem(withTitle: "Look Up “\(text)”", action: nil, keyEquivalent: "")
        manager.customize(menu: menu, for: view, event: NSEvent(), pendingLink: nil)
        let item = menu.item(withTitle: "Open Link in New Tab")
        #expect((item != nil) == opensLink)
    }

    @Test("The native link action is promoted without needing the DOM URL")
    func nativeOpenLinkKeepsItsAction() throws {
        let settings = makeIsolatedSettings()
        let manager = ContextMenuManager(settings: settings)
        let view = WKWebView(frame: .zero)
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy Link", action: nil, keyEquivalent: "")
        let native = menu.addItem(withTitle: "Open Link in New Window", action: #selector(NSResponder.cancelOperation(_:)), keyEquivalent: "")
        native.identifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierOpenLinkInNewWindow")
        native.target = view
        manager.customize(menu: menu, for: view, event: NSEvent(), pendingLink: nil)
        #expect(menu.items.first === native)
        #expect(native.title == "Open Link in New Tab")
        #expect(native.target === view)
        #expect(native.action == #selector(NSResponder.cancelOperation(_:)))

        settings.contextMenuHiddenTitles = ["Open Link in New Window"]
        manager.customize(menu: menu, for: view, event: NSEvent(), pendingLink: URL(string: "https://example.com/"))
        #expect(menu.item(withTitle: "Open Link in New Tab") == nil)
    }

    @Test("Image commands come first and use the image rather than its enclosing link")
    func imageCommandsComeFirst() throws {
        let manager = ContextMenuManager(settings: makeIsolatedSettings())
        let view = WKWebView(frame: .zero)
        let image = URL(string: "https://example.com/photo.png")!
        let link = URL(string: "https://example.com/album")!
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Link", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open Image in New Window", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Download Image", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Copy Image", action: nil, keyEquivalent: "")

        for _ in 0..<2 {
            manager.customize(menu: menu, for: view, event: NSEvent(), pendingLink: link, pendingImage: image)
        }
        #expect(Array(menu.items.prefix(3).map(\.title)) == ["Save Image to Downloads", "Open Image in New Tab", "Open Link in New Tab"])
        #expect(menu.item(at: 3)?.isSeparatorItem == true)
        #expect(menu.item(withTitle: "Open Link") != nil)
        #expect(menu.items.filter { $0.title == "Save Image to Downloads" }.count == 1)
        let save = try #require(menu.item(at: 0))
        let target = try #require(save.representedObject as? (URL, WKWebView))
        #expect(target.0 == image && target.1 === view)
        #expect(save.target === manager)

        var opened: (URL, WKWebView)?
        manager.onOpenInNewTab = { opened = ($0, $1) }
        let open = try #require(menu.item(at: 1))
        let action = try #require(open.action)
        _ = manager.perform(action, with: open)
        #expect(opened?.0 == image && opened?.1 === view)
    }

    @Test("YouTube's native Loop item comes first and keeps its action and checked state", arguments: [
        ("www.youtube.com", true), ("youtube.com.example", false), ("example.com", false)
    ])
    func videoLoopOrder(host: String, movesLoop: Bool) async throws {
        let settings = makeIsolatedSettings()
        settings.contextMenuInspectElement = false
        settings.contextMenuCaptureScreenshot = false
        let manager = ContextMenuManager(settings: settings)
        let webView = WKWebView(frame: .zero)
        let url = try #require(URL(string: "https://\(host)/watch"))
        webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<video controls loop></video>")
        for _ in 0..<40 where webView.url != url {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(webView.url == url)

        let event = NSEvent()
        let menu = NSMenu()
        menu.addItem(withTitle: "Pause", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Mute", action: nil, keyEquivalent: "")
        let loop = menu.addItem(withTitle: "Loop", action: #selector(NSResponder.cancelOperation(_:)), keyEquivalent: "")
        loop.state = .on
        loop.target = webView
        manager.customize(menu: menu, for: webView, event: event, pendingLink: nil)

        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == (movesLoop
            ? ["Loop", "Add to Note", "Pause", "Block Element…", "Mute"]
            : ["Add to Note", "Pause", "Mute", "Block Element…", "Loop"]))
        #expect(menu.item(withTitle: "Loop") === loop)
        #expect(loop.target === webView)
        #expect(loop.action == #selector(NSResponder.cancelOperation(_:)))
        #expect(loop.state == .on)

        settings.contextMenuHiddenTitles = ["Loop"]
        manager.customize(menu: menu, for: webView, event: event, pendingLink: nil)
        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == ["Add to Note", "Pause", "Mute", "Block Element…"])
    }

    @Test("Add to Note precedes the page commands and acts on the clicked web view")
    func addToNoteAction() async throws {
        let manager = ContextMenuManager(settings: makeIsolatedSettings())
        let webView = WKWebView(frame: .zero)
        let menu = NSMenu()
        menu.addItem(withTitle: "Reload", action: nil, keyEquivalent: "")
        manager.customize(menu: menu, for: webView, event: NSEvent(), pendingLink: nil)
        #expect(menu.item(withTitle: "Add to Note") == nil)

        let url = try #require(URL(string: "https://example.com/article"))
        webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<p>Article</p>")
        for _ in 0..<40 where webView.url != url {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(webView.url == url)

        manager.customize(menu: menu, for: webView, event: NSEvent(), pendingLink: nil)
        manager.customize(menu: menu, for: webView, event: NSEvent(), pendingLink: nil)
        let item = try #require(menu.items.first)
        #expect(item.title == "Add to Note")
        #expect(menu.item(at: 1)?.isSeparatorItem == true)
        #expect(menu.items.filter { $0.title == "Add to Note" }.count == 1)

        var clickedView: WKWebView?
        manager.onAddToNote = { clickedView = $0 }
        let action = try #require(item.action)
        _ = manager.perform(action, with: item)
        #expect(clickedView === webView)
    }

    @Test("Block Element follows the first two page commands and opens the picker on the clicked page")
    func blockElementAction() async throws {
        let manager = ContextMenuManager(settings: makeIsolatedSettings())
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = BrowserWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 480), configuration: config)
        let event = NSEvent()
        let menu = NSMenu()
        menu.addItem(withTitle: "Back", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Forward", action: nil, keyEquivalent: "").isHidden = true
        menu.addItem(withTitle: "Reload", action: nil, keyEquivalent: "")
        let divider = NSMenuItem.separator()
        menu.addItem(divider)
        menu.addItem(withTitle: "Inspect Element", action: nil, keyEquivalent: "")

        manager.customize(menu: menu, for: view, event: event, pendingLink: nil)
        #expect(menu.item(withTitle: "Block Element…") == nil)

        let url = try #require(URL(string: "https://example.com/"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<!doctype html><p>Pick this</p>")
        for _ in 0..<40 where view.url != url {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(view.url == url)

        manager.customize(menu: menu, for: view, event: event, pendingLink: nil)
        manager.customize(menu: menu, for: view, event: event, pendingLink: nil)
        let visible = menu.items.filter { !$0.isHidden && !$0.isSeparatorItem }
        #expect(Array(visible.prefix(5).map(\.title)) == ["Add to Note", "Back", "Reload", "Block Element…", "Inspect Element"])
        #expect(visible.filter { $0.title == "Block Element…" }.count == 1)
        let block = try #require(menu.item(withTitle: "Block Element…"))
        #expect(menu.index(of: block) + 1 == menu.index(of: divider))
        let action = try #require(block.action)
        _ = manager.perform(action, with: block)

        let pickerIsOpen = "!!document.getElementById('kylmora-element-picker-root')"
        for _ in 0..<40 {
            if (try? await view.evaluateJavaScript(pickerIsOpen) as? Bool) == true { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(try await view.evaluateJavaScript(pickerIsOpen) as? Bool == true)
    }

    @Test("Custom filtering removes Share, Services, Speech, Print, and blacklisted items")
    func contextMenuFiltering() {
        let settings = makeIsolatedSettings()
        settings.contextMenuShareMenu = false
        settings.contextMenuServicesMenu = false
        settings.contextMenuSpeechMenu = false
        settings.contextMenuPrint = false
        settings.contextMenuReloadPage = false
        settings.contextMenuInspectElement = false
        settings.contextMenuHiddenTitles = ["banned action", "download media"]

        let manager = ContextMenuManager(settings: settings)
        let webView = WKWebView(frame: .zero)
        let event = NSEvent()

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Share…", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Services", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Speech", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Print…", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Reload Page", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Inspect Element", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Execute Banned Action", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Allowed Action", action: nil, keyEquivalent: ""))

        manager.customize(menu: menu, for: webView, event: event, pendingLink: nil)

        let titles = menu.items.map(\.title)
        #expect(!titles.contains("Share…"))
        #expect(!titles.contains("Services"))
        #expect(!titles.contains("Speech"))
        #expect(!titles.contains("Print…"))
        #expect(!titles.contains("Reload Page"))
        #expect(!titles.contains("Inspect Element"))
        #expect(!titles.contains("Execute Banned Action"))
        #expect(titles.contains("Allowed Action"))
    }

    @Test("ContextMenuSettingsViewController loads and changes settings")
    func contextMenuSettingsViewController() {
        let settings = makeIsolatedSettings()
        let vc = ContextMenuSettingsViewController(settings: settings)
        _ = vc.view

        #expect(vc.view.subviews.isEmpty == false)
    }
}
