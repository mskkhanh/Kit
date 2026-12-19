import AppKit
import WebKit

/// Manages customization and filtering of web view context menus.
///
/// Provides user-configurable removal of clutter (Share, Services, Speech, Print, etc.),
/// dedicated "Search <Engine> for '<selection>'" actions with multiple engines,
/// and "Copy Clean Link" (stripping tracking parameters).
@MainActor
final class ContextMenuManager: NSObject {
    static let shared = ContextMenuManager()

    static let messageHandlerName = "kylmoraContextMenu"
    private static let openLinkTitle = "Open Link in New Tab"
    private static let nativeOpenLinkTitle = "Open Link in New Window"

    /// Callback to perform a web search with a given query and engine.
    var onSearch: ((String, SearchEngine) -> Void)?

    /// Callback to copy a cleaned link without tracking parameters to the pasteboard.
    var onCopyCleanLink: ((URL) -> Void)?

    /// Callback to save the page from which the menu was opened.
    var onAddToNote: ((WKWebView) -> Void)?
    var onOpenInNewTab: ((URL, WKWebView) -> Void)?

    private struct Selection {
        let text: String
        let link: URL?
        let timestamp: Date
    }

    private var selections: [ObjectIdentifier: Selection] = [:]
    private let settings: Settings

    init(settings: Settings = .shared) {
        self.settings = settings
        super.init()
    }

    /// Injects the selection tracking script into the web view configuration.
    func install(in configuration: WKWebViewConfiguration) {
        let controller = configuration.userContentController
        controller.removeScriptMessageHandler(forName: Self.messageHandlerName, contentWorld: .defaultClient)
        controller.add(self, contentWorld: .defaultClient, name: Self.messageHandlerName)

        let scriptSource = """
        (function () {
          const handler = window.webkit?.messageHandlers?.\(Self.messageHandlerName);
          if (!handler) { return; }

          function notifySelection(event) {
            try {
              const selection = window.getSelection();
              const text = selection ? selection.toString().trim() : "";
              const target = { selection: text.slice(0, 500) };
              if (text.length > target.selection.length) {
                target.selectedAddress = /\\s/.test(text) ? "" : text;
              }
              if (event.type === "contextmenu" || event.type === "mousedown") {
                const path = event.composedPath();
                target.link = path.find(node => node.matches?.("a[href], area[href]"))?.href ?? "";
                const image = path.find(node => node.matches?.("img[src], img[srcset]"));
                target.image = image?.currentSrc || image?.src || "";
              }
              handler.postMessage(target);
            } catch (e) {}
          }

          document.addEventListener('selectionchange', notifySelection, { capture: true, passive: true });
          document.addEventListener('mousedown', function(event) {
            if (event.button === 2 || (event.button === 0 && event.ctrlKey)) notifySelection(event);
          }, { capture: true, passive: true });
          document.addEventListener('contextmenu', notifySelection, { capture: true, passive: true });
        })();
        """

        controller.addUserScript(
            WKUserScript(
                source: scriptSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false,
                in: .defaultClient
            )
        )
    }

    /// Records text selection for a specific web view.
    func recordSelection(_ text: String, address: String? = nil, for webView: WKWebView) {
        if text.isEmpty {
            selections.removeValue(forKey: ObjectIdentifier(webView))
        } else {
            selections[ObjectIdentifier(webView)] = Selection(
                text: text, link: Self.selectedWebAddress(address ?? text), timestamp: .now
            )
        }
    }

    /// The current selected text in the given web view.
    func currentSelection(in webView: WKWebView) -> String? {
        recentSelection(in: webView)?.text
    }

    private func recentSelection(in webView: WKWebView) -> Selection? {
        guard let entry = selections[ObjectIdentifier(webView)] else { return nil }
        // Selections are considered fresh if recorded within 10 seconds
        return Date().timeIntervalSince(entry.timestamp) < 10 ? entry : nil
    }

