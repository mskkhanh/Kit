import AppKit
import Combine
import WebKit

/// The one and only browser window.
///
/// Spaces and tabs switch inside it; the application never opens a second
/// browser window to change context.
@MainActor
final class BrowserWindowController: NSWindowController, NSMenuItemValidation {
    private(set) var session: BrowserSession
    private let content: WebContentViewController
    private let commandBar = CommandBar()
    private let boostCoordinator: BoostCoordinator
    private var archiveWindow: NSWindowController?
    /// Held while shown so it is not deallocated mid-display.
    private var siteSettingsPopover: NSPopover?
    private var shieldPopover: NSPopover?
    private var translationPopover: NSPopover?
    var quotePopover: NoteQuotePopover?
    var isChoosingNoteFolder = false
    /// Videos whose captions are being fetched or translated for Note.
    var videosBeingNoted: Set<URL> = []
    /// The screenshot editor, kept while it is open.
    private var readingListPopover: NSPopover?
    private var bookmarkManager: BookmarkManagerWindowController?
    private var isWindowFullScreen = false
    private var isZenMode = false
    /// The top bar's bookmark button, whose glyph follows the page.
    private weak var bookmarkButton: IconButton?
    /// Every button the top bar can show, before the layout picks and orders.
    private var topBarActions: [TopBarAction] = []
    /// The shortcut cheat sheet, kept while it is open.
    var cheatSheet: ShortcutCheatSheetWindowController?
    private var cancellables: Set<AnyCancellable> = []
    nonisolated(unsafe) private var notificationTokens: [NSObjectProtocol] = []

    init(session: BrowserSession, boostCoordinator: BoostCoordinator = .shared) {
        self.session = session
        self.boostCoordinator = boostCoordinator
        self.content = WebContentViewController(session: session)
        let window = BrowserWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = AppInfo.name
        window.appearance = NSAppearance(named: .darkAqua)
        window.acceptsMouseMovedEvents = true
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 720, height: 460)
        // System window tabs would sit alongside our own tabs and mean something
        // different. One window means one tab concept.
        window.tabbingMode = .disallowed

        super.init(window: window)
        window.delegate = self

        wireTopBar()
        wireCommandBar()
        window.contentViewController = content
        window.tabStrip = content.tabStrip
        window.onPointerDown = { [weak self] location in self?.commandBar.closeInlineIfOutside(location) }
        // While the command bar or tab overview is open the page may not take the keyboard:
        // a page that autofocuses a field would otherwise swallow the address or filter
        // being typed (see `BrowserWindow`).
        window.focusPolicy = { [weak self] responder in
            guard let self else { return true }
            if self.commandBar.isOpen {
                return !Self.isWebContent(responder)
            }
            return true
        }

