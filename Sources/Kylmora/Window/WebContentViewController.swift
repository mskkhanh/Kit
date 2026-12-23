import AppKit
import Combine

/// The content pane: the active tab's page, or why it isn't there.
@MainActor
final class WebContentViewController: NSViewController {
    private let session: BrowserSession
    private let container = WebContainerView()
    /// The page and its toolbar fill the window's content area.
    private let contentContainer = ContentContainerView()
    /// Cmd-F. Lazy because it subscribes to the session on `install`, which
    /// must not happen before there is a view to install into.
    private lazy var find = FindController(session: session)
    /// Toasts appear over the page, inset 8 points from its bottom-leading
    /// corner (D-TN4).
    private(set) lazy var toasts = ToastPresenter(hostView: contentContainer)

    private var cancellables: Set<AnyCancellable> = []
    nonisolated(unsafe) private var notificationTokens: [NSObjectProtocol] = []

    init(session: BrowserSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    deinit {
        for token in notificationTokens { NotificationCenter.default.removeObserver(token) }
    }

    required init?(coder: NSCoder) {
        fatalError("WebContentViewController is created in code only")
    }

    override func loadView() {
        contentContainer.setPage(container)
        view = contentContainer
    }

    /// The bar above the page. The window controller wires its buttons,
    /// because it owns the menu actions they repeat.
    var topBar: ContentTopBar { contentContainer.topBar }
    var tabStrip: TabStripView { contentContainer.tabStrip }

    /// The wash on the strip around the page card. Set from the window
    /// controller when the space in front changes.
    func setOpaque(_ opaque: Bool) {
        contentContainer.setOpaque(opaque)
    }

    var spaceWash: NSColor? {
        get { contentContainer.spaceWash }
        set { contentContainer.spaceWash = newValue }
    }

    /// The gradient wash on the strip, for a space washed with two colours.
    var spaceGradient: WashGradient? {
        get { contentContainer.spaceGradient }
        set { contentContainer.spaceGradient = newValue }
    }

    func showSpaceWash(_ wash: NSColor?, animatedOver duration: TimeInterval) {
        contentContainer.showSpaceWash(wash, animatedOver: duration)
    }

    func showSpaceGradient(_ gradient: WashGradient?, animatedOver duration: TimeInterval) {
        contentContainer.showSpaceGradient(gradient, animatedOver: duration)
    }

    /// Compact mode animates this to collapse the bar (D-CM8).
    func setToolbarVisibility(hidden: Bool, automaticallyHides: Bool) {
        contentContainer.setToolbarVisibility(hidden: hidden, automaticallyHides: automaticallyHides)
    }

    var showsToolbarForAddressEditing: Bool {
        get { contentContainer.showsToolbarForAddressEditing }
        set { contentContainer.showsToolbarForAddressEditing = newValue }
    }



    override func viewDidLoad() {
        super.viewDidLoad()
        container.onNewTab = { [weak self] in self?.session.newTab() }
        find.install(in: container)
        session.showToast = { [weak self] toast in self?.toasts.show(toast) }
        SiteSettings.shared.addChangeObserver { [weak self] in self?.updateTopBar() }
        notificationTokens.append(NotificationCenter.default.addObserver(
            forName: .addressDisplayDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateTopBar() }
        })

        contentContainer.tabStrip.onSelect = { [weak self] tab in self?.session.selectTab(tab) }
        contentContainer.tabStrip.onClose = { [weak self] tab in
            guard let self, !tab.isLocked, TabClosing.confirm(closing: tab) else { return }
            _ = self.session.closeTab(tab)
        }
        contentContainer.tabStrip.onReorder = { [weak self] from, to in self?.session.moveTab(from: from, to: to) }
        contentContainer.tabStrip.session = session
        updateTabStrip(rebuild: true)

        session.changes
            .sink { [weak self] change in
                guard let self else { return }
                switch change {
                case .tab(let tab) where tab.id != self.session.activeTab?.id:
                    // A background tab's title or sound changed: its cell follows.
                    self.updateTabStrip(rebuild: false)
                    return
                case .spaces, .tabs, .structure:
                    self.updateTabStrip(rebuild: true)
                case .activeTab, .tab:
                    self.updateTabStrip(rebuild: false)
                case .bookmarks:
                    break
                }
                switch change {
                case .activeTab, .spaces, .tabs:
                    self.showActiveTab()
                    if case .spaces = change { self.updateBookmarksBar() }
                case .tab(let tab):
                    // A failure or a recovery on the visible tab changes what
                    // this pane shows; other tabs do not.
                    if tab.id == self.session.activeTab?.id {
                        self.showActiveTab()
                    }
                case .bookmarks:
                    self.updateBookmarksBar()
                    if let tab = self.session.activeTab {
                        self.refreshStartPage(for: tab)
                    }
                case .structure:
                    // Splitting and unsplitting are announced here, and both
                    // change what the pane draws.
                    self.showActiveTab()
                }
            }
            .store(in: &cancellables)
        showActiveTab()
        contentContainer.bookmarksBar.onOpen = { [weak self] url in self?.onOpenBookmark?(url) }
        updateBookmarksBar()
    }