    private static func selectedWebAddress(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace), let url = URLResolver.webAddress(text),
              url.user() == nil else { return nil }
        return url
    }

    private func selectedLink(in menu: NSMenu, webView: WKWebView) -> URL? {
        let quoted = extractSelectionFromMenuItems(menu)
        guard quoted != nil || menu.items.contains(where: {
            $0.isEnabled && ($0.title == "Copy" || $0.identifier?.rawValue == "WKMenuItemIdentifierCopy")
        }) else { return nil }

        if let selection = recentSelection(in: webView) { return selection.link }
        // WebKit abbreviates long selections in Look Up and similar menu items.
        guard let quoted, !quoted.hasSuffix("…"), !quoted.hasSuffix("...") else { return nil }
        return Self.selectedWebAddress(quoted)
    }

    /// Extracts quoted search or lookup text from native WebKit menu items (fallback heuristic).
    func extractSelectionFromMenuItems(_ menu: NSMenu) -> String? {
        for item in menu.items {
            let title = item.title
            // Look Up “phrase” or Translate “phrase” or Search with “phrase”
            if let start = title.firstIndex(of: "“"), let end = title.firstIndex(of: "”"), start < end {
                let candidate = String(title[title.index(after: start)..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty { return candidate }
            }
            if let start = title.firstIndex(of: "\""), let end = title.lastIndex(of: "\""), start < end {
                let candidate = String(title[title.index(after: start)..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty { return candidate }
            }
        }
        return nil
    }

    /// Customizes and filters an `NSMenu` before it is presented by a web view.
    func customize(
        menu: NSMenu,
        for webView: WKWebView,
        event: NSEvent,
        pendingLink: URL?,
        pendingImage: URL? = nil
    ) {
        let noteAction = #selector(addToNoteAction(_:))
        if let index = menu.items.firstIndex(where: { $0.action == noteAction }) {
            let previous = menu.items[index]
            menu.removeItem(at: index)
            if index < menu.numberOfItems, menu.item(at: index)?.representedObject as? NSMenuItem === previous {
                menu.removeItem(at: index)
            }
        }

        let openLink = menu.items.first {
            $0.identifier?.rawValue == "WKMenuItemIdentifierOpenLinkInNewWindow"
                || $0.title == Self.nativeOpenLinkTitle || $0.title == Self.openLinkTitle
        }
        let linkToOpen = pendingLink ?? (openLink == nil ? selectedLink(in: menu, webView: webView) : nil)
        // 1. Remove unwanted system or default items based on user settings
        filterMenuItems(menu)

        // 2. Add "Search for…" entries if text is selected
        enrichWithSearchItems(menu, webView: webView)

        // 3. Add "Copy Clean Link" if a link was clicked
        if let link = pendingLink, settings.contextMenuCopyCleanLink {
            addCopyCleanLinkItem(menu, url: link)
        }

        // 5. Add Screenshot Actions
        if settings.contextMenuCaptureScreenshot {
            addScreenshotActions(menu)
        }

        // 6. Inspect Element
        if settings.contextMenuInspectElement {
            addInspectElementItem(menu, webView: webView)
        }

        // Keep WebKit's original action and checked state when moving Loop.
        let hasFirstLoop = moveYouTubeLoopToTop(in: menu, pageURL: webView.url)

        addBlockElementItem(menu, webView: webView)

        // 7. Clean up consecutive and trailing/leading separators
        cleanSeparators(menu)

        if ArticleMarkdownScript.isWebPage(webView.url) || Tab.pdfURL(in: webView) != nil {
            let index = hasFirstLoop ? 1 : 0
            let item = NSMenuItem(title: "Add to Note", action: noteAction, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: ToolbarLayout.addToNoteSymbol, accessibilityDescription: nil)
            item.representedObject = webView
            let shortcuts = ShortcutManager.shared
            if shortcuts.secondKey(for: "add-to-note") == nil,
               let shortcut = shortcuts.effectiveShortcut(for: "add-to-note") {
                item.keyEquivalent = shortcut.key
                item.keyEquivalentModifierMask = shortcut.modifiers
            }
            menu.insertItem(item, at: index)
            if index + 1 < menu.numberOfItems, menu.item(at: index + 1)?.isSeparatorItem != true {
                let divider = NSMenuItem.separator()
                divider.representedObject = item
                menu.insertItem(divider, at: index + 1)
            }
        }
        let imageCount = promoteImageActions(menu, image: pendingImage, webView: webView)
        let linkIndex = imageCount > 0 ? imageCount : (hasFirstLoop ? 1 : 0)
        promoteLinkAction(menu, item: openLink, link: linkToOpen, webView: webView, at: linkIndex)
        cleanSeparators(menu)
    }

    private func promoteImageActions(_ menu: NSMenu, image: URL?, webView: WKWebView) -> Int {
        let commands = [
            ("WKMenuItemIdentifierDownloadImage", "Download Image", "Save Image to Downloads", #selector(saveImageAction(_:))),
            ("WKMenuItemIdentifierOpenImageInNewWindow", "Open Image in New Window", "Open Image in New Tab", #selector(openInNewTabAction(_:)))
        ]
        var count = 0
        for (identifier, nativeTitle, title, action) in commands {
            guard let item = menu.items.first(where: {
                !$0.isHidden && ($0.identifier?.rawValue == identifier || $0.title == nativeTitle || $0.title == title)
            }) else { continue }
            if let image, item.isEnabled {
                item.target = self
                item.action = action
                item.representedObject = (image, webView)
            }
            // Without a DOM URL, WebKit can still open the image it hit-tested.
            if image != nil || action == #selector(openInNewTabAction(_:)) { item.title = title }
            menu.removeItem(item)
            menu.insertItem(item, at: count)
            count += 1
        }
        if count > 0, menu.item(at: count)?.isSeparatorItem == false {
            menu.insertItem(.separator(), at: count)
        }
        return count
    }

    private func promoteLinkAction(_ menu: NSMenu, item: NSMenuItem?, link: URL?, webView: WKWebView, at index: Int) {
        if let item, item.menu !== menu || item.isHidden { return }
        guard item != nil || link != nil else { return }
        let titles = [Self.openLinkTitle.lowercased(), Self.nativeOpenLinkTitle.lowercased()]
        if hiddenMenuKeywords.contains(where: { keyword in titles.contains { $0.contains(keyword) } }) {
            if let item { menu.removeItem(item) }
            return
        }

        let actionItem: NSMenuItem
        if let link, item?.isEnabled != false {
            actionItem = NSMenuItem(title: Self.openLinkTitle, action: #selector(openInNewTabAction(_:)), keyEquivalent: "")
            actionItem.target = self
            actionItem.representedObject = (link, webView)
        } else if let item {
            actionItem = item
            actionItem.title = Self.openLinkTitle
        } else {
            return
        }
        if let item { menu.removeItem(item) }
        menu.insertItem(actionItem, at: index)
        if let following = menu.item(at: index + 1), !following.isSeparatorItem,
           following.action != #selector(addToNoteAction(_:)) {
            menu.insertItem(.separator(), at: index + 1)
        }
    }

    private func moveYouTubeLoopToTop(in menu: NSMenu, pageURL: URL?) -> Bool {
        guard let host = pageURL?.host()?.lowercased(),
              host == "youtube.com" || host.hasSuffix(".youtube.com"),
              let loop = menu.item(withTitle: "Loop") else { return false }
        if menu.items.first !== loop {
            menu.removeItem(loop)
            menu.insertItem(loop, at: 0)
        }
        return true
    }

    private var hiddenMenuKeywords: [String] {
        settings.contextMenuHiddenTitles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
    }

    private func filterMenuItems(_ menu: NSMenu) {
        let hideShare = !settings.contextMenuShareMenu
        let hideServices = !settings.contextMenuServicesMenu
        let hideSpeech = !settings.contextMenuSpeechMenu
        let hideInspect = !settings.contextMenuInspectElement
        let hideReload = !settings.contextMenuReloadPage
        let hidePrint = !settings.contextMenuPrint
        let hiddenTitles = hiddenMenuKeywords

        var toRemove: [NSMenuItem] = []

        for item in menu.items {
            let titleLower = item.title.lowercased()

            if hideShare && (titleLower == "share" || titleLower.hasPrefix("share…") || titleLower.hasPrefix("share...")) {
                toRemove.append(item)
                continue
            }
            if hideServices && (titleLower == "services" || (item.submenu != nil && item.submenu == NSApp.servicesMenu)) {
                toRemove.append(item)
                continue
            }
            if hideSpeech && (titleLower == "speech" || (item.submenu?.items.contains(where: { $0.title.contains("Speaking") }) ?? false)) {
                toRemove.append(item)
                continue
            }
            if hideInspect && (titleLower == "inspect element" || item.action == Selector(("_inspectElement:"))) {
                toRemove.append(item)
                continue
            }
            if hideReload && (titleLower == "reload" || titleLower == "reload page") {
                toRemove.append(item)
                continue
            }
            if hidePrint && (titleLower.hasPrefix("print") || item.action == Selector(("print:"))) {
                toRemove.append(item)
                continue
            }
            for hidden in hiddenTitles {
                guard !hidden.isEmpty else { continue }
                if titleLower.contains(hidden) {
                    toRemove.append(item)
                    break
                }
            }
        }

        for item in toRemove {
            menu.removeItem(item)
        }
    }

    private func enrichWithSearchItems(_ menu: NSMenu, webView: WKWebView) {
        guard settings.contextMenuSearchSelection else { return }
        guard let selection = currentSelection(in: webView) ?? extractSelectionFromMenuItems(menu),
              !selection.isEmpty else { return }

        // Remove any existing WebKit search items to prevent duplicates
        let searchItemsToRemove = menu.items.filter { item in
            let lower = item.title.lowercased()
            return lower.hasPrefix("search with ") || lower.hasPrefix("search on ") || lower.hasPrefix("search google") || lower.hasPrefix("search duckduckgo")
        }
        for item in searchItemsToRemove {
            menu.removeItem(item)
        }

        let defaultEngine = settings.searchEngine
        let snippet = selection.count > 25 ? "\(selection.prefix(22))…" : selection

        let searchItem = NSMenuItem(
            title: "Search \(defaultEngine.name) for “\(snippet)”",
            action: #selector(performDefaultSearch(_:)),
            keyEquivalent: ""
        )
        searchItem.target = self
        searchItem.representedObject = (selection, defaultEngine)

        // Find best insertion index (after Look Up if present, otherwise near the top)
        var insertionIndex = 0
        if let lookUpIndex = menu.items.firstIndex(where: { $0.title.hasPrefix("Look Up") }) {
            insertionIndex = lookUpIndex + 1
        }
        menu.insertItem(searchItem, at: min(insertionIndex, menu.numberOfItems))

        // Optional submenu for searching with any other configured search engine
        if settings.contextMenuSearchSubmenu {
            let allEngines = settings.searchEngines
            if allEngines.count > 1 {
                let submenu = NSMenu(title: "Search Selection With")
                for engine in allEngines {
                    let engineItem = NSMenuItem(
                        title: "Search \(engine.name)",
                        action: #selector(performSpecificSearch(_:)),
                        keyEquivalent: ""
                    )
                    engineItem.target = self
                    engineItem.representedObject = (selection, engine)
                    submenu.addItem(engineItem)
                }

                let searchWithItem = NSMenuItem(title: "Search Selection With", action: nil, keyEquivalent: "")
                searchWithItem.submenu = submenu
                menu.insertItem(searchWithItem, at: min(insertionIndex + 1, menu.numberOfItems))
            }
        }
    }

    private func addCopyCleanLinkItem(_ menu: NSMenu, url: URL) {
        guard !menu.items.contains(where: { $0.title == "Copy Clean Link" }) else { return }

        let cleanItem = NSMenuItem(
            title: "Copy Clean Link",
            action: #selector(copyCleanLink(_:)),
            keyEquivalent: ""
        )
        cleanItem.target = self
        cleanItem.representedObject = url

        if let copyIndex = menu.items.firstIndex(where: { $0.title.lowercased() == "copy link" }) {
            menu.insertItem(cleanItem, at: copyIndex + 1)
        } else {
            menu.insertItem(cleanItem, at: min(2, menu.numberOfItems))
        }
    }


    private func addScreenshotActions(_ menu: NSMenu) {
        guard !menu.items.contains(where: { $0.title == "Capture Screenshot" }) else { return }

        let screenshotSubmenu = NSMenu(title: "Capture Screenshot")
        screenshotSubmenu.addItem(NSMenuItem(
            title: "Capture Visible Area",
            action: #selector(BrowserWindowController.captureVisibleArea(_:)),
            keyEquivalent: ""
        ))
        screenshotSubmenu.addItem(NSMenuItem(
            title: "Copy Visible Area to Clipboard",
            action: #selector(BrowserWindowController.copyVisibleAreaToClipboard(_:)),
            keyEquivalent: ""
        ))
        screenshotSubmenu.addItem(.separator())
        screenshotSubmenu.addItem(NSMenuItem(
            title: "Capture Full Page",
            action: #selector(BrowserWindowController.captureFullPage(_:)),
            keyEquivalent: ""
        ))
        screenshotSubmenu.addItem(NSMenuItem(
            title: "Copy Full Page to Clipboard",
            action: #selector(BrowserWindowController.copyFullPageToClipboard(_:)),
            keyEquivalent: ""
        ))

        let screenshotItem = NSMenuItem(title: "Capture Screenshot", action: nil, keyEquivalent: "")
        screenshotItem.submenu = screenshotSubmenu
        menu.addItem(.separator())
        menu.addItem(screenshotItem)
    }

    private func addInspectElementItem(_ menu: NSMenu, webView: WKWebView) {
        if !menu.items.contains(where: { $0.title == "Inspect Element" || $0.action == Selector(("_inspectElement:")) }) {
            menu.addItem(.separator())
            let inspectItem = NSMenuItem(
                title: "Inspect Element",
                action: #selector(inspectElementAction(_:)),
                keyEquivalent: ""
            )
            inspectItem.target = self
            inspectItem.representedObject = webView
            menu.addItem(inspectItem)
        }
    }

    private func addBlockElementItem(_ menu: NSMenu, webView: WKWebView) {
        let action = #selector(blockElementAction(_:))
        if let existing = menu.items.first(where: { $0.action == action }) {
            menu.removeItem(existing)
        }
        guard ElementPickerCoordinator.canPick(on: webView.url) else { return }

        // Put it after the second visible command, ahead of any divider.
        let preceding = menu.items.enumerated().filter { !$0.element.isSeparatorItem && !$0.element.isHidden }.prefix(2)
        let index = preceding.last.map { $0.offset + 1 } ?? 0
        let item = NSMenuItem(title: "Block Element…", action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = webView
        menu.insertItem(item, at: index)
    }

    private func cleanSeparators(_ menu: NSMenu) {
        var toRemove: [NSMenuItem] = []
        var lastWasSeparator = true // Suppress leading separator

        for item in menu.items {
            if item.isSeparatorItem {
                if lastWasSeparator {
                    toRemove.append(item)
                }
                lastWasSeparator = true
            } else {
                lastWasSeparator = false
            }
        }

        // Suppress trailing separator
        let remaining = menu.items.filter { !toRemove.contains($0) }
        if let last = remaining.last, last.isSeparatorItem {
            toRemove.append(last)
        }

        for item in toRemove {
            menu.removeItem(item)
        }
    }

    // MARK: - Actions

    @objc private func performDefaultSearch(_ sender: NSMenuItem) {
        guard let tuple = sender.representedObject as? (String, SearchEngine) else { return }
        onSearch?(tuple.0, tuple.1)
    }

    @objc private func performSpecificSearch(_ sender: NSMenuItem) {
        guard let tuple = sender.representedObject as? (String, SearchEngine) else { return }
        onSearch?(tuple.0, tuple.1)
    }

    @objc private func copyCleanLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        onCopyCleanLink?(url)
    }

    @objc private func addToNoteAction(_ sender: NSMenuItem) {
        guard let webView = sender.representedObject as? WKWebView else { return }
        onAddToNote?(webView)
    }

    @objc private func openInNewTabAction(_ sender: NSMenuItem) {
        guard let (url, webView) = sender.representedObject as? (URL, WKWebView) else { return }
        onOpenInNewTab?(url, webView)
    }

    @objc private func saveImageAction(_ sender: NSMenuItem) {
        guard let (image, webView) = sender.representedObject as? (URL, WKWebView) else { return }
        DownloadManager.shared.downloadImage(image, from: webView)
    }

    @objc private func blockElementAction(_ sender: NSMenuItem) {
        ElementPickerCoordinator.shared.startPicking(in: sender.representedObject as? WKWebView)
    }



    @objc private func inspectElementAction(_ sender: NSMenuItem) {
        guard let webView = sender.representedObject as? WKWebView else { return }
        if #available(macOS 13.3, *) {
            webView.isInspectable = true
        }
        if webView.responds(to: Selector(("_showInspector:"))) {
            webView.perform(Selector(("_showInspector:")), with: nil)
        } else if let inspector = (webView as AnyObject).value(forKey: "_inspector") as? AnyObject {
            if inspector.responds(to: Selector(("show"))) {
                inspector.perform(Selector(("show")))
            }
        } else {
            NSApp.sendAction(Selector(("showWebInspector:")), to: webView, from: nil)
        }
    }
}

extension ContextMenuManager: WKScriptMessageHandler {
    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        Task { @MainActor in
            guard let body = message.body as? [String: Any],
                  let text = body["selection"] as? String,
                  let webView = message.webView else { return }
            self.recordSelection(text, address: body["selectedAddress"] as? String, for: webView)
            if let link = body["link"] as? String, let browser = webView as? BrowserWebView {
                let url = URL(string: link)
                let scheme = url?.scheme?.lowercased()
                let image = (body["image"] as? String).flatMap(Self.imageURL)
                browser.contextMenuTarget = (scheme == "https" || scheme == "http" ? url : nil, image, .now)
            }
        }
    }

    private static func imageURL(_ text: String) -> URL? {
        guard let url = URL(string: text) else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https", "blob": return url
        case "data" where text.lowercased().hasPrefix("data:image/"): return url
        default: return nil
        }
    }
}