        notificationTokens.append(NotificationCenter.default.addObserver(
            forName: .zenModeDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.setZenMode(Settings.shared.zenModeEnabled)
            }
        })
        notificationTokens.append(NotificationCenter.default.addObserver(
            forName: .browserLockStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if let window = self?.window {
                    BrowserLockManager.shared.attachOverlayIfNeeded(to: window)
                }
            }
        })
        refreshSpaceAppearance()
        setZenMode(Settings.shared.zenModeEnabled)

        content.onOpenBookmark = { [weak self] url in self?.open(stored: url) }
        ContextMenuManager.shared.onSearch = { [weak self] query, engine in
            guard let self, let url = engine.url(for: query) else { return }
            _ = self.session.newTab(url: url)
        }
        ContextMenuManager.shared.onCopyCleanLink = { [weak self] url in
            guard let self else { return }
            let cleaned = TrackingParameters.cleaned(url) ?? url
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cleaned.absoluteString, forType: .string)
            self.session.showToast?(Toast(
                symbolName: "link.badge.plus",
                message: "Clean link copied to clipboard",
                identity: "clean-link"
            ))
        }
        ContextMenuManager.shared.onAddToNote = { [weak self] webView in
            self?.addToNote(from: webView)
        }
        ContextMenuManager.shared.onOpenInNewTab = { [weak self] url, webView in
            guard let session = self?.session,
                  let source = session.allTabs.first(where: { $0.currentWebView === webView }) else { return }
            _ = session.tab(source, requestsOpenInNewTab: url, select: true, atEnd: false)
        }
        observeWindowState()
        observeTitle()

        // Size the window last: assigning `contentViewController` above resizes
        // it to the view's fitting size, so restoring or picking a frame any
        // earlier is immediately clobbered. Remember whatever size the user
        // settles on across launches; the very first launch has nothing saved,
        // and the fitting size is cramped, so open large -- most of the screen,
        // centred -- instead.
        if !window.setFrameUsingName("KylmoraMainWindow") {
            if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
                let width = min(visible.width - 160, 1600)
                let height = min(visible.height - 120, 1040)
                window.setContentSize(NSSize(width: width, height: height))
            }
            window.center()
        }
        window.setFrameAutosaveName("KylmoraMainWindow")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        if let window {
            BrowserLockManager.shared.attachOverlayIfNeeded(to: window)
        }
    }

    deinit {
        for token in notificationTokens { NotificationCenter.default.removeObserver(token) }
    }

    required init?(coder: NSCoder) {
        fatalError("BrowserWindowController is created in code only")
    }

    /// Puts the buttons the layout asks for on the bar, in its order.
    func applyToolbarLayout() {
        let bar = content.topBar
        bar.setActions(Settings.shared.toolbarLayout.arrange(topBarActions, label: \.label))
        bookmarkButton = bar.actionButton(labelled: "Add Bookmark") as? IconButton
        content.updateTopBar()
    }

    /// The top bar repeats commands the menu already owns, so it calls the same
    /// methods rather than reaching into the session a second way.
    private func wireTopBar() {
        let bar = content.topBar
        let downloads = DownloadManager.shared
        downloads.listAnchor = { [weak button = bar.downloadsButton] in button }
        bar.downloadsButton.bind(to: downloads)
        bar.backButton.setClickHandler { [weak self] in self?.goBack(nil) }
        bar.forwardButton.setClickHandler { [weak self] in self?.goForward(nil) }
        bar.addressField.onBeginEditing = { [weak self] in self?.focusAddressField() ?? false }
        bar.addressField.onFinishEditing = { [weak self] in self?.commandBar.close() }
        bar.addressField.onOpenPageMenu = { [weak self] anchor in self?.showPageMenu(from: anchor) }
        let actions = [
            TopBarAction(symbolName: ToolbarLayout.addToNoteSymbol, label: "Add to Note") { [weak self] in
                self?.addActivePageToNote(nil)
            },
            TopBarAction(symbolName: "checkmark.shield.fill", label: "Shield") { [weak self] in
                self?.showShieldPopover()
            },
            TopBarAction(symbolName: "translate", label: "Translate Page") { [weak self] in
                self?.toggleTranslationPopover(nil)
            },
            TopBarAction(symbolName: "doc.plaintext", label: "Reader Mode") { [weak self] in
                self?.toggleReaderMode(nil)
            },
            TopBarAction(symbolName: "eyeglasses", label: "Reading List") { [weak self] in
                self?.toggleReadingListPopover(nil)
            },
            TopBarAction(symbolName: "gearshape.fill", label: "Site Settings") { [weak self] in
                self?.showSiteSettings()
            },
            TopBarAction(symbolName: "square.and.arrow.up", label: "Share") { [weak self] in
                self?.shareCurrentPage()
            },
            TopBarAction(symbolName: "magnifyingglass", label: "Find in Page") { [weak self] in
                self?.performFind(nil)
            },
            TopBarAction(symbolName: "bookmark", label: "Add Bookmark") { [weak self] in
                self?.saveBookmark(nil)
            }
        ]
        topBarActions = actions
        applyToolbarLayout()
        notificationTokens.append(NotificationCenter.default.addObserver(forName: .toolbarLayoutDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyToolbarLayout() }
        })
    }

    private var pageActionAnchor: NSView? {
        let address = content.topBar.addressField
        return address.pageMenuButton.isHidden ? address : address.pageMenuButton
    }

    private func showPageMenu(from anchor: NSView) {
        guard let menu = makePageMenu() else { return }
        let y = anchor.isFlipped ? anchor.bounds.maxY + 4 : anchor.bounds.minY - 4
        menu.popUp(positioning: nil, at: NSPoint(x: anchor.bounds.minX, y: y), in: anchor)
    }

    func makePageMenu() -> NSMenu? {
        guard let tab = session.activeTab, !tab.showsStartPage else { return nil }
        let url = tab.displayURL
        let menu = NSMenu()
        func add(_ title: String, symbol: String, action: Selector?) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            return item
        }

        if let isDark = boostCoordinator.websiteDarkMode(for: url) {
            let darkMode = add("Dark Mode for This Website", symbol: isDark ? "moon.fill" : "moon",
                               action: #selector(toggleDarkModeFromMenu(_:)))
            darkMode.state = isDark ? .on : .off
        }
        _ = add("Reader Mode", symbol: "doc.plaintext", action: #selector(toggleReaderMode(_:)))
        if WebsiteBlocks.host(for: url) != nil {
            let block = add("Block This Website", symbol: tab.isWebsiteBlocked ? "lock.fill" : "lock", action: nil)
            block.submenu = makeBlockMenu(for: url, blocked: tab.isWebsiteBlocked)
        }
        menu.addItem(.separator())
        _ = add("Copy Address", symbol: "doc.on.doc", action: #selector(copyCurrentURL(_:)))
        _ = add("Find in Page", symbol: "magnifyingglass", action: #selector(performFind(_:)))
        _ = add("Website Settings", symbol: "gearshape", action: #selector(showSiteSettingsFromMenu))
        if WebsiteData.host(for: url) != nil {
            _ = add("Clear Website Data and History…", symbol: "trash", action: #selector(confirmClearWebsiteData(_:)))
        }
        let more = NSMenuItem(title: "More Page Actions", action: nil, keyEquivalent: "")
        more.submenu = makeMorePageActions(for: tab)
        menu.addItem(more)
        return menu
    }

    private func makeBlockMenu(for url: URL, blocked: Bool) -> NSMenu {
        let menu = NSMenu()
        let now = menu.addItem(withTitle: blocked ? "Unblock This Website" : "Block Now",
                               action: blocked ? #selector(toggleWebsiteBlock(_:)) : #selector(blockCurrentWebsite(_:)),
                               keyEquivalent: "")
        now.target = self
        now.representedObject = url
        if !blocked, ShortcutManager.shared.secondKey(for: "block-website") == nil,
           let shortcut = ShortcutManager.shared.effectiveShortcut(for: "block-website") {
            now.keyEquivalent = shortcut.key
            now.keyEquivalentModifierMask = shortcut.modifiers
        }
        menu.addItem(.separator())

        let currentDelay = WebsiteBlocks.shared.delay(for: url)
        for delay in WebsiteBlocks.Delay.allCases {
            let item = menu.addItem(withTitle: delay.title, action: #selector(setWebsiteBlockDelay(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.tag = delay.rawValue
            item.state = currentDelay == delay ? .on : .off
        }
        menu.addItem(.separator())
        let off = menu.addItem(withTitle: "Off", action: #selector(setWebsiteBlockDelay(_:)), keyEquivalent: "")
        off.target = self
        off.representedObject = url
        off.state = currentDelay == nil ? .on : .off
        return menu
    }

    @objc private func toggleWebsiteBlock(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        WebsiteBlocks.shared.toggle(url)
    }

    @objc func blockCurrentWebsite(_ sender: Any?) {
        _ = blockWebsite(at: (sender as? NSMenuItem)?.representedObject as? URL)
    }

    func blockWebsite(at menuURL: URL? = nil) -> Bool {
        guard !BrowserLockManager.shared.isLocked,
              let url = menuURL ?? session.activeTab?.displayURL else { return false }
        return WebsiteBlocks.shared.block(url)
    }

    @objc private func setWebsiteBlockDelay(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        WebsiteBlocks.shared.setDelay(WebsiteBlocks.Delay(rawValue: sender.tag), for: url)
        content.updateTopBar()
    }

    @objc private func confirmClearWebsiteData(_ sender: Any?) {
        guard let window, let tab = session.activeTab, let host = WebsiteData.host(for: tab.displayURL) else { return }
        let identity = tab.identity
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear data for \(host)?"
        alert.informativeText = identity.isPrivate
            ? "This clears this website’s cache, cookies and stored data in this private session. You may be signed out."
            : "This clears this website’s visits, cache, cookies and stored data in Kit. You may be signed out."
        let clear = alert.addButton(withTitle: "Clear Data")
        clear.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            Task {
                guard await self.session.clearWebsiteDataAndHistory(for: host, from: identity) else { return }
                if let tab = self.session.activeTab {
                    self.content.refreshStartPage(for: tab)
                }
                self.session.showToast?(Toast(symbolName: "checkmark", message: "Cleared data for \(host)",
                                              identity: "clear-website-\(host)"))
            }
        }
    }

    private func makeMorePageActions(for tab: Tab) -> NSMenu {
        let url = tab.displayURL
        let menu = NSMenu()
        let domainReader = NSMenuItem(title: "Always Use Reader on This Domain", action: #selector(toggleDomainReaderMode(_:)), keyEquivalent: "")
        domainReader.target = self
        domainReader.state = SiteSettings.shared.resolve(.readerMode, for: url) == "on" ? .on : .off
        menu.addItem(domainReader)

        let addReadingList = NSMenuItem(title: "Add to Reading List", action: #selector(addToReadingList(_:)), keyEquivalent: "")
        addReadingList.target = self
        menu.addItem(addReadingList)

        let showReadingList = NSMenuItem(title: "Show Reading List\u{2026}", action: #selector(toggleReadingListPopover(_:)), keyEquivalent: "")
        showReadingList.target = self
        menu.addItem(showReadingList)

        menu.addItem(.separator())

        let engine = Settings.shared.searchEngine
        let searchItem = NSMenuItem(title: "Search engine \u{2014} \(engine.name)", action: nil, keyEquivalent: "")
        let searchSub = NSMenu()
        for candidate in Settings.shared.searchEngines {
            let item = NSMenuItem(title: candidate.name, action: #selector(selectSearchEngine(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = candidate.id
            item.state = candidate.id == engine.id ? .on : .off
            searchSub.addItem(item)
        }
        searchItem.submenu = searchSub
        menu.addItem(searchItem)

        menu.addItem(.separator())

        let currentZoom = Double(tab.currentWebView?.pageZoom ?? SiteSettings.shared.pageZoom(for: url))
        let currentPercent = Int((currentZoom * 100).rounded())
        let zoomItem = NSMenuItem(title: "Zoom \u{2014} \(currentPercent)%", action: nil, keyEquivalent: "")
        let zoomSub = NSMenu()
        for step in Self.zoomSteps {
            let percent = Int(((Double(step) ?? 1) * 100).rounded())
            let item = NSMenuItem(title: "\(percent)%", action: #selector(selectZoom(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = step
            item.state = percent == currentPercent ? .on : .off
            zoomSub.addItem(item)
        }
        zoomItem.submenu = zoomSub
        menu.addItem(zoomItem)

        menu.addItem(.separator())

        let boostItem = NSMenuItem(title: "Boost This Site\u{2026}", action: #selector(openBoostEditorFromMenu(_:)), keyEquivalent: "")
        boostItem.target = self
        menu.addItem(boostItem)

        if let host = url.host() {
            let darkMode = NSMenuItem(title: "Dark Mode for This Website", action: nil, keyEquivalent: "")
            let choices = NSMenu(title: "Dark Mode for This Website")
            let current = SiteSettings.shared.resolve(.darkMode, for: url)
            for option in SiteSettingCategory.darkMode.options {
                let item = NSMenuItem(title: option.title, action: #selector(setWebsiteDarkMode(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [host, option.id]
                item.state = option.id == current ? .on : .off
                choices.addItem(item)
            }
            darkMode.submenu = choices
            menu.addItem(darkMode)
        }

        menu.addItem(.separator())

        let translateItem = NSMenuItem(title: "Translate Page\u{2026}", action: #selector(toggleTranslationPopover(_:)), keyEquivalent: "t")
        translateItem.keyEquivalentModifierMask = [.command, .option]
        translateItem.target = self
        menu.addItem(translateItem)

        if PageTranslator.shared.state(for: tab.id).isTranslated {
            let restoreItem = NSMenuItem(title: "Show Original Page", action: #selector(restoreOriginalActivePage(_:)), keyEquivalent: "")
            restoreItem.target = self
            menu.addItem(restoreItem)
        }

        return menu
    }

    @objc func toggleReaderMode(_ sender: Any?) {
        guard let webView = session.activeTab?.currentWebView else { return }
        ReaderModeController.shared.toggleReader(in: webView)
    }

    @objc func toggleDomainReaderMode(_ sender: Any?) {
        guard let url = session.activeTab?.displayURL, let host = url.host() else { return }
        let now = SiteSettings.shared.resolve(.readerMode, for: url)
        let newSetting = now == "on" ? "off" : "on"
        SiteSettings.shared.update { $0.set(newSetting, for: host, in: .readerMode) }
        session.showToast?(Toast(
            symbolName: "doc.plaintext",
            message: newSetting == "on" ? "Always use Reader on \(host)" : "Reader not forced on \(host)",
            identity: "reader-mode-domain"
        ))
    }

    @objc func addToReadingList(_ sender: Any?) {
        guard let tab = session.activeTab else { return }
        let url = tab.displayURL
        let title = tab.displayTitle
        ReadingListStore.shared.add(url: url, title: title)
        session.showToast?(Toast(
            symbolName: "eyeglasses",
            message: "Added to Reading List",
            identity: "reading-list-added"
        ))
    }

    @objc func toggleReadingListPopover(_ sender: Any?) {
        if let pop = readingListPopover, pop.isShown {
            pop.performClose(nil)
            readingListPopover = nil
            return
        }
        guard let anchor = content.topBar.actionButton(labelled: "Reading List") ?? pageActionAnchor else { return }
        let popover = ReadingListPopover(session: session)
        readingListPopover = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }


    @objc private func togglePageReaderMode() {
        toggleReaderMode(nil)
    }

    @objc private func selectSearchEngine(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let engine = Settings.shared.searchEngines.first(where: { $0.id == id }) else { return }
        Settings.shared.searchEngine = engine
    }

    @objc private func selectZoom(_ sender: NSMenuItem) {
        guard let step = sender.representedObject as? String else { return }
        session.activeTab?.setPageZoom(step)
    }

    @objc private func showSiteSettingsFromMenu() { showSiteSettings() }

    /// The per-site settings for the current page, in a popover off the gear.
    private func showSiteSettings() {
        guard let url = session.activeTab?.displayURL, url.host() != nil,
              let anchor = content.topBar.actionButton(labelled: "Site Settings") else { return }
        let controller = SiteSettingsPopover(url: url)
        controller.onApply = { [weak self] in self?.session.activeTab?.reload() }
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        siteSettingsPopover = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    // MARK: - Content Blocking & Element Picker

    @objc func showShieldPopover() {
        guard let tab = session.activeTab, let anchor = content.topBar.actionButton(labelled: "Shield") else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        let shieldVC = ShieldPopoverViewController(
            url: tab.displayURL,
            webView: tab.currentWebView,
            onReload: { [weak tab] in tab?.reload() },
            onBlockElement: { [weak self, weak tab] in
                guard let self, let webView = tab?.currentWebView else { return }
                self.startElementPicker(in: webView)
            },
            onShowHiddenElements: { [weak self, weak tab, weak popover] in
                guard let self, let tab, let popover else { return }
                popover.contentViewController = HiddenElementsViewController(url: tab.displayURL) { [weak self, weak popover] in
                    popover?.close()
                    self?.showShieldPopover()
                }
            },
            onOpenSettings: { [weak self] in
                self?.showAdvancedBlockingSettings()
            }
        )
        popover.contentViewController = shieldVC
        shieldPopover = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    // MARK: - Translation

    @objc func toggleTranslationPopover(_ sender: Any?) {
        if let pop = translationPopover, pop.isShown {
            pop.performClose(nil)
            translationPopover = nil
            return
        }
        guard let tab = session.activeTab,
              let anchor = content.topBar.actionButton(labelled: "Translate Page") ?? pageActionAnchor else {
            return
        }
        showTranslationPopover(for: tab, relativeTo: anchor)
    }

    func showTranslationPopover(for tab: Tab, relativeTo anchor: NSView) {
        let popover = NSPopover()
        popover.behavior = .transient
        let transVC = TranslationPopoverViewController(
            tab: tab,
            onTranslate: { [weak self, weak popover] targetLang in
                guard let self, let webView = tab.currentWebView else { return }
                Task {
                    _ = try? await PageTranslator.shared.translatePage(in: webView, for: tab.id, targetLanguage: targetLang)
                    self.content.updateTopBar()
                    (popover?.contentViewController as? TranslationPopoverViewController)?.refresh()
                }
            },
            onRestore: { [weak self, weak popover] in
                guard let self, let webView = tab.currentWebView else { return }
                Task {
                    _ = await PageTranslator.shared.restoreOriginal(in: webView, for: tab.id)
                    self.content.updateTopBar()
                    (popover?.contentViewController as? TranslationPopoverViewController)?.refresh()
                }
            }
        )
        popover.contentViewController = transVC
        translationPopover = popover
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        if let webView = tab.currentWebView {
            Task { [weak transVC] in
                _ = await PageTranslator.shared.detectLanguage(in: webView, for: tab.id)
                transVC?.refresh()
            }
        }
    }

    @objc func translateActivePage(_ sender: Any?) {
        guard let tab = session.activeTab, let webView = tab.currentWebView else { return }
        Task {
            _ = try? await PageTranslator.shared.translatePage(in: webView, for: tab.id)
            self.content.updateTopBar()
        }
    }

    @objc func restoreOriginalActivePage(_ sender: Any?) {
        guard let tab = session.activeTab, let webView = tab.currentWebView else { return }
        Task {
            _ = await PageTranslator.shared.restoreOriginal(in: webView, for: tab.id)
            self.content.updateTopBar()
        }
    }

    @objc func startElementPickerFromMenu(_ sender: Any?) {
        startElementPicker()
    }

    func startElementPicker() {
        guard let tab = session.activeTab, let webView = tab.currentWebView else { return }
        startElementPicker(in: webView)
    }

    func startElementPicker(in webView: WKWebView) {
        ElementPickerCoordinator.shared.startPicking(in: webView)
    }

    @objc func toggleContentBlockingFromMenu(_ sender: Any?) {
        toggleCurrentSiteContentBlocking()
    }

    func toggleCurrentSiteContentBlocking() {
        guard let tab = session.activeTab, let host = tab.displayURL.host() else { return }
        let url = tab.displayURL
        let current = SiteSettings.shared.blocksContent(for: url)
        let normalizedHost = SiteSettings.normalise(host)
        SiteSettings.shared.update {
            $0.set(current ? "off" : "on", for: normalizedHost, in: .contentBlockers)
        }
        if let controller = tab.currentWebView?.configuration.userContentController {
            ContentBlocker.shared.applySiteChoice(for: url, to: controller)
        }
        content.updateTopBar()
    }

    func showAdvancedBlockingSettings() {
        let blockerVC = AdvancedBlockingViewController()
        content.presentAsSheet(blockerVC)
    }

    @objc func openBoostEditorFromMenu(_ sender: Any?) {
        openBoostEditor()
    }

    func openBoostEditor() {
        guard let tab = session.activeTab,
              let host = tab.displayURL.host?.lowercased(),
              let webView = tab.currentWebView else { return }
        let editor = BoostEditorViewController(host: host, webView: webView)
        content.presentAsSheet(editor)
    }

    @objc func toggleDarkModeFromMenu(_ sender: Any?) {
        toggleDarkModeForCurrentSite()
    }

    @objc private func setWebsiteDarkMode(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? [String], choice.count == 2 else { return }
        SiteSettings.shared.update { $0.set(choice[1], for: choice[0], in: .darkMode) }
    }

    func toggleDarkModeForCurrentSite() {
        boostCoordinator.toggleWebsiteDarkMode(for: session.activeTab?.displayURL)
    }

    var urlPasteboard: NSPasteboard = .general

    @objc func copyCurrentURL(_ sender: Any?) {
        guard let url = session.activeTab?.displayURL else { return }
        urlPasteboard.clearContents()
        urlPasteboard.setString(url.absoluteString, forType: .string)
    }

    @objc func togglePinActiveTab(_ sender: Any?) {
        guard let tab = session.activeTab else { return }
        if let site = session.activeSpace.pinnedSites.first(where: { $0.id == tab.pinnedSiteID || $0.matches(tab.url) }) {
            session.removePinnedSite(site)
        } else {
            session.pin(tab)
        }
    }

    @objc func duplicateActiveTab(_ sender: Any?) {
        guard let tab = session.activeTab else { return }
        _ = session.duplicate(tab)
    }

    /// The macOS share sheet for the current page, hung off the share button.
    private func shareCurrentPage() {
        guard let url = session.activeTab?.displayURL,
              let anchor = content.topBar.actionButton(labelled: "Share") else { return }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    /// The zoom steps the Websites pane offers, so the browser commands and the
    /// per-site setting speak the same language.
    private static let zoomSteps = ["0.5", "0.75", "0.85", "1", "1.15", "1.25", "1.5", "1.75", "2", "2.5", "3"]

    /// Zooms the page one step out (`-1`) or in (`+1`) from wherever it is, and
    /// remembers it for the site so a reload or a return keeps it.
    private func stepZoom(by step: Int) {
        guard let tab = session.activeTab else { return }
        let steps = Self.zoomSteps
        let current = Double(tab.currentWebView?.pageZoom ?? SiteSettings.shared.pageZoom(for: tab.url))
        let nearest = steps.enumerated().min {
            abs((Double($0.element) ?? 1) - current) < abs((Double($1.element) ?? 1) - current)
        }?.offset ?? (steps.firstIndex(of: "1") ?? 0)
        let index = min(max(nearest + step, 0), steps.count - 1)
        tab.setPageZoom(steps[index])
    }

    private func resetZoom() {
        session.activeTab?.setPageZoom("1")
    }

    @objc func zoomIn(_ sender: Any?) {
        stepZoom(by: 1)
    }

    @objc func zoomOut(_ sender: Any?) {
        stepZoom(by: -1)
    }

    /// The command bar is Kit's omnibox. It never sees
    /// the session: it is given a provider that ranks values and a handler that
    /// performs one.
    private func wireCommandBar() {
        commandBar.install(in: content.view)
        commandBar.onCloseInline = { [weak self] in self?.content.showsToolbarForAddressEditing = false }

        commandBar.searchEngineProvider = { [weak self] in
            guard let self else { return .duckDuckGo }
            return self.session.searchEngine(for: self.session.activeSpace)
        }
        commandBar.onRemoveHistorySuggestion = { [weak self] url in
            guard let self else { return }
            await self.session.removeHistorySuggestion(url)
            if let tab = self.session.activeTab {
                self.content.refreshStartPage(for: tab)
            }
        }
        commandBar.resultsProvider = { [weak self] query, websiteOnly in
            guard let self else { return [] }
            let settings = Settings.shared
            let sources = settings.suggestionSources
            let history = sources.history ? await self.session.historySuggestions(matching: query, limit: 12) : []
            let activeID = self.session.activeTab?.id
            let engine = self.session.searchEngine(for: self.session.activeSpace)
            let search = engine.url(for: query.trimmingCharacters(in: .whitespacesAndNewlines))
                .map { SearchCandidate(engineName: engine.name, url: $0) }

            let allTabs: [TabCandidate] = self.session.spaces.flatMap { space in
                space.tabs.map { tab in
                    TabCandidate(
                        id: tab.id,
                        title: tab.displayTitle,
                        address: AddressFormatter.display(tab.url),
                        url: tab.url,
                        isActive: tab.id == activeID,
                        spaceName: self.session.usesSingleBrowsingCollection ? nil : space.name
                    )
                }
            }

            let spaces: [SpaceCandidate] = self.session.spaces.map { space in
                SpaceCandidate(
                    id: space.id,
                    name: space.name,
                    isActive: space.id == self.session.activeSpace.id,
                    tabCount: space.tabs.count
                )
            }

            let commands = websiteOnly ? [] : CommandCatalog.all

            return CommandRanker.rank(
                query: query,
                tabs: allTabs,
                spaces: spaces,
                commands: commands,
                history: history.map {
                    HistoryCandidate(
                        url: $0.url,
                        title: $0.title,
                        key: $0.key,
                        visitCount: $0.visitCount
                    )
                },
                bookmarks: self.session.bookmarks.map {
                    BookmarkCandidate(url: $0.url, title: $0.title, key: AddressFormatter.display($0.url))
                },
                search: search,
                sources: CommandSources(
                    openTabs: sources.openTabs,
                    spaces: !websiteOnly && !self.session.usesSingleBrowsingCollection,
                    commands: !websiteOnly,
                    history: sources.history,
                    bookmarks: sources.bookmarks,
                    searchEngine: sources.searchEngine,
                    topHits: sources.topHits
                ),
                blockedWebsiteHosts: WebsiteBlocks.shared.hosts,
                preferredAddress: settings.addressShortcut(for: query)
            )
        }

        commandBar.onRun = { [weak self] action in
            guard let self else { return }
            switch action {
            case .switchToTab(let id):
                // A tab in another space needs that space selected first;
                // `selectTab` only looks inside the active one.
                guard let space = self.session.spaces.first(where: { space in
                    space.tabs.contains { $0.id == id }
                }), let tab = space.tabs.first(where: { $0.id == id }) else { return }
                self.session.selectSpace(space)
                self.session.selectTab(tab)
            case .switchToSpace(let id):
                guard !self.session.usesSingleBrowsingCollection, let space = self.session.spaces.first(where: { $0.id == id }) else { return }
                self.session.selectSpace(space)
            case .runCommand(let commandId):
                self.executeCommand(commandId)
            case .openURL(let url):
                if self.commandBar.isNewTabMode {
                    self.session.newTab(url: url)
                } else if let tab = self.session.activeTab {
                    tab.load(url)
                } else {
                    self.session.newTab(url: url)
                }
            }
        }
    }

    /// The window title follows the visible page, which is what Mission Control
    /// and the Window menu show. The bookmark button follows it too.
    private func observeTitle() {
        session.changes
            .sink { [weak self] change in
                guard let self else { return }
                switch change {
                case .activeTab:
                    self.updateTitle()
                    self.refreshSpaceColors()
                    if self.session.activeTab == nil { self.openStartTabIfEmpty() }
                case .tabs:
                    self.updateTitle()
                case .spaces:
                    self.updateTitle()
                    // A live edit to the front space -- its appearance, wash,
                    // theme-color or border, from the Spaces settings pane --
                    // arrives as `.spaces` with no space switch, so the window
                    // is repainted here the way the switch path does. Without
                    // this the change does not show until the next switch.
                    self.refreshSpaceAppearance()
                case .tab(let tab):
                    if tab.id == self.session.activeTab?.id {
                        self.updateTitle()
                        self.refreshSpaceColors()
                    }
                case .bookmarks:
                    self.updateBookmarkButton()
                case .structure:
                    break
                }
            }
            .store(in: &cancellables)
        updateTitle()
    }

    private func updateTitle() {
        window?.title = session.activeTab?.displayTitle ?? AppInfo.name
        updateBookmarkButton()
    }

    /// A filled bookmark on a page that is bookmarked, the outline on one that
    /// is not: the button says which of its two jobs a click does.
    private func updateBookmarkButton() {
        let bookmarked = session.activeTabIsBookmarked
        bookmarkButton?.setSymbol(
            bookmarked ? "bookmark.fill" : "bookmark",
            label: bookmarked ? "Remove Bookmark" : "Add Bookmark"
        )
    }

    /// Whether a responder is the page: a web view or anything inside one.
    private static func isWebContent(_ responder: NSResponder?) -> Bool {
        var view = responder as? NSView
        while let current = view {
            if current is WKWebView { return true }
            view = current.superview
        }
        return false
    }

    // MARK: - Menu actions

    @objc func toggleArchive(_ sender: Any?) {
        if let archiveWindow, archiveWindow.window?.isVisible == true {
            archiveWindow.close()
            return
        }

        let controller = ArchiveViewController(session: session)
        let archive = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 400),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        archive.title = "Tab Archive"
        archive.contentViewController = controller
        archive.contentMinSize = NSSize(width: 360, height: 240)
        archive.setContentSize(NSSize(width: 560, height: 400))
        archive.center()
        let windowController = NSWindowController(window: archive)
        archiveWindow = windowController
        windowController.showWindow(nil)
        archive.makeKeyAndOrderFront(nil)
    }

    // MARK: - Command bar

    @objc func openCommandBar(_ sender: Any?) {
        commandBar.toggle()
    }

    @objc func openLocation(_ sender: Any?) {
        if commandBar.isOpen {
            commandBar.toggle()
        } else {
            let initialText = session.activeTab.map { $0.showsStartPage ? "" : AddressFormatter.display($0.url) } ?? ""
            commandBar.open(text: initialText, openInNewTab: false)
        }
    }

    @objc func toggleZenMode(_ sender: Any?) {
        setZenMode(!isZenMode)
    }

    private func setZenMode(_ enabled: Bool) {
        guard enabled != isZenMode else { return }
        isZenMode = enabled
        if Settings.shared.zenModeEnabled != enabled {
            Settings.shared.zenModeEnabled = enabled
        }
        updateToolbarVisibility()
    }

    override func cancelOperation(_ sender: Any?) {
        // AppKit declares this key binding without a superclass implementation.
        if isZenMode {
            setZenMode(false)
        }
    }

    private func updateToolbarVisibility() {
        let hidesInFullScreen = isWindowFullScreen && !session.activeSpace.look.alwaysShowsToolbarInFullScreen
        content.setToolbarVisibility(hidden: isZenMode, automaticallyHides: hidesInFullScreen)
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(button)?.isHidden = true
        }
    }

    private func refreshSpaceAppearance() {
        let space = session.activeSpace
        refreshSpaceColors()
        content.setOpaque(isWindowFullScreen && space.look.isOpaqueInFullScreen)
        updateToolbarVisibility()
    }

    private func refreshSpaceColors() {
        let space = session.activeSpace
        let wash = space.wash(for: space.activeTab)
        let gradient = space.washGradient(for: space.activeTab)
        content.spaceWash = wash
        content.spaceGradient = gradient
    }

    private func observeWindowState() {
        guard let window else { return }
        for (name, active) in [
            (NSWindow.didEnterFullScreenNotification, true),
            (NSWindow.didExitFullScreenNotification, false)
        ] {
            notificationTokens.append(NotificationCenter.default.addObserver(
                forName: name, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isWindowFullScreen = active
                    self.refreshSpaceAppearance()
                }
            })
        }
    }


    @objc func reopenClosedTab(_ sender: Any?) {
        session.reopenClosedTab()
    }

    @objc func reopenClosedTabFromMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID {
            session.reopenClosedTab(id: id)
        } else {
            session.reopenClosedTab()
        }
    }

    @objc func reopenClosedWindowFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        session.reopenClosedWindow(id: id)
    }

    @objc func reopenAllClosedTabs(_ sender: Any?) {
        session.reopenAllClosedTabs()
    }

    @objc func clearRecentlyClosed(_ sender: Any?) {
        session.clearRecentlyClosed()
    }

    @objc func newTab(_ sender: Any?) {
        commandBar.close()
        session.newTab()
        focusAddressField()
    }

    /// Closing the last tab lands where Cmd-T does. Deferred, so a sweep over
    /// many tabs, or a close that is followed by a replacement tab, finishes
    /// first.
    private func openStartTabIfEmpty() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.session.activeTab == nil else { return }
            self.newTab(nil)
        }
    }

    @discardableResult
    private func focusAddressField() -> Bool {
        commandBar.close()
        content.showsToolbarForAddressEditing = true
        content.view.layoutSubtreeIfNeeded()
        let focused = commandBar.openInline(in: content.topBar.addressField)
        if !focused { content.showsToolbarForAddressEditing = false }
        return focused
    }
    @objc func closeTab(_ sender: Any?) {
        guard let tab = session.activeTab else { return }
        // The mis-hit Cmd-W is exactly what the lock is for, so this is the
        // path that has to say something rather than appear to do nothing.
        guard !tab.isLocked else { return session.reportCloseRefused(tab) }
        // Closing a lone start page would only open another one.
        if tab.showsStartPage, session.activeSpace.tabs.count == 1 {
            focusAddressField()
            return
        }
        guard TabClosing.confirm(closing: tab) else { return }
        session.closeTab(tab)
    }

    @objc func closeAllTabsInCurrentSpace(_ sender: Any?) {
        session.closeAllTabs(in: session.activeSpace)
    }

    @objc func togglePictureInPicture(_ sender: Any?) {
        guard let tab = session.activeTab else { return }
        if tab.isInPictureInPicture {
            tab.exitPictureInPicture()
        } else {
            tab.requestPictureInPicture()
        }
    }

    @objc func toggleMuteActiveTab(_ sender: Any?) {
        session.activeTab?.toggleMute()
    }

    @objc func toggleNativeVideoPlayer(_ sender: Any?) {
        guard let url = session.activeTab?.url, let host = url.host() else { return }
        let current = SiteSettings.shared.usesNativeVideoPlayer(for: url)
        let next = current ? "off" : "on"
        SiteSettings.shared.update { $0.set(next, for: host, in: .nativeVideoPlayer) }
        session.showToast?(Toast(
            symbolName: "play.rectangle",
            message: next == "on" ? "Native Video Player enabled for \(host)" : "Native Video Player disabled for \(host)",
            identity: "native-video-\(host)"
        ))
    }

    @objc func toggleAntiFingerprinting(_ sender: Any?) {
        guard let url = session.activeTab?.url, let host = url.host() else {
            Settings.shared.antiFingerprintingEnabled.toggle()
            let enabled = Settings.shared.antiFingerprintingEnabled
            session.showToast?(Toast(
                symbolName: enabled ? "shield.lefthalf.filled" : "shield.slash",
                message: enabled ? "Anti-Fingerprinting protection enabled globally" : "Anti-Fingerprinting protection disabled globally",
                identity: "anti-fingerprinting-global"
            ))
            return
        }
        let current = SiteSettings.shared.usesAntiFingerprinting(for: url)
        let next = current ? "off" : "on"
        SiteSettings.shared.update { $0.set(next, for: host, in: .antiFingerprinting) }
        session.showToast?(Toast(
            symbolName: next == "on" ? "shield.lefthalf.filled" : "shield.slash",
            message: next == "on" ? "Anti-Fingerprinting enabled for \(host)" : "Anti-Fingerprinting disabled for \(host)",
            identity: "anti-fingerprinting-\(host)"
        ))
    }

    @objc func showWebInspector(_ sender: Any?) {
        guard let tab = session.activeTab else { return }
        tab.showWebInspector()
    }

    @objc func showJavaScriptConsole(_ sender: Any?) {
        guard let tab = session.activeTab else { return }
        tab.showJavaScriptConsole()
    }

    @objc func inspectElement(_ sender: Any?) {
        guard let tab = session.activeTab else { return }
        tab.showWebInspector()
    }


    @objc func emptyCaches(_ sender: Any?) {
        let types = WKWebsiteDataStore.allWebsiteDataTypes().filter { $0.contains("DiskCache") || $0.contains("MemoryCache") }
        WKWebsiteDataStore.default().removeData(ofTypes: Set(types), modifiedSince: .distantPast) { [weak self] in
            Task { @MainActor in
                self?.session.activeTab?.reload()
            }
        }
    }

    @objc func reloadPage(_ sender: Any?) { session.activeTab?.reload() }
    @objc func stopLoading(_ sender: Any?) { session.activeTab?.stopLoading() }
    @objc func performFind(_ sender: Any?) { content.showFind() }
    @objc func findNext(_ sender: Any?) { content.findNext() }
    @objc func findPrevious(_ sender: Any?) { content.findPrevious() }
    @objc func goBack(_ sender: Any?) { session.activeTab?.goBack() }
    @objc func goForward(_ sender: Any?) { session.activeTab?.goForward() }
    @objc func selectNextTab(_ sender: Any?) { session.selectTab(offsetBy: 1) }
    @objc func selectPreviousTab(_ sender: Any?) { session.selectTab(offsetBy: -1) }

    @objc func captureVisibleArea(_ sender: Any?) {
        performScreenshot(scope: .visible, destination: .saveToDownloads())
    }

    @objc func copyVisibleAreaToClipboard(_ sender: Any?) {
        performScreenshot(scope: .visible, destination: .copyToClipboard)
    }

    @objc func captureFullPage(_ sender: Any?) {
        performScreenshot(scope: .fullPage, destination: .saveToDownloads())
    }

    @objc func copyFullPageToClipboard(_ sender: Any?) {
        performScreenshot(scope: .fullPage, destination: .copyToClipboard)
    }

    func performScreenshot(scope: ScreenshotScope, destination: ScreenshotDestination) {
        guard let tab = session.activeTab, let webView = tab.currentWebView else { return }
        ScreenshotService.flashFeedback(in: webView)
        ScreenshotService.playShutterSound()

        Task { @MainActor in
            do {
                let image = try await ScreenshotService.capture(webView: webView, scope: scope)
                switch destination {
                case .saveToDownloads(let customDir):
                    let fileURL = try ScreenshotService.saveImageToDownloads(
                        image: image,
                        tabTitle: tab.displayTitle,
                        url: tab.url,
                        customDirectory: customDir
                    )
                    session.showToast?(Toast(
                        symbolName: "camera.fill",
                        message: scope == .fullPage ? "Full page screenshot saved to Downloads" : "Screenshot saved to Downloads",
                        action: Toast.Action(title: "Show") {
                            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                        }
                    ))
                case .copyToClipboard:
                    ScreenshotService.copyImageToClipboard(image: image)
                    session.showToast?(Toast(
                        symbolName: "doc.on.clipboard.fill",
                        message: scope == .fullPage ? "Full page screenshot copied to clipboard" : "Screenshot copied to clipboard"
                    ))
                }
            } catch {
                session.showToast?(Toast(
                    symbolName: "exclamationmark.triangle",
                    message: "Could not capture screenshot"
                ))
            }
        }
    }

    private func executeCommand(_ id: String) {
        switch id {
        case "capture-visible-area":
            captureVisibleArea(nil)
        case "copy-visible-area":
            copyVisibleAreaToClipboard(nil)
        case "capture-full-page":
            captureFullPage(nil)
        case "copy-full-page":
            copyFullPageToClipboard(nil)
        case "lock-browser":
            BrowserLockManager.shared.lock(animated: true)
        case "pip-video":
            togglePictureInPicture(nil)
        case "toggle-mute-tab":
            toggleMuteActiveTab(nil)
        case "toggle-native-video":
            toggleNativeVideoPlayer(nil)
        case "toggle-anti-fingerprinting":
            toggleAntiFingerprinting(nil)
        case "show-web-inspector":
            showWebInspector(nil)
        case "show-js-console":
            showJavaScriptConsole(nil)
        case "inspect-element":
            inspectElement(nil)
        case "empty-caches":
            emptyCaches(nil)
        case "new-tab":
            newTab(nil)
        case "close-tab":
            closeTab(nil)
        case "close-all-tabs-in-space":
            closeAllTabsInCurrentSpace(nil)
        case "reopen-closed-tab":
            _ = session.reopenClosedTab()
        case "reopen-all-closed-tabs":
            _ = session.reopenAllClosedTabs()
        case "clear-recently-closed":
            session.clearRecentlyClosed()
        case "duplicate-tab":
            duplicateActiveTab(nil)
        case "pin-tab":
            togglePinActiveTab(nil)
        case "copy-url":
            copyCurrentURL(nil)
        case "copy-markdown-link":
            copyMarkdownLink(nil)
        case "copy-title-url":
            copyTitleAndURL(nil)
        case "keyboard-shortcuts":
            showShortcutCheatSheet(nil)
        case "close-duplicate-tabs":
            closeDuplicateTabs(nil)
        case "sort-tabs-title":
            sortTabsByTitle(nil)
        case "sort-tabs-domain":
            sortTabsByDomain(nil)
        case "sort-tabs-last-used":
            sortTabsByLastUsed(nil)
        case "print-page":
            printPage(nil)
        case "export-pdf":
            exportPageAsPDF(nil)
        case "view-source":
            viewPageSource(nil)
        case "next-tab":
            selectNextTab(nil)
        case "previous-tab":
            selectPreviousTab(nil)
        case "reload-page":
            reloadPage(nil)
        case "stop-loading":
            stopLoading(nil)
        case "go-back":
            goBack(nil)
        case "go-forward":
            goForward(nil)
        case "find-in-page":
            performFind(nil)
        case "reader-mode", "toggle-reader-mode":
            toggleReaderMode(nil)
        case "always-use-reader-on-domain":
            toggleDomainReaderMode(nil)
        case "add-to-reading-list":
            addToReadingList(nil)
        case "show-reading-list", "reading-list":
            toggleReadingListPopover(nil)
        case "zoom-in":
            zoomIn(nil)
        case "zoom-out":
            zoomOut(nil)
        case "zoom-reset":
            resetZoom()
        case "toggle-archive":
            toggleArchive(nil)
        case "full-screen":
            window?.toggleFullScreen(nil)
        case "downloads":
            DownloadManager.shared.showList()
        case "settings":
            (NSApp.delegate as? AppDelegate)?.showSettings(nil)
        case "export-backup":
            (NSApp.delegate as? AppDelegate)?.exportBackup(nil)
        case "import-backup":
            (NSApp.delegate as? AppDelegate)?.importBackup(nil)
        case "clear-history":
            session.clearHistory()
        case "search-bookmarks", "bookmark-manager":
            openBookmarkManager(nil)
        case "search-history", "history-search":
            openHistorySearch(nil)
        case "cleanup-duplicate-bookmarks":
            cleanupDuplicateBookmarks(nil)
        case "block-element":
            startElementPicker()
        case "toggle-content-blocking":
            toggleCurrentSiteContentBlocking()
        case "blocking-settings":
            showAdvancedBlockingSettings()
        case "toggle-block-hostile-behaviour":
            Settings.shared.blockHostilePageBehaviour.toggle()
            let enabled = Settings.shared.blockHostilePageBehaviour
            session.showToast?(Toast(
                symbolName: enabled ? "hand.raised.slash.fill" : "hand.raised.slash",
                message: enabled ? "Hostile behaviour protection enabled" : "Hostile behaviour protection disabled"
            ))
        case "boost-site":
            openBoostEditor()
        case "toggle-dark-mode":
            toggleDarkModeForCurrentSite()
        case "translate-page":
            toggleTranslationPopover(nil)
        case "show-original-page":
            restoreOriginalActivePage(nil)
        case "toggle-zen-mode":
            toggleZenMode(nil)
        default:
            break
        }
    }

    /// Option-Command-1 to 9: the space's pinned sites, in tile order. The
    /// item's tag is its one-based position (`WindowListMenu`).
    @objc func openPinnedSiteByNumber(_ sender: Any?) {
        guard Settings.shared.favouriteShortcutsEnabled,
              let item = sender as? NSMenuItem else { return }
        let sites = session.activeSpace.pinnedSites
        guard sites.indices.contains(item.tag - 1) else { return }
        session.openPinnedSite(sites[item.tag - 1])
    }

    /// Opens a link handed over by another app.
    func openExternal(_ url: URL) {
        showBrowserWindow()
        session.newTab(url: url)
    }

    /// A post Note filled in. Pressing Post is left to the user.
    func openPost(_ post: NotePostInbox.Post) {
        if post.isForX || post.video == nil {
            showBrowserWindow()
            session.newTab(url: post.url, posting: post)
        } else {
            // A film is done some time after the user asked for it. It must not take the
            // keyboard from another app, nor cover a post being written.
            if window?.isVisible != true { showWindow(nil) }
            let isWriting = session.activeTab.map { $0.hasPostingPass(for: $0.displayURL) } ?? false
            session.newTab(url: post.url, select: !isWriting, posting: post)
            if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        }
        if let hint = post.hint {
            // Long enough to read once the page has loaded.
            session.showToast?(Toast(symbolName: "doc.on.clipboard", message: hint, duration: 12, identity: "note-post"))
        }
        session.bringVideoToX(post)
    }

    /// Brings the browser forward for a link that is about to become a tab or a
    /// glance inside it -- the one path where leaving the window where it is
    /// would hide the thing the user just asked for.
    private func showBrowserWindow() {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Cmd-1 through Cmd-9 select a tab by position; Cmd-9 is the last tab.
    /// The item's tag is its one-based position (`WindowListMenu`).
    @objc func selectTabByNumber(_ sender: Any?) {
        guard let item = sender as? NSMenuItem, item.tag > 0 else { return }
        session.selectTab(number: item.tag)
    }

    // MARK: - Bookmarks

    @objc func saveBookmark(_ sender: Any?) {
        guard let window, window.attachedSheet == nil, let tab = session.activeTab else { return }
        let url = tab.url
        let title = tab.displayTitle
        Task {
            await session.refreshBookmarkLibrary()
            guard window.isVisible, window.attachedSheet == nil else { return }
            BookmarkEditor.present(for: url, title: title, in: window, session: session)
        }
    }

    /// Opens a bookmark or history entry in a new tab.
    @objc func openStoredURL(_ sender: Any?) {
        guard let item = sender as? NSMenuItem, let url = item.representedObject as? URL else { return }
        open(stored: url)
    }

    /// Opens a bookmark or history item using the tab preference.
    private func open(stored url: URL) {
        if Settings.shared.opensBookmarksInNewTabs || session.activeTab == nil {
            session.newTab(url: url)
        } else {
            session.activeTab?.load(url)
        }
    }

    @objc func clearHistory(_ sender: Any?) {
        session.clearHistory()
    }

    @objc func openBookmarkManager(_ sender: Any?) {
        showBookmarkManager(mode: .bookmarks)
    }

    @objc func openHistorySearch(_ sender: Any?) {
        showBookmarkManager(mode: .history)
    }

    private func showBookmarkManager(mode: BookmarkManagerViewController.Mode) {
        if bookmarkManager == nil {
            bookmarkManager = BookmarkManagerWindowController(session: session)
        }
        bookmarkManager?.present(mode)
    }

    @objc func cleanupDuplicateBookmarks(_ sender: Any?) {
        Task {
            let removed = await session.cleanupDuplicateBookmarks()
            if removed > 0 {
                session.showToast?(Toast(
                    symbolName: "sparkles",
                    message: "Removed \(removed) duplicate bookmark\(removed == 1 ? "" : "s")",
                    identity: "duplicate-bookmarks-cleanup"
                ))
            } else {
                session.showToast?(Toast(
                    symbolName: "checkmark",
                    message: "No duplicate bookmarks found",
                    identity: "no-duplicate-bookmarks"
                ))
            }
        }
    }


    // MARK: - Floating Windows

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if BrowserLockManager.shared.isLocked {
            return false
        }
        switch menuItem.action {
        case #selector(showWebInspector(_:)),
             #selector(showJavaScriptConsole(_:)),
             #selector(inspectElement(_:)):
            return session.activeTab != nil
        case #selector(goBack(_:)): return session.activeTab?.canGoBack ?? false
        case #selector(goForward(_:)): return session.activeTab?.canGoForward ?? false
        case #selector(addActivePageToNote(_:)):
            guard let tab = session.activeTab else { return false }
            return !tab.showsStartPage && tab.currentWebView != nil
        case #selector(blockCurrentWebsite(_:)):
            guard let url = menuItem.representedObject as? URL ?? session.activeTab?.displayURL else { return false }
            return WebsiteBlocks.host(for: url) != nil && !WebsiteBlocks.shared.contains(url)
        case #selector(closeTab(_:)), #selector(reloadPage(_:)),
             #selector(zoomIn(_:)), #selector(zoomOut(_:)),
             #selector(captureVisibleArea(_:)), #selector(copyVisibleAreaToClipboard(_:)),
             #selector(captureFullPage(_:)), #selector(copyFullPageToClipboard(_:)),
             #selector(toggleReaderMode(_:)), #selector(toggleDomainReaderMode(_:)),
             #selector(addToReadingList(_:)):
            return session.activeTab != nil
        case #selector(toggleReadingListPopover(_:)),
             #selector(openBookmarkManager(_:)),
             #selector(openHistorySearch(_:)),
             #selector(cleanupDuplicateBookmarks(_:)):
            return true
        case #selector(reopenClosedTab(_:)): return session.canReopenClosedTab
        case #selector(reopenClosedTabFromMenu(_:)), #selector(reopenClosedWindowFromMenu(_:)):
            return true
        case #selector(reopenAllClosedTabs(_:)), #selector(clearRecentlyClosed(_:)):
            return session.canReopenClosedTab
        case #selector(openPinnedSiteByNumber(_:)):
            guard Settings.shared.favouriteShortcutsEnabled else { return false }
            return session.activeSpace.pinnedSites.indices.contains(menuItem.tag - 1)
        case #selector(selectTabByNumber(_:)):
            return session.activeSpace.listedTabs.indices.contains(menuItem.tag - 1)
        case #selector(stopLoading(_:)): return session.activeTab?.isLoading ?? false
        case #selector(toggleZenMode(_:)):
            menuItem.state = isZenMode ? .on : .off
            return true
        case #selector(toggleDarkModeFromMenu(_:)):
            guard let isDark = boostCoordinator.websiteDarkMode(for: session.activeTab?.displayURL) else { return false }
            menuItem.state = isDark ? .on : .off
            return true
        case #selector(performFind(_:)): return content.canFind
        case #selector(findNext(_:)), #selector(findPrevious(_:)): return content.canRepeatFind
        case #selector(saveBookmark(_:)):
            menuItem.title = session.activeTabIsBookmarked ? "Edit Bookmark…" : "Add Bookmark…"
            return session.activeTab != nil
        case #selector(selectNextTab(_:)), #selector(selectPreviousTab(_:)):
            return session.activeSpace.tabs.count > 1
        default: return true
        }
    }
}

extension BrowserWindowController: NSWindowDelegate {
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        window.screen?.visibleFrame ?? newFrame
    }

    func windowWillClose(_ notification: Notification) {
        bookmarkManager?.close()
        let activeTabs = session.activeSpace.tabs.filter { !$0.isLocked }
        if activeTabs.count > 1 && !session.activeSpace.isPrivate {
            session.recordClosedWindow(title: "Kit Window", tabs: activeTabs, in: session.activeSpace)
        }
    }
}