    /// A bookmark in the bar was clicked. The window decides where it opens,
    /// as it does for the Bookmarks menu.
    var onOpenBookmark: ((URL) -> Void)?

    /// The bar shows the one bookmark list, styled and shown as the space in
    /// front says.
    private func updateBookmarksBar() {
        let space = session.activeSpace
        contentContainer.showsBookmarksBar = space.look.showsBookmarksBar
        guard space.look.showsBookmarksBar else { return }

        var bookmarks = session.bookmarks
        var folders = session.bookmarkFolders
        if let folder = space.bookmarkFolder?.trimmingCharacters(in: .whitespacesAndNewlines), !folder.isEmpty {
            let filtered = session.bookmarks.filter { $0.folder.localizedCaseInsensitiveCompare(folder) == .orderedSame }
            if !filtered.isEmpty {
                bookmarks = filtered
                folders = []
            }
        }
        contentContainer.bookmarksBar.show(bookmarks, folders: folders, style: space.look.bookmarksBarStyle, isPrivate: space.isPrivate)
    }

    /// Building the web view here is what makes tab creation lazy: a tab that is
    /// never shown never allocates one.
    private func showActiveTab() {
        startPageTask?.cancel()
        startPageTask = nil
        let isTheaterMode = session.activeTab?.isYouTubeTheaterMode == true
        container.isYouTubeTheaterMode = isTheaterMode
        contentContainer.setVideoOnly(isTheaterMode)
        updateTopBar()

        guard let tab = session.activeTab else {
            container.show(nil, failure: nil, url: nil, onRetry: nil)
            return
        }
        tab.markActive()
        if tab.showsStartPage { refreshStartPage(for: tab) }
        container.show(
            tab.webViewForPresentation(),
            document: tab.contentOverlay,
            failure: tab.failure,
            url: tab.displayURL,
            isAwaitingFirstCommit: !tab.hasCommittedWebPage && !tab.showsStartPage,
            darkPageCommitCount: tab.darkPageCommitCount,
            onRetry: { [weak tab] in tab?.reload() }
        )
    }

    /// Kylmora has no site-name source yet, so the breadcrumb shows the title
    /// alone and drops the separator with it (D-UI4). The real address stays
    /// in the tooltip and the accessibility value either way.
    func updateTopBar() {
        let tab = session.activeTab
        topBar.update(
            canGoBack: tab?.canGoBack ?? false,
            canGoForward: tab?.canGoForward ?? false
        )
        if let shieldButton = topBar.actionButton(labelled: "Shield") as? IconButton {
            let isBlocked = SiteSettings.shared.blocksContent(for: tab?.displayURL)
            if isBlocked {
                shieldButton.setSymbol("checkmark.shield.fill", label: "Shield")
                shieldButton.contentTintColor = .systemGreen
            } else {
                shieldButton.setSymbol("shield.slash.fill", label: "Shield")
                shieldButton.contentTintColor = .secondaryLabelColor
            }
        }
        if let transButton = topBar.actionButton(labelled: "Translate Page") as? IconButton {
            if let tab = tab {
                let transState = PageTranslator.shared.state(for: tab.id)
                if transState.isTranslated {
                    transButton.contentTintColor = .systemBlue
                    let language = TranslationLanguages.displayName(for: transState.targetLanguage)
                    transButton.setAccessibilityValue("Translated on-device to \(language)")
                } else if case .available(let src, _) = transState.status {
                    transButton.contentTintColor = .systemOrange
                    transButton.setAccessibilityValue("Page is in \(TranslationLanguages.displayName(for: src))")
                } else {
                    transButton.contentTintColor = .secondaryLabelColor
                    transButton.setAccessibilityValue(nil)
                }
            } else {
                transButton.contentTintColor = .secondaryLabelColor
                transButton.setAccessibilityValue(nil)
            }
        }
        let settings = Settings.shared
        let url = tab?.showsStartPage == true ? nil : tab?.displayURL
        // A post from Note does not use up the time allowed for the website.
        topBar.showBlockCountdown(until: url.flatMap {
            tab?.hasPostingPass(for: $0) == true ? nil : WebsiteBlocks.shared.startCountdown(for: $0)
        })
        topBar.addressField.show(
            display: url.map {
                AddressFormatter.display($0, full: settings.showsFullAddress,
                                         unicodeDomains: settings.showsUnicodeDomains, includeHTTPS: true)
            },
            url: url,
            webView: tab?.currentWebView,
            isPrivate: session.activeSpace.isPrivate
        )
    }


    // MARK: - Tab strip

    /// Keeps the toolbar tabs in sync with the active Space.
    func updateTabStrip(rebuild: Bool) {
        let space = session.activeSpace
        if rebuild {
            contentContainer.tabStrip.show(space.tabs, activeID: session.activeTab?.id, isPrivate: space.isPrivate)
        } else {
            contentContainer.tabStrip.refresh(activeID: session.activeTab?.id)
        }
    }

    // MARK: - Start page

    private var startPageTask: Task<Void, Never>?

    /// Pinned and saved links are available immediately. History loads on demand.
    func refreshStartPage(for tab: Tab) {
        guard tab.showsStartPage, let view = tab.contentOverlay as? StartPageView else { return }
        startPageTask?.cancel()
        let space = session.activeSpace
        var model = view.model.isPrivate == space.isPrivate ? view.model : StartPageModel()
        model.isPrivate = space.isPrivate
        model.bookmarks = session.bookmarks.prefix(view.bookmarkLimit).map {
            StartPageModel.Link(id: String($0.id), url: $0.url, title: $0.title)
        }
        model.hasMoreBookmarks = session.bookmarks.count > view.bookmarkLimit
        model.readingList = ReadingListStore.shared.unreadItems.prefix(5).map {
            StartPageModel.Link(id: $0.id.uuidString, url: $0.url, title: $0.title)
        }
        view.onOpen = { [weak tab] url in tab?.load(url) }
        view.onRefresh = { [weak self, weak tab] in
            guard let self, let tab, tab === self.session.activeTab else { return }
            self.refreshStartPage(for: tab)
        }
        view.onMoveBookmark = { [weak self, weak tab] link, index in
            guard let self, let tab, tab === self.session.activeTab,
                  let bookmark = self.session.bookmarks.first(where: { String($0.id) == link.id }) else { return }
            Task {
                do {
                    try await self.session.moveBookmark(bookmark, toIndex: index)
                } catch {
                    self.session.showToast?(Toast(symbolName: "exclamationmark.circle", message: "Could not move the bookmark."))
                }
            }
        }
        view.onRemoveBookmark = { [weak self, weak tab] link in
            guard let self, let tab, tab === self.session.activeTab,
                  let bookmark = self.session.bookmarks.first(where: { String($0.id) == link.id && $0.url == link.url }) else { return }
            Task {
                do {
                    try await self.session.removeBookmark(bookmark)
                } catch {
                    self.session.showToast?(Toast(symbolName: "exclamationmark.circle", message: "Could not delete the bookmark."))
                }
            }
        }
        view.configure(with: model)

        guard !space.isPrivate, view.isHistoryExpanded else {
            view.finishLoadingHistory()
            return
        }
        let historyLimit = view.historyLimit
        startPageTask = Task { [weak self, weak tab, weak view] in
            guard let self else { return }
            let history = await self.session.searchHistory(query: "", limit: historyLimit + 1)
            guard !Task.isCancelled, let tab, tab === self.session.activeTab, tab.showsStartPage,
                  self.session.activeSpace.id == space.id, let view, view.isHistoryExpanded else { return }
            var filled = view.model
            filled.history = history.prefix(historyLimit).map { StartPageModel.Link(url: $0.url, title: $0.title) }
            filled.hasMoreHistory = history.count > historyLimit
            view.finishLoadingHistory()
            view.configure(with: filled)
        }
    }

    // MARK: - Find in page

    var canFind: Bool { find.canFind }
    var canRepeatFind: Bool { find.canRepeat }

    func showFind() {
        find.show()
    }

    func findNext() {
        find.findNext()
    }
    func findPrevious() {
        find.findPrevious()
    }
}
