import AppKit
import Combine
import WebKit

/// The browser's model root: every Space, every Tab, and which of each is
/// showing. It is the only place the model is mutated, so it is also the only
/// place changes are announced, and the seam where persistence plugs in.
///
/// Views subscribe to `changes` and refresh the smallest thing they can. A
/// coarse `objectWillChange`-style signal would reload the whole sidebar on
/// every keystroke of a page title.
@MainActor
final class BrowserSession {
    enum Change {
        /// The set of spaces, or which space is active, changed.
        case spaces
        /// The active space's tab list changed (added, removed, reordered).
        case tabs
        /// A different tab became active.
        case activeTab
        /// One tab's displayed state changed.
        case tab(Tab)
        /// The bookmark list changed.
        case bookmarks
        /// A tab group or a pinned site changed. The sidebar's structure, not
        /// just its contents, has to be rebuilt.
        case structure
    }

    let changes = PassthroughSubject<Change, Never>()

    /// How the session tells the user something happened somewhere they are not
    /// looking. Set by the window; nil in tests and before a window exists, so
    /// a toast stays a side effect the model can do without.
    var showToast: ((Toast) -> Void)?



    let usesSingleBrowsingCollection: Bool
    private var retainedWebsiteDataIdentities: Set<Space.Identity> = []
    private(set) var spaces: [Space] = []
    private(set) var activeSpaceID: Space.ID
    private(set) var bookmarks: [Bookmark] = []
    private(set) var bookmarkFolders: [String] = []

    private let database: BrowserDatabase?
    private var clearingWebsiteHosts: Set<String> = []
    private let sessionStore: SessionStore
    private let settings: Settings
    private var tabSubscriptions: [Tab.ID: AnyCancellable] = [:]

    private var saveTask: Task<Void, Never>?

    /// Writing on every keystroke of a page title would be wasteful; a short
    /// delay collapses a burst of changes into one write.
    private static let saveDelay = Duration.seconds(1)

    init(
        database: BrowserDatabase?,
        sessionStore: SessionStore = SessionStore(),
        settings: Settings = .shared,
        usesSingleBrowsingCollection: Bool = false
    ) {
        self.database = database
        self.sessionStore = sessionStore
        self.settings = settings
        self.usesSingleBrowsingCollection = usesSingleBrowsingCollection

        let restored = (settings.restoresSession ? sessionStore.load() : nil).map {
            usesSingleBrowsingCollection ? Self.singleBrowsingSnapshot($0) : $0
        }

        if let restored, let spaces = Self.spaces(from: restored), !spaces.isEmpty {
            self.spaces = spaces
            retainedWebsiteDataIdentities = Set(restored.retainedWebsiteDataIdentities ?? [])
            let index = min(max(restored.activeSpaceIndex, 0), spaces.count - 1)
            self.activeSpaceID = spaces[index].id
            // The archive is filed by space, and a snapshot names spaces by
            // position -- `spaces(from:)` maps one to one, so zipping is the
            // pairing, and a space that somehow did not come back takes its
            // archive with it rather than orphaning the records onto another.
            self.archivedTabs = zip(spaces, restored.spaces).flatMap { space, stored in
                (stored.archivedTabs ?? []).map {
                    ArchivedTab(snapshot: $0.tab, spaceID: space.id, archivedAt: $0.archivedAt)
                }
            }
            for space in spaces {
                for tab in space.tabs { adopt(tab) }
                // A private space is saved without its tabs, so it comes back
                // with one fresh one rather than as an empty list.
                if space.tabs.isEmpty {
                    insert(Tab(url: settings.newTabURL(isPrivate: space.isPrivate), identity: space.identity), into: space, at: 0, select: true)
                }
            }
        } else {
            // The first space keeps WebKit's default store, so anything browsed
            // before spaces had their own identity is still signed in.
            let personal = Space(name: "Personal", identity: .standard, theme: .blue)
            self.spaces = [personal]
            self.activeSpaceID = personal.id
            newTab()
        }

        loadBookmarks()

        NetworkConfigManager.shared.spaceProxyResolver = { [weak self] identity in
            self?.spaces.first(where: { $0.identity == identity })?.customProxy
        }
        // A tab knows its identity, not its space; this is how it asks for
        // the space's user agent and starting zoom.
        Tab.spaceOverrides = { [weak self] identity in
            guard let space = self?.spaces.first(where: { $0.identity == identity }) else { return nil }
            return Tab.SpaceOverrides(userAgent: space.userAgent, defaultZoom: space.defaultZoom)
        }
    }

    // MARK: - Spaces

    var activeSpace: Space {
        spaces.first { $0.id == activeSpaceID } ?? spaces[0]
    }

    var activeTab: Tab? { activeSpace.activeTab }

    /// Adds a space with an identity of its own: fresh cookies, no logins.
    ///
    /// - Parameters:
    ///   - isPrivate: nothing the space browses is written to disk, and its
    ///     tabs are not saved.
    ///   - theme: the colour, or nil for the next one no space is using, so
    ///     two spaces made in a row are told apart without a visit to Settings.
    @discardableResult
    func addSpace(
        named name: String,
        isPrivate: Bool = false,
        theme: SpaceTheme? = nil,
        icon: SpaceIcon = .automatic
    ) -> Space {
        if usesSingleBrowsingCollection { return activeSpace }
        // Held to the limit here rather than at each caller: a name reaches
        // this from a sheet, from Settings, from the menu bar and from the
        // companion iPhone, and only one of those is a text field we control.
        let space = Space(
            name: Space.clampName(name),
            identity: isPrivate ? .makeEphemeral() : .makeIsolated(),
            theme: theme ?? nextUnusedTheme()
        )
        space.icon = icon
        spaces.append(space)
        activeSpaceID = space.id
        changes.send(.spaces)
        newTab()
        return space
    }

    /// The first colour in the palette that no space has, or the default when
    /// every one is taken. `neutral` is an opt-out rather than a colour, so it
    /// is never handed out.
    func nextUnusedTheme() -> SpaceTheme {
        let taken = Set(spaces.map(\.theme))
        return SpaceTheme.palette.first { $0 != .neutral && !taken.contains($0) } ?? .default
    }

    /// Puts an emoji, a symbol or a picture on a space -- or takes it off.
    ///
    /// The picture the space was carrying is deleted as it is replaced. These
    /// files are owned by the icon that names them and referred to by nothing
    /// else, so one no space points at is a file nothing will ever draw.
    func setIcon(_ icon: SpaceIcon, for space: Space) {
        guard space.icon != icon else { return }
        if let old = space.icon.customFileName, old != icon.customFileName {
            SpaceIconStore.shared.remove(named: old)
        }
        space.icon = icon
        changes.send(.spaces)
        scheduleSave()
    }

    /// Recolours a space. Every window showing it repaints, which is the whole
    /// point of the setting, so this reports through `.spaces` exactly as a
    /// rename does.
    func setTheme(_ theme: SpaceTheme, for space: Space) {
        // Picking a solid swatch clears a gradient: they are the same setting,
        // and the swatch is the later word.
        let clearsGradient = space.look.gradient != nil
        guard theme != space.theme || clearsGradient else { return }
        space.theme = theme
        if clearsGradient {
            var look = space.look
            look.gradient = nil
            space.look = look
        }
        changes.send(.spaces)
        scheduleSave()
    }

    /// Changes the rim a space draws around the window. Reported the same
    /// way as a recolour, for the same reason.
    func setBorder(_ border: WindowBorder, for space: Space) {
        guard border != space.border else { return }
        space.border = border
        changes.send(.spaces)
        scheduleSave()
    }

    /// Changes how a space looks and behaves. A change of fonts reaches the
    /// space's open pages at once, and every page made for it from now on.
    func setLook(_ look: SpaceLook, for space: Space) {
        guard look != space.look else { return }
        let fontsChanged = look.fonts != space.look.fonts
        space.look = look
        if fontsChanged {
            WebEnvironment.shared.setFonts(look.fonts, for: space.identity)
            for tab in space.tabs { tab.applyFonts(look.fonts) }
        }
        changes.send(.spaces)
        scheduleSave()
    }

    /// Washes a space with a gradient, or clears it back to the solid theme.
    /// The gradient supersedes the theme colour wherever the chrome is washed.
    func setSpaceGradient(_ gradient: SpaceGradient?, for space: Space) {
        guard space.look.gradient != gradient else { return }
        var look = space.look
        look.gradient = gradient
        space.look = look
        changes.send(.spaces)
        scheduleSave()
    }

    /// A custom colour is a theme of its own; picking one selects it. A solid
    /// colour also clears any gradient, since the two are the same setting seen
    /// two ways and the last one picked is the one meant.
    func setCustomColor(_ color: NSColor, for space: Space) {
        var look = space.look
        look.customColor = color
        look.gradient = nil
        space.look = look
        space.theme = .custom
        changes.send(.spaces)
        scheduleSave()
    }

    func rename(_ space: Space, to name: String) {
        let trimmed = Space.clampName(name)
        guard !trimmed.isEmpty, trimmed != space.name else { return }
        space.name = trimmed
        changes.send(.spaces)
        scheduleSave()
    }

    func setDownloadsDirectoryPath(_ path: String?, for space: Space) {
        guard path != space.downloadsDirectoryPath else { return }
        space.downloadsDirectoryPath = path
        changes.send(.spaces)
        scheduleSave()
    }

    func setBookmarkFolder(_ folder: String?, for space: Space) {
        guard folder != space.bookmarkFolder else { return }
        space.bookmarkFolder = folder
        changes.send(.spaces)
        scheduleSave()
    }


    func setPasswordVaultAccount(_ account: String?, for space: Space) {
        guard account != space.passwordVaultAccount else { return }
        space.passwordVaultAccount = account
        changes.send(.spaces)
        scheduleSave()
    }

    /// The engine this space searches with: its own, or the one in Settings.
    func searchEngine(for space: Space) -> SearchEngine {
        if let id = space.searchEngineID, let engine = settings.searchEngines.first(where: { $0.id == id }) {
            return engine
        }
        return settings.searchEngine(isPrivate: space.isPrivate)
    }

    func setSearchEngineID(_ id: String?, for space: Space) {
        guard id != space.searchEngineID else { return }
        space.searchEngineID = id
        changes.send(.spaces)
        scheduleSave()
    }

    func setUserAgent(_ userAgent: String?, for space: Space) {
        let trimmed = userAgent?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (trimmed?.isEmpty ?? true) ? nil : trimmed
        guard value != space.userAgent else { return }
        space.userAgent = value
        changes.send(.spaces)
        scheduleSave()
    }

    func setSleepMinutes(_ minutes: Int?, for space: Space) {
        guard minutes != space.sleepMinutes else { return }
        space.sleepMinutes = minutes
        changes.send(.spaces)
        scheduleSave()
    }

    func setDefaultZoom(_ zoom: String?, for space: Space) {
        guard zoom != space.defaultZoom else { return }
        space.defaultZoom = zoom
        changes.send(.spaces)
        scheduleSave()
    }

    func setCustomProxy(_ proxy: ProxySettings?, for space: Space) {
        guard proxy != space.customProxy else { return }
        space.customProxy = proxy
        changes.send(.spaces)
        scheduleSave()
        NetworkConfigManager.shared.applyToAllStores()
    }

    /// Closing a space tears down its tabs and erases its website data: the
    /// space was the identity, and an identity with no space is nothing the
    /// user can see or sign out of. The last space cannot be removed.
    func removeSpace(_ space: Space) {
        guard spaces.count > 1, let index = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        for tab in space.tabs { forget(tab) }
        // ...and so does the picture it was wearing, for the same reason: the
        // file is the icon's, and the icon is going.
        if let fileName = space.icon.customFileName {
            SpaceIconStore.shared.remove(named: fileName)
        }
        // Its archive goes with it. The records are filed by space id, so ones
        // left behind by a deleted space are unreachable -- no list will ever
        // show them and nothing can restore them -- while still counting
        // against that space's cap if its id ever came back.
        archivedTabs.removeAll { $0.spaceID == space.id }
        spaces.remove(at: index)
        if activeSpaceID == space.id {
            activeSpaceID = spaces[min(index, spaces.count - 1)].id
        }

        // WebKit refuses to delete a store that is still in use. Forgetting
        // the tabs above already tore down their web views; dropping the
        // cached store releases the last reference we hold.
        WebEnvironment.shared.releaseDataStore(for: space.identity)
        let identity = space.identity
        Task { await WebEnvironment.removeStoredData(for: identity) }

        changes.send(.spaces)
        changes.send(.tabs)
        changes.send(.activeTab)
        scheduleSave()
    }

    func selectSpace(_ space: Space) {
        guard space.id != activeSpaceID, spaces.contains(where: { $0.id == space.id }) else { return }
        activeSpaceID = space.id
        changes.send(.spaces)
        changes.send(.tabs)
        changes.send(.activeTab)
        scheduleSave()
    }

    func selectSpace(offsetBy offset: Int) {
        guard spaces.count > 1,
              let index = spaces.firstIndex(where: { $0.id == activeSpaceID }) else { return }
        let wrapped = (index + offset % spaces.count + spaces.count) % spaces.count
        selectSpace(spaces[wrapped])
    }

    // MARK: - Tabs

    /// Creates a tab in the active space. The web view is not built until the
    /// tab is shown, so an unselected new tab costs a few hundred bytes.
    @discardableResult
    func newTab(
        url: URL? = nil,
        inSpace targetSpace: Space? = nil,
        select: Bool = true,
        websiteDataIdentity: Space.Identity? = nil,
        posting: NotePostInbox.Post? = nil
    ) -> Tab {
        let target = url ?? settings.newTabURL(isPrivate: (targetSpace ?? activeSpace).isPrivate)
        let space = targetSpace ?? activeSpace
        let tab = Tab(url: target, identity: websiteDataIdentity ?? space.identity)
        // Before the tab is shown, which is when it loads.
        if let posting {
            tab.grantPostingPass(hosts: posting.hosts)
            if posting.isForX, posting.note != nil {
                tab.videoOffer = offerForX(posting)
            } else if let video = posting.video {
                tab.videoOffer = VideoOffer(hosts: posting.hosts, video: video)
            }
            if let article = posting.article {
                tab.articleFiller = ArticleFiller(article: article, page: posting.url) { [weak self, weak tab] in
                    self?.articleFilled(article, $0)
                    tab?.articleFiller = nil
                }
            }
        }
        insert(tab, into: space, at: space.tabs.count, select: select)

        guard space.id != activeSpaceID else { return tab }
        if select { selectSpace(space) }
        return tab
    }



    /// What could not be typed in goes on the clipboard, so that pasting by hand still works.
    private func articleFilled(_ article: ArticleFiller.Article, _ outcome: ArticleFiller.Outcome) {
        if case .filled(let missing) = outcome {
            guard missing > 0 else { return }
            let message = "Còn \(missing) hình chưa đưa vào được. Chỗ của hình có ghi trong bài."
            showToast?(Toast(symbolName: "photo", message: message, duration: 12, identity: "note-post"))
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let title = article.title.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        pasteboard.setString("<h1>\(title)</h1>\n\(article.html)", forType: .html)
        pasteboard.setString("\(article.title)\n\n\(article.text)", forType: .string)
        let message = outcome == .occupied
            ? "Trình soạn đã có chữ, Kit không ghi đè. Bấm ⌘V để dán bài."
            : "Kit chưa điền được bài. Bấm ⌘V để dán."
        showToast?(Toast(symbolName: "doc.on.clipboard", message: message, duration: 12, identity: "note-post"))
    }

    /// Commits a rename from the sidebar's inline editor. An empty value clears
    /// the name and the tab falls back to its page title.
    /// Tags a tab with a colour, or clears it.
    func setColorTag(_ tag: TabColorTag?, for tab: Tab) {
        tab.setColorTag(tag)
    }

    func rename(_ tab: Tab, to name: String) {
        let outcome = TabNameStore.shared.rename(tab.id, to: name)
        guard outcome != .unchanged else { return }
        // The tab's own change signal drives both the sidebar row and the save.
        tab.didChange.send()
        if let toast = Toast.rename(outcome, restoredTitle: tab.displayTitle) {
            showToast?(toast)
        }
    }

    /// Adopts a web view WebKit created for `window.open`, placing it next to
    /// the tab that opened it.
    func adoptChildTab(of parent: Tab, configuration: WKWebViewConfiguration) -> Tab {
        let space = spaces.first { $0.index(of: parent) != nil } ?? activeSpace
        let webView = WebEnvironment.shared.makeWebView(configuration: configuration)
        let tab = Tab(adopting: webView, identity: space.identity)
        let index = space.index(of: parent).map { $0 + 1 } ?? space.tabs.count
        insert(tab, into: space, at: index, select: space.id == activeSpaceID)
        return tab
    }

    /// Adopts a web view a glance has already loaded, as a tab of its own.
    ///
    /// The page is live: nothing reloads, nothing is restored from
    /// `interactionState`, and the scroll position the user reached inside the
    /// glance is where the tab opens.
    @discardableResult
    func adoptLoadedTab(_ webView: WKWebView, url: URL, after parent: Tab?) -> Tab {
        let space = parent.flatMap { tab in spaces.first { $0.index(of: tab) != nil } } ?? activeSpace
        let tab = WebsiteBlocks.shared.contains(url)
            ? Tab(url: url, identity: space.identity)
            : Tab(adopting: webView, identity: space.identity)
        let index = parent.flatMap { space.index(of: $0) }.map { $0 + 1 } ?? space.tabs.count
        insert(tab, into: space, at: index, select: space.id == activeSpaceID)
        return tab
    }


    /// Whether an address is one of the active space's pinned sites. Glance's
    /// off-site rule asks this; it ships switched off.
    func isPinnedSite(_ url: URL) -> Bool {
        activeSpace.pinnedSites.contains { $0.matches(url) }
    }

    /// Closes a tab, unless it is locked.
    ///
    /// The one door every close goes through -- the cross on the row, Cmd-W,
    /// the context menu, "Close Other Tabs", an extension -- which is what
    /// makes one `guard` enough to keep the promise the lock made. Returns
    /// false when the lock refused, so a close the user aimed at a single tab
    /// can say so while a sweep over many simply steps around it.
    @discardableResult
    func closeTab(_ tab: Tab) -> Bool {
        guard !tab.isLocked else { return false }
        guard let space = spaces.first(where: { $0.index(of: tab) != nil }) else { return false }
        remember(closing: tab, in: space)
        // A live folder must not offer the item again on its next poll.
        let tabURL = tab.url
        detach(tab, from: space)
        forgetDataIfNeeded(for: tabURL, in: space)
        return true
    }

    /// Tells the user a lock stopped a close they asked for, and offers to lift
    /// it. Silence would read as a broken close button; an alert would be a
    /// heavier interruption than the mis-hit Cmd-W that usually causes this.
    func reportCloseRefused(_ tab: Tab) {
        showToast?(.closeRefused(tab: tab.displayTitle, unlock: { [weak tab] in
            guard let tab else { return }
            tab.setLocked(false)
            self.closeTab(tab)
        }))
    }

    private func forgetDataIfNeeded(for url: URL, in space: Space) {
        guard let host = url.host(), !host.isEmpty else { return }
        guard SiteSettings.shared.forgetsWhenClosed(for: url) else { return }
        let normHost = SiteSettingsState.normalise(host)
        guard !normHost.isEmpty else { return }
        let hasOtherTab = allTabs.contains { other in
            guard let otherHost = other.url.host() else { return false }
            return SiteSettingsState.normalise(otherHost) == normHost
        }
        if !hasOtherTab {
            let identities: [Space.Identity] = [space.identity, .standard]
            Task {
                await WebsiteData.removeData(forHost: normHost, in: identities)
            }
        }
    }

    /// Every tab in the space but this one.
    func closeOtherTabs(than tab: Tab) {
        for other in activeSpace.tabs where other !== tab { closeTab(other) }
    }

    /// Every tab after this one in the space's order.
    func closeTabs(below tab: Tab) {
        let space = activeSpace
        guard let index = space.index(of: tab) else { return }
        for other in space.tabs[(index + 1)...] { closeTab(other) }
    }

    /// Closes a collection of tabs in batch.
    func closeTabs(_ tabsToClose: [Tab]) {
        let unlockeds = tabsToClose.filter { !$0.isLocked }
        if unlockeds.count > 1, let first = unlockeds.first,
           let space = spaces.first(where: { $0.index(of: first) != nil }),
           !space.isPrivate {
            recordClosedWindow(title: "Window", tabs: unlockeds, in: space)
        }
        for tab in tabsToClose {
            closeTab(tab)
        }
    }

    /// Closes every tab whose address another tab in the space already
    /// shows, keeping the first of each (and the active one when it is
    /// among them). Locked and pinned tabs stay. Returns how many closed.
    @discardableResult
    func closeDuplicateTabs(in space: Space? = nil) -> Int {
        let space = space ?? activeSpace
        var seen: Set<String> = []
        var duplicates: [Tab] = []
        // The active tab is looked at first so it is the one kept.
        let ordered = space.tabs.sorted { a, _ in a.id == space.activeTabID }
        for tab in ordered {
            let key = tab.displayURL.absoluteString
            if seen.contains(key) {
                if !tab.isLocked, !isPinned(tab) { duplicates.append(tab) }
            } else {
                seen.insert(key)
            }
        }
        guard !duplicates.isEmpty else { return 0 }
        closeTabs(duplicates)
        return duplicates.count
    }

    /// The tabs in the space whose address another tab there also shows:
    /// every copy but the first, and the first too, so both are marked.
    func duplicateTabIDs(in space: Space? = nil) -> Set<Tab.ID> {
        let space = space ?? activeSpace
        var byAddress: [String: [Tab.ID]] = [:]
        for tab in space.tabs {
            byAddress[tab.displayURL.absoluteString, default: []].append(tab.id)
        }
        return Set(byAddress.values.filter { $0.count > 1 }.flatMap { $0 })
    }

    /// How a space's tabs can be put in order.
    enum TabSortOrder: String, CaseIterable {
        case title, domain, lastUsed

        var title: String {
            switch self {
            case .title: return "Title"
            case .domain: return "Domain"
            case .lastUsed: return "Last Used"
            }
        }
    }

    /// Reorders the space's tabs. Stable, so tabs that compare equal keep
    /// their order.
    func sortTabs(by order: TabSortOrder, in space: Space? = nil) {
        let space = space ?? activeSpace
        let indexed = space.tabs.enumerated()
        let sorted = indexed.sorted { a, b in
            let lhs = a.element, rhs = b.element
            switch order {
            case .title:
                let result = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle)
                return result == .orderedSame ? a.offset < b.offset : result == .orderedAscending
            case .domain:
                let left = lhs.displayURL.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
                let right = rhs.displayURL.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
                let result = left.localizedCaseInsensitiveCompare(right)
                return result == .orderedSame ? a.offset < b.offset : result == .orderedAscending
            case .lastUsed:
                return lhs.lastActiveAt == rhs.lastActiveAt ? a.offset < b.offset : lhs.lastActiveAt > rhs.lastActiveAt
            }
        }.map(\.element)
        guard space.replaceTabs(with: sorted) else { return }
        changes.send(.tabs)
        scheduleSave()
    }

    /// Closes all unpinned tabs in the given space.
    func closeAllTabs(in space: Space) {
        let unlockeds = space.tabs.filter { !$0.isLocked }
        if unlockeds.count > 1 && !space.isPrivate {
            recordClosedWindow(title: "\(space.name) Window", tabs: unlockeds, in: space)
        }
        for tab in space.tabs {
            closeTab(tab)
        }
    }

    /// Moves a collection of tabs to another space in batch.
    func moveTabs(_ tabsToMove: [Tab], toSpace space: Space) {
        for tab in tabsToMove {
            move(tab, toSpace: space)
        }
    }

    /// Reloads a collection of tabs in batch.
    func reloadTabs(_ tabsToReload: [Tab]) {
        for tab in tabsToReload {
            tab.reload()
        }
    }

    /// Duplicates a collection of tabs in batch.
    @discardableResult
    func duplicateTabs(_ tabsToDuplicate: [Tab]) -> [Tab] {
        tabsToDuplicate.compactMap { duplicate($0) }
    }

    /// Pins a collection of tabs in batch.
    func pinTabs(_ tabsToPin: [Tab]) {
        for tab in tabsToPin {
            if !isPinned(tab) {
                pin(tab)
            }
        }
    }

    /// Unpins a collection of tabs in batch.
    func unpinTabs(_ tabsToUnpin: [Tab]) {
        for tab in tabsToUnpin {
            if isPinned(tab) {
                unpin(tab)
            }
        }
    }

    /// Takes a tab out of its space and out of the window, tearing its page
    /// down. The half of closing that a move to another space shares.
    private func detach(_ tab: Tab, from space: Space) {
        guard let index = space.index(of: tab) else { return }

        let wasActive = space.activeTabID == tab.id
        forget(tab)
        space.remove(tab)

        if wasActive {
            let neighbour = space.tabs.indices.contains(index) ? space.tabs[index]
                : space.tabs.indices.contains(index - 1) ? space.tabs[index - 1]
                : nil
            space.setActiveTabID(neighbour?.id)
        }

        if space.id == activeSpaceID {
            changes.send(.tabs)
            if wasActive { changes.send(.activeTab) }
        }
        scheduleSave()
    }

    /// A second tab on the same page, right after the first, in the same
    /// folder, and selected. Made directly rather than through `newTab`, which
    /// may route an address to another space; a duplicate belongs beside its
    /// original by definition.
    @discardableResult
    func duplicate(_ tab: Tab) -> Tab? {
        let space = activeSpace
        guard let index = space.index(of: tab) else { return nil }
        let copy = Tab(url: tab.url, identity: tab.identity)
        copy.setGroupID(tab.groupID)
        insert(copy, into: space, at: index + 1, select: true)
        return copy
    }

    /// Moves a tab to another space, which is another identity: the page is
    /// rebuilt there from its saved state, so history and scroll position
    /// travel and cookies do not. It lands loose and unselected; the user
    /// stays where they were.
    func move(_ tab: Tab, toSpace target: Space) {
        guard let source = spaces.first(where: { $0.index(of: tab) != nil }),
              source.id != target.id,
              spaces.contains(where: { $0.id == target.id })
        else { return }
        var snapshot = tab.snapshot()
        snapshot.groupID = nil
        snapshot.pinnedSiteID = nil
        detach(tab, from: source)
        let moved = Tab(restoring: snapshot, identity: target.identity)
        insert(moved, into: target, at: target.tabs.count, select: false)
    }

    /// Moves a whole group -- its nested subgroups and every tab filed under any
    /// of them -- to another space, keeping the structure intact. The group's
    /// own "Move to Space" menu, the counterpart of a tab's.
    func move(_ group: TabGroup, toSpace target: Space) {
        guard let source = spaces.first(where: { $0.group(withID: group.id) != nil }),
              source.id != target.id,
              spaces.contains(where: { $0.id == target.id })
        else { return }

        // The group and everything nested under it travel together.
        let moving = [group] + FolderTree.descendants(of: group, in: source.groups)
        let movingIDs = Set(moving.map(\.id))
        // Captured before any detach empties the source's tab list.
        let movingTabs = source.tabs.filter { $0.groupID.map(movingIDs.contains) ?? false }

        // If the moved root's parent stays behind, it becomes a root in the
        // target rather than pointing at a folder that is not there.
        if let parent = group.parentID, !movingIDs.contains(parent) {
            group.parentID = nil
        }

        // Carry the groups over first -- with the non-orphaning removal, so the
        // tabs still filed under them survive the trip -- then the tabs, each
        // rebuilt for the target's identity but keeping the group it belongs to.
        for moved in moving {
            source.detachGroup(moved)
            target.addGroup(moved)
        }
        for tab in movingTabs {
            var snapshot = tab.snapshot()
            snapshot.pinnedSiteID = nil
            detach(tab, from: source)
            let moved = Tab(restoring: snapshot, identity: target.identity)
            insert(moved, into: target, at: target.tabs.count, select: false)
        }

        changes.send(.structure)
        scheduleSave()
    }

    // MARK: - Closed tabs and windows

    /// A closed tab, kept so it can come back: what it held and where it was.
    struct ClosedTab: Identifiable, Sendable {
        let id: UUID
        let snapshot: SessionSnapshot.Tab
        let spaceID: Space.ID
        let closedAt: Date

        init(id: UUID = UUID(), snapshot: SessionSnapshot.Tab, spaceID: Space.ID, closedAt: Date = Date()) {
            self.id = id
            self.snapshot = snapshot
            self.spaceID = spaceID
            self.closedAt = closedAt
        }

        var title: String {
            if let custom = snapshot.customName, !custom.isEmpty { return custom }
            if let title = snapshot.title, !title.isEmpty { return title }
            if let host = snapshot.url.host(), !host.isEmpty { return host }
            return snapshot.url.absoluteString
        }

        var url: URL { snapshot.url }
    }

    /// A closed window snapshot, kept so an entire closed window or batch of tabs can be restored.
    struct ClosedWindow: Identifiable, Sendable {
        let id: UUID
        let title: String
        let spaceID: Space.ID
        let tabs: [SessionSnapshot.Tab]
        let closedAt: Date

        init(
            id: UUID = UUID(),
            title: String = "Window",
            spaceID: Space.ID,
            tabs: [SessionSnapshot.Tab],
            closedAt: Date = Date()
        ) {
            self.id = id
            self.title = title
            self.spaceID = spaceID
            self.tabs = tabs
            self.closedAt = closedAt
        }

        var tabCount: Int { tabs.count }

        var summaryTitle: String {
            let countStr = "\(tabs.count) tab\(tabs.count == 1 ? "" : "s")"
            let names = tabs.prefix(3).compactMap { tab -> String? in
                if let custom = tab.customName, !custom.isEmpty { return custom }
                if let title = tab.title, !title.isEmpty { return title }
                return tab.url.host() ?? tab.url.absoluteString
            }
            if names.isEmpty {
                return "\(title) (\(countStr))"
            }
            return "\(title) (\(countStr)) \u{2014} " + names.joined(separator: ", ")
        }
    }

    /// Most recent last. In memory only: the list is gone at quit, which is
    /// what makes it safe to keep at all.
    private(set) var closedTabs: [ClosedTab] = []
    private(set) var closedWindows: [ClosedWindow] = []
    static let closedTabLimit = 25
    static let closedWindowLimit = 15

    var canReopenClosedTab: Bool { !closedTabs.isEmpty || !closedWindows.isEmpty }

    /// Returns recently closed tabs in most-recent-first order for display in menus.
    var recentClosedTabs: [ClosedTab] {
        Array(closedTabs.reversed())
    }

    /// Returns recently closed windows in most-recent-first order for display in menus.
    var recentClosedWindows: [ClosedWindow] {
        Array(closedWindows.reversed())
    }

    /// Photographs a tab before it goes. A private space keeps nothing, not
    /// even this: reopening would bring back a page whose logins are gone,
    /// and remembering it contradicts what "private" promised.
    private func remember(closing tab: Tab, in space: Space) {
        guard !space.isPrivate else { return }
        closedTabs.append(ClosedTab(snapshot: tab.snapshot(), spaceID: space.id))
        if closedTabs.count > Self.closedTabLimit {
            closedTabs.removeFirst(closedTabs.count - Self.closedTabLimit)
        }
    }

    /// Records a batch of tabs or an entire window being closed.
    func recordClosedWindow(title: String = "Window", tabs: [Tab], in space: Space) {
        guard !space.isPrivate, !tabs.isEmpty else { return }
        let snapshots = tabs.map { $0.snapshot() }
        closedWindows.append(ClosedWindow(title: title, spaceID: space.id, tabs: snapshots))
        if closedWindows.count > Self.closedWindowLimit {
            closedWindows.removeFirst(closedWindows.count - Self.closedWindowLimit)
        }
    }


    /// Brings the most recently closed tab back into the space it was closed
    /// from, or the active space if that one has gone, and selects it.
    @discardableResult
    func reopenClosedTab() -> Tab? {
        guard !closedTabs.isEmpty else {
            if !closedWindows.isEmpty {
                return reopenClosedWindow().last
            }
            return nil
        }
        return restore(closedTab: closedTabs.removeLast())
    }

    /// Reopens a specific closed tab by ID.
    @discardableResult
    func reopenClosedTab(id: UUID) -> Tab? {
        guard let index = closedTabs.firstIndex(where: { $0.id == id }) else { return nil }
        return restore(closedTab: closedTabs.remove(at: index))
    }

    /// Reopens a specific closed tab by index in the closedTabs array.
    @discardableResult
    func reopenClosedTab(at index: Int) -> Tab? {
        guard index >= 0 && index < closedTabs.count else { return nil }
        return restore(closedTab: closedTabs.remove(at: index))
    }

    private func restore(closedTab closed: ClosedTab) -> Tab {
        let space = spaces.first { $0.id == closed.spaceID } ?? activeSpace
        var snapshot = closed.snapshot
        // Its folder may have been deleted in the meantime; a tab pointing at
        // a group that no longer exists would be invisible in the sidebar.
        if let groupID = snapshot.groupID, space.group(withID: groupID) == nil {
            snapshot.groupID = nil
        }
        snapshot.pinnedSiteID = nil
        let tab = Tab(restoring: snapshot, identity: snapshot.websiteDataIdentity ?? space.identity)
        if space.id != activeSpaceID { selectSpace(space) }
        insert(tab, into: space, at: space.tabs.count, select: true)
        return tab
    }

    /// Reopens the most recently closed window, restoring all its tabs.
    @discardableResult
    func reopenClosedWindow() -> [Tab] {
        guard let closed = closedWindows.popLast() else { return [] }
        return restore(closedWindow: closed)
    }

    /// Reopens a specific closed window by ID.
    @discardableResult
    func reopenClosedWindow(id: UUID) -> [Tab] {
        guard let index = closedWindows.firstIndex(where: { $0.id == id }) else { return [] }
        return restore(closedWindow: closedWindows.remove(at: index))
    }

    /// Reopens a specific closed window by index in closedWindows array.
    @discardableResult
    func reopenClosedWindow(at index: Int) -> [Tab] {
        guard index >= 0 && index < closedWindows.count else { return [] }
        return restore(closedWindow: closedWindows.remove(at: index))
    }

    private func restore(closedWindow closed: ClosedWindow) -> [Tab] {
        let space = spaces.first { $0.id == closed.spaceID } ?? activeSpace
        if space.id != activeSpaceID { selectSpace(space) }
        var restoredTabs: [Tab] = []
        for var snapshot in closed.tabs {
            if let groupID = snapshot.groupID, space.group(withID: groupID) == nil {
                snapshot.groupID = nil
            }
            snapshot.pinnedSiteID = nil
            let tab = Tab(restoring: snapshot, identity: snapshot.websiteDataIdentity ?? space.identity)
            insert(tab, into: space, at: space.tabs.count, select: false)
            restoredTabs.append(tab)
        }
        if let lastTab = restoredTabs.last {
            selectTab(lastTab)
        }
        return restoredTabs
    }

    /// Reopens all recently closed tabs and windows.
    @discardableResult
    func reopenAllClosedTabs() -> [Tab] {
        var restored: [Tab] = []
        while !closedWindows.isEmpty {
            restored.append(contentsOf: reopenClosedWindow())
        }
        while !closedTabs.isEmpty {
            if let tab = reopenClosedTab() {
                restored.append(tab)
            }
        }
        return restored
    }

    /// Clears both closed tabs and closed windows history.
    func clearRecentlyClosed() {
        closedTabs.removeAll()
        closedWindows.removeAll()
    }

    // MARK: - Archived tabs

    /// A tab that left the sidebar on its own, and the space it left from.
    ///
    /// Saved, unlike `closedTabs`. Closing is something the user did and can
    /// remember doing; archiving happens while they are not looking, so a list
    /// that emptied at quit would mean tabs disappearing with nothing to point
    /// at afterwards. The identifier is the record's own: the `Tab` is gone,
    /// and what is left is a photograph of it.
    struct ArchivedTab: Identifiable {
        let id: UUID
        var snapshot: SessionSnapshot.Tab
        var spaceID: Space.ID
        var archivedAt: Date

        init(id: UUID = UUID(), snapshot: SessionSnapshot.Tab, spaceID: Space.ID, archivedAt: Date) {
            self.id = id
            self.snapshot = snapshot
            self.spaceID = spaceID
            self.archivedAt = archivedAt
        }

        /// What to call it in the archive list, preferring the name the user
        /// gave it over the one the page did.
        var title: String {
            if let custom = snapshot.customName, !custom.isEmpty { return custom }
            if let page = snapshot.title, !page.isEmpty { return page }
            return snapshot.url.host() ?? snapshot.url.absoluteString
        }
    }

    /// Oldest first, every space's together. Each record names the space it
    /// left, and that is what the archive is filed by: a space's archive is the
    /// records that carry its id, and nothing in one space's archive is ever
    /// shown in, restored into, or cleared by another's. Reach it through
    /// `archivedTabs(in:)` rather than reading this array -- it is one store
    /// because it is one file, not because it is one list.
    private(set) var archivedTabs: [ArchivedTab] = []

    /// Bounded, because an archive that grows without limit is a session file
    /// that grows without limit; the cap is generous enough that reaching it
    /// means the setting is doing its job.
    ///
    /// Counted per space rather than across all of them. A shared ceiling
    /// would mean one busy space's sweep silently evicting the oldest records
    /// out of a quiet space's archive -- the space's own drawer emptying
    /// because of something that happened in a space the user was not even in.
    private static let archiveLimit = 500

    /// One space's archive, most recently archived first -- the order someone
    /// looking for "the thing that just vanished" reads in.
    func archivedTabs(in space: Space) -> [ArchivedTab] {
        archivedTabs
            .filter { $0.spaceID == space.id }
            .sorted { $0.archivedAt > $1.archivedAt }
    }

    /// Takes tabs out of the sidebar and into the archive, whole: the saved
    /// interaction state goes with them, so restoring one brings back its
    /// scroll position and its back-forward list rather than just an address.
    func archive(_ tabs: [Tab]) {
        var archived = 0
        // Collected as we go: `detach` takes the tab out of its space, so by
        // the end of the loop there is no way left to ask which space a tab
        // came from.
        var touched: Set<Space.ID> = []
        for tab in tabs {
            guard let space = spaces.first(where: { $0.index(of: tab) != nil }) else { continue }
            // A private space keeps nothing that outlives it -- not even this.
            // Archiving there would write to disk exactly what "private"
            // promised would never be written, so a private tab is left alone.
            guard !space.isPrivate else { continue }
            archivedTabs.append(
                ArchivedTab(snapshot: tab.snapshot(), spaceID: space.id, archivedAt: .now)
            )
            detach(tab, from: space)
            touched.insert(space.id)
            archived += 1
        }
        guard archived > 0 else { return }
        trimArchives(of: touched)
        Metrics.log("archive count=\(tabs.count) total=\(archivedTabs.count)")
        changes.send(.structure)
        scheduleSave()
        showToast?(.archived(count: archived, undo: { [weak self] in self?.undoArchive(archived) }))
    }

    /// Puts back everything the last sweep took, for the toast's Undo.
    ///
    /// Archiving is the only thing in the browser that removes a row without
    /// the user touching anything, so it is the one thing that has to offer the
    /// undo up front rather than leave it to be found later in a window.
    private func undoArchive(_ count: Int) {
        // Copied out first: `restoreArchived` removes from the same array.
        let restorable = Array(archivedTabs.suffix(count))
        for record in restorable { restoreArchived(record) }
    }

    /// Brings one back, into the space it left from or the active space if that
    /// space has gone. It returns awake and selected: restoring a tab is an act
    /// of wanting to read it.
    @discardableResult
    func restoreArchived(_ archived: ArchivedTab) -> Tab? {
        guard let index = archivedTabs.firstIndex(where: { $0.id == archived.id }) else { return nil }
        let record = archivedTabs.remove(at: index)
        let space = spaces.first { $0.id == record.spaceID } ?? activeSpace
        let tab = revive(record, into: space)
        if space.id != activeSpaceID { selectSpace(space) }
        insert(tab, into: space, at: space.tabs.count, select: true)
        scheduleSave()
        return tab
    }

    /// Puts a space's whole archive back where it came from, in the order it
    /// left: the sidebar ends up reading the way it did before the sweep, not
    /// reversed.
    ///
    /// The counterpart to Clear. Clear is the answer to "I am never going to
    /// want any of these"; this is the answer to the opposite, and without it
    /// the only way back from an archive of thirty tabs is thirty clicks.
    ///
    /// The rows go in without announcing themselves one at a time -- a `.tabs`
    /// per tab would rebuild and re-animate the sidebar's list once for every
    /// tab restored, which on a full archive is the difference between a list
    /// appearing and a list flickering into place.
    @discardableResult
    func restoreAllArchived(in space: Space) -> [Tab] {
        let records = archivedTabs
            .filter { $0.spaceID == space.id }
            .sorted { $0.archivedAt < $1.archivedAt }
        guard !records.isEmpty else { return [] }
        archivedTabs.removeAll { $0.spaceID == space.id }

        let restored = records.map { record -> Tab in
            let tab = revive(record, into: space)
            adopt(tab)
            space.insert(tab, at: space.tabs.count)
            return tab
        }
        // The one archived most recently ends up selected: it is the one a
        // user who has just emptied the archive went looking for.
        if space.activeTabID == nil, let last = restored.last {
            space.setActiveTabID(last.id)
        }
        if space.id != activeSpaceID { selectSpace(space) }
        if let last = restored.last { selectTab(last) }

        changes.send(.structure)
        changes.send(.tabs)
        changes.send(.activeTab)
        scheduleSave()
        return restored
    }

    /// One archived record as a tab again, ready to be put into `space`.
    private func revive(_ record: ArchivedTab, into space: Space) -> Tab {
        var snapshot = record.snapshot
        // Its folder may have been deleted while it sat in the archive; a tab
        // pointing at a group that no longer exists would be invisible.
        if let groupID = snapshot.groupID, space.group(withID: groupID) == nil {
            snapshot.groupID = nil
        }
        snapshot.pinnedSiteID = nil
        // A fresh clock. Restoring a tab and having the sweep archive it again
        // on the next pass -- because its saved `lastActiveAt` is still days old
        // -- would be the single most infuriating bug this feature could have.
        snapshot.lastActiveAt = .now
        return Tab(restoring: snapshot, identity: snapshot.websiteDataIdentity ?? space.identity)
    }

    /// Drops one from the archive without bringing it back.
    func forgetArchived(_ archived: ArchivedTab) {
        guard let index = archivedTabs.firstIndex(where: { $0.id == archived.id }) else { return }
        archivedTabs.remove(at: index)
        changes.send(.structure)
        scheduleSave()
    }

    /// Holds each named space's archive to `archiveLimit`, oldest out first.
    ///
    /// Only the spaces that just archived something are considered: a space
    /// nobody touched cannot have grown, and walking every space's records on
    /// every sweep to prove that is work for nothing.
    private func trimArchives(of spaceIDs: Set<Space.ID>) {
        for spaceID in spaceIDs {
            let theirs = archivedTabs.filter { $0.spaceID == spaceID }
            guard theirs.count > Self.archiveLimit else { continue }
            let dropped = Set(theirs.prefix(theirs.count - Self.archiveLimit).map(\.id))
            archivedTabs.removeAll { dropped.contains($0.id) }
        }
    }

    /// Empties one space's archive and leaves every other space's alone.
    ///
    /// The archive is filed by space and shown by space, so the Clear button
    /// under a space's list clears the list that is in front of the user. One
    /// change rather than one per row: the sidebar has no reason to rebuild its
    /// list once per archived tab.
    func clearArchive(in space: Space) {
        let kept = archivedTabs.filter { $0.spaceID != space.id }
        guard kept.count != archivedTabs.count else { return }
        archivedTabs = kept
        changes.send(.structure)
        scheduleSave()
    }

    /// Empties every space's archive at once. Nothing in the UI reaches this --
    /// Clear is per space -- but a wipe of the whole store is what resetting
    /// the browser means, and having it in one place keeps that honest.
    func clearArchive() {
        guard !archivedTabs.isEmpty else { return }
        archivedTabs.removeAll()
        changes.send(.structure)
        scheduleSave()
    }

    func selectTab(_ tab: Tab) {
        let space = activeSpace
        guard space.index(of: tab) != nil, space.activeTabID != tab.id else { return }

        space.setActiveTabID(tab.id)
        changes.send(.activeTab)
        scheduleSave()
    }

    /// Brings a tab to the front wherever it lives, changing Space if it is
    /// not in the current one. A web notification's click arrives with nothing
    /// but a tab identifier, and the tab it names may be anywhere -- or gone,
    /// which is why this answers rather than assuming.
    @discardableResult
    func revealTab(id: UUID) -> Tab? {
        guard let space = spaces.first(where: { $0.tabs.contains { $0.id == id } }),
              let tab = space.tabs.first(where: { $0.id == id }) else { return nil }
        if space.id != activeSpace.id { selectSpace(space) }
        selectTab(tab)
        return tab
    }

    /// 1-based, to match the Cmd-1 ... Cmd-9 menu items. Cmd-9 is the last tab.
    /// Tab `number` as the sidebar counts them, so Cmd-3 is the third row
    /// the user can see; a pinned site's tab is not listed and not counted.
    /// Past the end, nine and above mean the last tab.
    func selectTab(number: Int) {
        let tabs = activeSpace.listedTabs
        guard !tabs.isEmpty else { return }
        let index = tabs.indices.contains(number - 1) ? number - 1
            : number >= 9 ? tabs.count - 1
            : -1
        guard tabs.indices.contains(index) else { return }
        selectTab(tabs[index])
    }

    func selectTab(offsetBy offset: Int) {
        let tabs = activeSpace.tabs
        guard tabs.count > 1,
              let current = activeSpace.activeTabID,
              let index = tabs.firstIndex(where: { $0.id == current }) else { return }
        let wrapped = (index + offset % tabs.count + tabs.count) % tabs.count
        selectTab(tabs[wrapped])
    }

    func moveTab(from source: Int, to destination: Int) {
        activeSpace.move(from: source, to: destination)
        changes.send(.tabs)
        scheduleSave()
    }

    /// Reorders a top-level group, so dragging a group's header in the sidebar
    /// moves it. `before` is the group it should sit ahead of, or nil to send
    /// it past the last one.
    func moveGroup(_ group: TabGroup, before other: TabGroup?) {
        activeSpace.moveGroup(group, before: other)
        changes.send(.structure)
        scheduleSave()
    }

    // MARK: - Tab groups


    @discardableResult
    func createGroup(named name: String, emoji: String? = nil, containing tabs: [Tab] = []) -> TabGroup {
        let space = activeSpace
        let group = TabGroup(name: name, emoji: emoji, tint: space.color)
        space.addGroup(group)
        for tab in tabs where space.index(of: tab) != nil {
            tab.setGroupID(group.id)
        }
        changes.send(.structure)
        scheduleSave()
        return group
    }

    func rename(_ group: TabGroup, to name: String, emoji: String? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        group.name = trimmed
        if let emoji { group.emoji = emoji.isEmpty ? nil : emoji }
        changes.send(.structure)
        scheduleSave()
    }

    func toggleCollapsed(_ group: TabGroup) {
        group.isCollapsed.toggle()
        changes.send(.structure)
        scheduleSave()
    }

    /// Puts an emoji, a symbol or a picture on a folder -- or takes it off.
    ///
    /// The same three choices a space has, from the same menu and out of the
    /// same store, because they are the same feature: the only difference is
    /// what a folder falls back to when it wears nothing, which is its plate.
    func setIcon(_ icon: FolderIcon, for group: TabGroup) {
        guard group.icon != icon else { return }
        // The picture it was wearing goes as it is replaced. These files are
        // owned by the icon that names them and referred to by nothing else.
        if let old = group.icon.customFileName, old != icon.customFileName {
            SpaceIconStore.shared.remove(named: old)
        }
        group.setIcon(icon)
        changes.send(.structure)
        scheduleSave()
    }

    /// Repaints the plate behind a group: its fill, gradient and raised rim.
    func setAppearance(_ appearance: TabGroupAppearance, for group: TabGroup) {
        guard group.appearance != appearance else { return }
        group.appearance = appearance
        changes.send(.structure)
        scheduleSave()
    }

    /// Deleting a group frees its tabs rather than closing them.
    /// Removes a group. Its tabs move to the main list by default (they are
    /// only ungrouped); with `closingTabs` they are closed along with the group.
    @discardableResult
    func removeGroup(_ group: TabGroup, closingTabs: Bool = false) -> Bool {
        guard !group.isLocked else { return false }
        if closingTabs {
            for tab in activeSpace.tabs.filter({ $0.groupID == group.id }) {
                closeTab(tab)
            }
        }
        // Its picture goes with it, for the same reason a deleted space's
        // does: the file is the icon's, and the icon is going.
        if let fileName = group.icon.customFileName {
            SpaceIconStore.shared.remove(named: fileName)
        }
        activeSpace.removeGroup(group)
        changes.send(.structure)
        scheduleSave()
        return true
    }

    func setLocked(_ locked: Bool, for group: TabGroup) {
        guard locked != group.isLocked else { return }
        group.isLocked = locked
        changes.send(.structure)
        scheduleSave()
    }

    func move(_ tab: Tab, to group: TabGroup?) {
        let space = activeSpace
        guard space.index(of: tab) != nil else { return }
        guard group == nil || space.group(withID: group!.id) != nil else { return }
        tab.setGroupID(group?.id)
        changes.send(.structure)
        scheduleSave()
    }

    // MARK: - Pinned sites

    func pinActiveTab() {
        guard let tab = activeTab else { return }
        pin(tab)
    }


    func isPinned(_ tab: Tab) -> Bool {
        tab.pinnedSiteID != nil || activeSpace.pinnedSites.contains { $0.matches(tab.url) }
    }

    /// Turns a tab into a tile. The tab becomes the tile's own, so it leaves
    /// the list rather than showing the same site twice.
    func pin(_ tab: Tab) {
        let space = activeSpace
        guard space.index(of: tab) != nil, !isPinned(tab) else { return }
        let site = PinnedSite(url: tab.url, title: tab.displayTitle,
                              websiteDataIdentity: tab.identity == space.identity ? nil : tab.identity)
        space.addPinnedSite(site)
        tab.setPinnedSiteID(site.id)
        changes.send(.structure)
        scheduleSave()
    }

    /// Unpins a tab if it was pinned as a tile shortcut.
    func unpin(_ tab: Tab) {
        if let site = activeSpace.pinnedSites.first(where: { $0.id == tab.pinnedSiteID || $0.matches(tab.url) }) {
            removePinnedSite(site)
        }
    }

    func removePinnedSite(_ site: PinnedSite) {
        // The tab outlives the shortcut and rejoins the list, rather than
        // disappearing with a tile the user only meant to unpin.
        activeSpace.tab(forPin: site.id)?.setPinnedSiteID(nil)
        activeSpace.removePinnedSite(site)
        changes.send(.structure)
        scheduleSave()
    }

    func movePinnedSite(from source: Int, to destination: Int) {
        activeSpace.movePinnedSite(from: source, to: destination)
        changes.send(.structure)
        scheduleSave()
    }

    /// Opening a pin reuses a tab already on that site rather than piling up
    /// near-duplicates, which is the whole reason a pin is not a tab.
    func openPinnedSite(_ site: PinnedSite) {
        let space = activeSpace
        if let existing = space.tab(forPin: site.id) {
            selectTab(existing)
            return
        }
        // An existing tab already on that site is adopted rather than
        // duplicated -- restoring a session, or pinning the page you are on.
        let identity = site.websiteDataIdentity ?? space.identity
        if let onSite = space.tabs.first(where: {
            $0.pinnedSiteID == nil && $0.identity == identity && site.matches($0.url)
        }) {
            onSite.setPinnedSiteID(site.id)
            selectTab(onSite)
            changes.send(.structure)
            scheduleSave()
            return
        }
        let tab = newTab(url: site.url, websiteDataIdentity: identity)
        tab.setPinnedSiteID(site.id)
        changes.send(.structure)
        scheduleSave()
    }

    // MARK: - Suspension

    /// X opens before its film is done or known to fit, so its button may have to wait.
    private func offerForX(_ post: NotePostInbox.Post) -> VideoOffer {
        let offer = VideoOffer(note: post.note, hosts: post.hosts, isExpected: post.awaitsVideo || post.video != nil,
                               ends: .now.addingTimeInterval(Tab.postingTime))
        offer.onWait = { [weak self] in
            self?.tellAboutPost("Video chưa xong, Kit sẽ tự đưa vào khi xong. Bấm nút hình lần nữa để tự chọn tệp.")
        }
        offer.onGiveUp = { [weak self] in
            self?.tellAboutPost("Chưa có video. Bấm nút hình trên X để tự chọn tệp.")
        }
        return offer
    }

    /// Brings the film of `post` to the X posts of the same note that are still open.
    @discardableResult
    func bringVideoToX(_ post: NotePostInbox.Post) -> Task<Void, Never>? {
        guard let video = post.video, let note = post.note else { return nil }
        let offers = allTabs.compactMap(\.videoOffer).filter { $0.note == note && $0.hosts == Tab.postingHosts }
        guard !offers.isEmpty else { return nil }
        return Task { [weak self] in
            if let problem = await VideoOffer.problemOnX(video) {
                offers.forEach { $0.expectNothing() }
                self?.tellAboutPost(problem)
                return
            }
            let given = offers.map { $0.arrive(video) }.contains(true)
            let news = given ? "Đã đưa video vào bài X." : "Video đã sẵn. Bấm nút hình trên X, Kit tự đưa video vào."
            // Of a note posted again, the film is there at once and must not replace the hint.
            let more = post.isForX ? post.hint : "Facebook cũng đã mở ở tab khác."
            self?.tellAboutPost([news, more].compactMap(\.self).joined(separator: "\n"))
        }
    }

    private func tellAboutPost(_ message: String) {
        showToast?(Toast(symbolName: "film", message: message, duration: 12, identity: "note-post"))
    }

    var allTabs: [Tab] { spaces.flatMap(\.tabs) }

    var visibleTabIDs: Set<Tab.ID> {
        if let activeTab { return [activeTab.id] }
        return []
    }

    /// Releases the web views of tabs that are not on screen. The tabs stay in
    /// the sidebar and come back exactly where they were when next shown.
    func suspend(_ tabs: [Tab]) {
        let protected = visibleTabIDs
        var suspended = 0
        for tab in tabs where !protected.contains(tab.id) {
            tab.unload()
            suspended += 1
        }
        Metrics.log("suspend asked=\(tabs.count) suspended=\(suspended) stillLoaded=\(allTabs.count { $0.isLoaded })")
    }

    // MARK: - History

    func historySuggestions(matching prefix: String, limit: Int = 8) async -> [HistoryEntry] {
        guard let database else { return [] }
        return (try? await database.suggestions(matching: prefix, limit: limit)) ?? []
    }

    func searchHistory(query: String, limit: Int = 50) async -> [HistoryEntry] {
        guard let database, !settings.historyDisabled else { return [] }
        if query.isEmpty { return await recentHistory(limit: limit) }
        return (try? await database.searchHistory(query: query, limit: limit)) ?? []
    }

    func topSites(limit: Int = 8) async -> [HistoryEntry] {
        guard let database else { return [] }
        return (try? await database.topSites(limit: limit)) ?? []
    }

    func recentHistory(limit: Int = 100) async -> [HistoryEntry] {
        guard let database else { return [] }
        return (try? await database.recentHistory(limit: limit)) ?? []
    }

    func removeHistorySuggestion(_ url: URL) async {
        do {
            try await database?.deleteHistory(for: url)
        } catch {
            reportHistoryFailure()
        }
    }

    func clearWebsiteDataAndHistory(for host: String, from identity: Space.Identity) async -> Bool {
        if identity.isPrivate {
            await WebsiteData.removeData(forHost: host, in: [identity])
            return true
        }
        guard clearingWebsiteHosts.insert(host).inserted else { return false }
        defer { clearingWebsiteHosts.remove(host) }
        await WebsiteData.removeData(forHost: host, in: storedIdentities)
        do {
            try await database?.deleteHistory(forWebsite: host)
        } catch {
            reportHistoryFailure()
            return false
        }
        closedTabs.removeAll { WebsiteData.contains($0.url, within: host) }
        closedWindows = closedWindows.compactMap { window in
            let tabs = window.tabs.filter { !WebsiteData.contains($0.url, within: host) }
            guard !tabs.isEmpty else { return nil }
            return ClosedWindow(id: window.id, title: window.title, spaceID: window.spaceID,
                                tabs: tabs, closedAt: window.closedAt)
        }
        return true
    }

    /// Forgets every visit. Asked for from the menu, so a failure is said out
    /// loud rather than left as a silent no-op the user would read as success.
    func clearHistory() {
        guard let database else { return }
        Task {
            do {
                try await database.clearHistory()
            } catch {
                reportHistoryFailure()
            }
        }
    }

    // MARK: - Bookmarks

    var activeTabIsBookmarked: Bool {
        guard let url = activeTab?.url else { return false }
        return bookmarks.contains { $0.url == url }
    }

    /// Pushes the Browsing pane's web preferences to every page already open.
    func applyWebPreferences() {
        for tab in allTabs {
            guard let preferences = tab.currentWebView?.configuration.preferences else { continue }
            preferences.minimumFontSize = settings.effectiveMinimumFontSize
            preferences.tabFocusesLinks = settings.tabFocusesLinks
        }
    }

    /// Removes history older than the retention setting, if there is one.
    ///
    /// Scheduled, not asked for: it runs at launch and when the setting
    /// changes. A failure is not something to interrupt someone with mid-task,
    /// and the next launch tries again, so this one stays best-effort.
    func pruneHistory() {
        guard let database, let cutoff = settings.historyRetention.cutoff() else { return }
        Task { try? await database.deleteHistory(before: cutoff) }
    }

    /// Says that history could not be cleared, once, wherever it was tried
    /// from. One identity, so Clear History and a reset do not stack two
    /// identical messages.
    private func reportHistoryFailure() {
        showToast?(Toast(
            symbolName: "exclamationmark.triangle",
            message: "Could not clear your history",
            identity: "clear-history"
        ))
    }

    /// Every space's identity that keeps data on disk.
    var storedIdentities: [Space.Identity] {
        var identities = Set(spaces.map(\.identity))
        identities.formUnion(retainedWebsiteDataIdentities)
        identities.formUnion(allTabs.map(\.identity))
        identities.insert(.standard)
        return identities.filter { !$0.isPrivate }
    }

    /// Cookies gone from every space, on the schedule the user set.
    func deleteCookiesIfDue() {
        guard settings.cookieDeletion.isDue(lastDeletion: settings.lastCookieDeletion) else { return }
        let identities = storedIdentities
        Task {
            await WebsiteData.removeAll(types: WebsiteData.cookieTypes, for: identities)
            settings.lastCookieDeletion = .now
        }
    }

    /// Everything browsed: history, every space's website data, the closed
    /// tab list. Spaces, bookmarks and settings stay; they are the user's
    /// work, not the web's residue.
    func resetBrowsingData() async {
        closedTabs.removeAll()
        if let database {
            do {
                try await database.clearHistory()
            } catch {
                reportHistoryFailure()
            }
        }
        await WebsiteData.removeAll(for: storedIdentities)
        settings.lastCookieDeletion = .now
        for tab in allTabs where tab.isLoaded { tab.reload() }
    }

    /// Clears cookies, cache, databases and website data for the given space,
    /// and reloads any open tabs in that space.
    func clearSpaceData(for space: Space) async {
        await WebsiteData.clearSpaceData(for: space.identity)
        for tab in space.tabs where tab.isLoaded {
            tab.reload()
        }
        changes.send(.tabs)
    }

    /// Clears data for the currently active space.
    func clearActiveSpaceData() async {
        await clearSpaceData(for: activeSpace)
    }

    /// Adds bookmarks read from another browser's file, keeping the folders
    /// they came in. Duplicates by address update the title and folder rather
    /// than doubling up.
    func importBookmarks(_ entries: [BookmarkImporter.Entry]) async -> Int {
        guard let database, !entries.isEmpty else { return 0 }
        // `bookmarks()` orders by `created_at` descending, so the first entry
        // is stamped latest and stays first; a millisecond step keeps a whole
        // export in source order without spreading it across real time.
        let base = Date()
        let items = entries.enumerated().map { index, entry in
            (url: entry.url,
             title: entry.title,
             folder: entry.folderPath.joined(separator: "/"),
             date: base.addingTimeInterval(-Double(index) * 0.001))
        }
        let added: Int
        do {
            added = try await database.importBookmarks(items)
        } catch {
            // The pane that asked shows the count it gets back, and a bare "0"
            // with no explanation reads as "your file had nothing in it".
            added = 0
            showToast?(Toast(
                symbolName: "exclamationmark.triangle",
                message: "Could not import your bookmarks",
                identity: "import-bookmarks"
            ))
        }
        loadBookmarks()
        return added
    }

    /// Adds history read from another browser's file. The key each page is
    /// matched on is generated the same way a live visit's is, so imported
    /// pages surface in the omnibox exactly as browsed ones do. Returns how
    /// many pages were added.
    func importHistory(_ visits: [HistoryImporter.Visit]) async -> Int {
        guard let database, !visits.isEmpty else { return 0 }
        let items = visits.map { visit in
            (url: visit.url,
             title: visit.title,
             key: AddressFormatter.display(visit.url),
             date: visit.lastVisited)
        }
        return (try? await database.importVisits(items)) ?? 0
    }

    /// Opens the tabs another browser had, gathered into one new group in the
    /// active space. They are inserted straight into that space rather than
    /// through `newTab`, so routing rules do not scatter an import across
    /// spaces, and none is selected -- an import should not yank the user to a
    /// page. Restored (not fresh) tabs carry their title before they load, the
    /// way a relaunch does. Returns how many tabs were opened.
    @discardableResult
    func importTabs(_ imported: [TabSessionImporter.Tab], groupName: String) -> Int {
        guard !imported.isEmpty else { return 0 }
        let space = activeSpace
        var opened: [Tab] = []
        for item in imported {
            let snapshot = SessionSnapshot.Tab(
                url: item.url,
                title: item.title.isEmpty ? nil : item.title,
                groupID: nil,
                customName: nil,
                pinnedSiteID: nil,
                interactionState: nil
            )
            let tab = Tab(restoring: snapshot, identity: snapshot.websiteDataIdentity ?? space.identity)
            insert(tab, into: space, at: space.tabs.count, select: false)
            opened.append(tab)
        }
        createGroup(named: groupName, containing: opened)
        return opened.count
    }

    /// Injects cookies read from another browser into the active space's own
    /// store, so the sites the user was signed into there are signed in here.
    /// The space's loaded pages reload so they pick the session up. Returns how
    /// many cookies were set. Cookies are per space, so an import lands in the
    /// space in front, not across all of them.
    func importCookies(_ cookies: [CookieImporter.Cookie]) async -> Int {
        let store = WebEnvironment.shared.dataStore(for: activeSpace.identity).httpCookieStore
        var count = 0
        for cookie in cookies {
            guard let httpCookie = Self.httpCookie(from: cookie) else { continue }
            await withCheckedContinuation { continuation in
                store.setCookie(httpCookie) { continuation.resume() }
            }
            count += 1
        }
        for tab in activeSpace.tabs where tab.isLoaded { tab.reload() }
        return count
    }

    private static func httpCookie(from cookie: CookieImporter.Cookie) -> HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: cookie.name,
            .value: cookie.value,
            .domain: cookie.domain,
            .path: cookie.path
        ]
        if let expires = cookie.expires { properties[.expires] = expires }
        if cookie.isSecure { properties[.secure] = "TRUE" }
        return HTTPCookie(properties: properties)
    }

    /// The space links from other apps land in when the General pane says
    /// "Default space": the chosen one, else the first.
    var defaultSpace: Space {
        spaces.first { $0.id == settings.defaultSpaceID } ?? spaces[0]
    }

    /// Bookmarks every tab in the active space that is not bookmarked already.
    func bookmarkAllTabs() {
        guard let database else { return }
        let known = Set(bookmarks.map(\.url))
        let pages = activeSpace.tabs
            .filter { !known.contains($0.url) }
            .map { ($0.url, $0.displayTitle) }
        guard !pages.isEmpty else { return }
        Task {
            for (url, title) in pages {
                try? await database.addBookmark(url: url, title: title)
            }
            loadBookmarks()
        }
    }

    enum BookmarkLibraryError: Error {
        case unavailable
        case invalidFolderName
    }

    func saveBookmark(url: URL, title: String, folder: String) async throws {
        guard let database else { throw BookmarkLibraryError.unavailable }
        try await database.saveBookmark(url: url, title: title, folder: folder)
        await refreshBookmarkLibrary()
    }

    func createBookmarkFolder(named name: String, in parent: String) async throws -> String {
        guard let database else { throw BookmarkLibraryError.unavailable }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/") else { throw BookmarkLibraryError.invalidFolderName }
        let path = parent.isEmpty ? name : "\(parent)/\(name)"
        try await database.createBookmarkFolder(path)
        await refreshBookmarkLibrary()
        return path
    }

    func moveBookmark(_ bookmark: Bookmark, to folder: String) async throws {
        guard let database else { throw BookmarkLibraryError.unavailable }
        try await database.updateBookmark(url: bookmark.url, folder: folder)
        await refreshBookmarkLibrary()
    }

    /// Puts `bookmark` at `index` in `bookmarks`, the order the start page,
    /// the bookmarks bar and the manager all list them in.
    func moveBookmark(_ bookmark: Bookmark, toIndex index: Int) async throws {
        guard let database else { throw BookmarkLibraryError.unavailable }
        try await database.moveBookmark(url: bookmark.url, toIndex: index)
        await refreshBookmarkLibrary()
    }

    func removeBookmark(_ bookmark: Bookmark) async throws {
        guard let database else { throw BookmarkLibraryError.unavailable }
        try await database.removeBookmark(url: bookmark.url)
        await refreshBookmarkLibrary()
    }

    private func loadBookmarks() {
        Task { await refreshBookmarkLibrary() }
    }

    func refreshBookmarkLibrary() async {
        guard let database else { return }
        guard let loaded = try? await database.bookmarkLibrary(),
              loaded.bookmarks != bookmarks || loaded.folders != bookmarkFolders else { return }
        bookmarks = loaded.bookmarks
        bookmarkFolders = loaded.folders
        changes.send(.bookmarks)
    }

    func setBookmarkTags(_ tags: [String], for url: URL) async {
        guard let database else { return }
        try? await database.setBookmarkTags(tags, for: url)
        loadBookmarks()
    }

    func addBookmarkTag(_ tag: String, to url: URL) async {
        guard let database else { return }
        try? await database.addBookmarkTag(tag, to: url)
        loadBookmarks()
    }

    func removeBookmarkTag(_ tag: String, from url: URL) async {
        guard let database else { return }
        try? await database.removeBookmarkTag(tag, from: url)
        loadBookmarks()
    }

    func findDuplicateBookmarks() async -> [[Bookmark]] {
        guard let database else { return [] }
        return (try? await database.findDuplicateBookmarks()) ?? []
    }

    @discardableResult
    func cleanupDuplicateBookmarks() async -> Int {
        guard let database else { return 0 }
        let count = (try? await database.cleanupDuplicateBookmarks()) ?? 0
        if count > 0 {
            loadBookmarks()
        }
        return count
    }


    // MARK: - Persistence

    /// Writes the session after a short delay, collapsing bursts of changes.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Writes immediately. Called on quit, where a delayed write would be lost.
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        try? sessionStore.save(snapshot())
    }

    func snapshot() -> SessionSnapshot {
        SessionSnapshot(
            spaces: spaces.map { space in
                SessionSnapshot.Space(
                    id: space.id,
                    name: space.name,
                    // A private space keeps its name and its colour, and
                    // nothing it browsed: "not written to disk" includes the
                    // list of what was open.
                    tabs: space.isPrivate ? [] : space.tabs.map { $0.snapshot() },
                    activeTabIndex: space.isPrivate ? nil : space.activeTab.flatMap { space.index(of: $0) },
                    identity: space.identity,
                    theme: space.theme.rawValue,
                    border: space.border,
                    look: space.look,
                    groups: space.groups.map {
                        SessionSnapshot.Group(
                            id: $0.id,
                            name: $0.name,
                            emoji: $0.emoji,
                            tint: $0.tint.hexString,
                            appearance: $0.appearance.isStandard ? nil : $0.appearance,
                            isCollapsed: $0.isCollapsed,
                            parentID: $0.parentID,
                            symbolName: $0.symbolName,
                            iconFileName: $0.iconFileName,
                            isLocked: $0.isLocked ? true : nil
                        )
                    },
                    pinnedSites: space.pinnedSites.map {
                        SessionSnapshot.Pinned(id: $0.id, url: $0.url, title: $0.title, websiteDataIdentity: $0.websiteDataIdentity)
                    },
                    archiveHours: space.archiveHours,
                    // Written in the order archived, so the list restores the
                    // way it was built; the reading order is applied on the way
                    // out, in `archivedTabs(in:)`.
                    archivedTabs: space.isPrivate ? nil : archivedTabs
                        .filter { $0.spaceID == space.id }
                        .map { SessionSnapshot.Archived(tab: $0.snapshot, archivedAt: $0.archivedAt) },
                    downloadsDirectoryPath: space.downloadsDirectoryPath,
                    bookmarkFolder: space.bookmarkFolder,
                    enabledExtensionIDs: space.enabledExtensionIDs.map(Array.init),
                    passwordVaultAccount: space.passwordVaultAccount,
                    customProxy: space.customProxy,
                    searchEngineID: space.searchEngineID,
                    userAgent: space.userAgent,
                    sleepMinutes: space.sleepMinutes,
                    defaultZoom: space.defaultZoom,
                    icon: space.icon
                )
            },
            activeSpaceIndex: spaces.firstIndex { $0.id == activeSpaceID } ?? 0,
            retainedWebsiteDataIdentities: retainedWebsiteDataIdentities.isEmpty ? nil : Array(retainedWebsiteDataIdentities)
        )
    }

    /// Restores the spaces, migrating a session written while profiles were
    /// separate from spaces.
    ///
    /// Back then several spaces could share one profile, and one data store.
    /// Consolidates old workspaces without moving WebKit cookies or discarding tabs.
    static func singleBrowsingSnapshot(_ snapshot: SessionSnapshot) -> SessionSnapshot {
        let persistent = zip(snapshot.spaces.indices, resolvedIdentities(in: snapshot))
            .filter { !$0.1.isPrivate }
        guard let primary = persistent.first(where: { $0.1 == .standard }) ?? persistent.first else {
            return SessionSnapshot(spaces: [SessionSnapshot.Space(name: "Kit", identity: .standard)],
                                   activeSpaceIndex: 0)
        }
        if snapshot.spaces.count == 1 { return snapshot }

        var collection = snapshot.spaces[primary.0]
        collection.identity = primary.1
        collection.tabs = []
        collection.groups = []
        collection.pinnedSites = []
        collection.archivedTabs = []
        collection.activeTabIndex = nil
        var groupIDs = Set<UUID>()
        var pinIDs = Set<UUID>()

        for (index, identity) in persistent {
            let source = snapshot.spaces[index]
            if index == snapshot.activeSpaceIndex, !source.tabs.isEmpty {
                let activeIndex = source.activeTabIndex ?? 0
                collection.activeTabIndex = collection.tabs.count
                    + (source.tabs.indices.contains(activeIndex) ? activeIndex : 0)
            }

            func preservingIdentity(_ tab: SessionSnapshot.Tab) -> SessionSnapshot.Tab {
                var tab = tab
                if tab.websiteDataIdentity == nil, identity != primary.1 {
                    tab.websiteDataIdentity = identity
                }
                return tab
            }

            collection.tabs.append(contentsOf: source.tabs.map(preservingIdentity))
            collection.groups?.append(contentsOf: (source.groups ?? []).filter { groupIDs.insert($0.id).inserted })
            collection.pinnedSites?.append(contentsOf: (source.pinnedSites ?? []).compactMap { pin in
                guard pinIDs.insert(pin.id).inserted else { return nil }
                var pin = pin
                if pin.websiteDataIdentity == nil, identity != primary.1 {
                    pin.websiteDataIdentity = identity
                }
                return pin
            })
            collection.archivedTabs?.append(contentsOf: (source.archivedTabs ?? []).map {
                SessionSnapshot.Archived(tab: preservingIdentity($0.tab), archivedAt: $0.archivedAt)
            })
        }

        let retained = Set(snapshot.retainedWebsiteDataIdentities ?? [])
            .union(persistent.map { $0.1 }).filter { !$0.isPrivate }
        return SessionSnapshot(spaces: [collection], activeSpaceIndex: 0,
                               retainedWebsiteDataIdentities: Array(retained))
    }

    /// A data store can belong to only one space now, so the first space that
    /// used a profile keeps its store -- and its logins -- and any other space
    /// that shared it starts signed out with a store of its own. A space whose
    /// profile was private or is missing takes the default store if no space
    /// has it yet, which is where that space's pages were loading from before.
    private static func resolvedIdentities(in snapshot: SessionSnapshot) -> [Space.Identity] {
        let legacyProfiles = snapshot.profiles ?? []
        var claimed: Set<Space.Identity> = []

        return snapshot.spaces.map { stored in
            if let identity = stored.identity {
                claimed.insert(identity)
                return identity
            }
            let profile = legacyProfiles.first { $0.id == stored.profileID }
            let inherited: Space.Identity = switch profile?.kind {
            case .isolated(let identifier): .isolated(identifier)
            case .standard, .ephemeral, nil: .standard
            }
            return claimed.insert(inherited).inserted ? inherited : .makeIsolated()
        }
    }

    static func spaces(from snapshot: SessionSnapshot) -> [Space]? {
        let legacyProfiles = snapshot.profiles ?? []
        let spaces = zip(snapshot.spaces, resolvedIdentities(in: snapshot)).map { stored, identity -> Space in
            let legacyTheme = legacyProfiles.first { $0.id == stored.profileID }?.theme
            let space = Space(
                id: stored.id ?? UUID(),
                name: stored.name,
                identity: identity,
                theme: SpaceTheme(storedValue: stored.theme ?? legacyTheme),
                border: stored.border ?? .none,
                look: stored.look ?? SpaceLook(),
                archiveHours: stored.archiveHours,
                downloadsDirectoryPath: stored.downloadsDirectoryPath,
                bookmarkFolder: stored.bookmarkFolder,
                enabledExtensionIDs: stored.enabledExtensionIDs.map(Set.init),
                passwordVaultAccount: stored.passwordVaultAccount,
                customProxy: stored.customProxy,
                searchEngineID: stored.searchEngineID,
                userAgent: stored.userAgent,
                sleepMinutes: stored.sleepMinutes,
                defaultZoom: stored.defaultZoom
            )
            space.icon = stored.icon ?? .automatic
            WebEnvironment.shared.setFonts(space.look.fonts, for: space.identity)
            let groups = (stored.groups ?? []).map {
                TabGroup(
                    id: $0.id,
                    name: $0.name,
                    emoji: $0.emoji,
                    tint: NSColor(hexString: $0.tint) ?? .controlAccentColor,
                    appearance: $0.appearance ?? .standard,
                    isCollapsed: $0.isCollapsed,
                    parentID: $0.parentID,
                    symbolName: $0.symbolName,
                    iconFileName: $0.iconFileName,
                    isLocked: $0.isLocked ?? false
                )
            }
            space.restore(
                groups: groups,
                pinnedSites: (stored.pinnedSites ?? []).map {
                    PinnedSite(id: $0.id, url: $0.url, title: $0.title, websiteDataIdentity: $0.websiteDataIdentity)
                }
            )

            // A parent that did not survive the restore leaves a root folder
            // rather than an invisible one.
            let knownGroupIDs = Set(groups.map(\.id))
            for group in groups where group.parentID.map({ !knownGroupIDs.contains($0) }) ?? false {
                group.parentID = nil
            }
            for tab in stored.tabs {
                var tab = tab
                // A tab whose group is gone becomes ungrouped rather than
                // invisible in the sidebar.
                if let id = tab.groupID, !knownGroupIDs.contains(id) { tab.groupID = nil }
                space.insert(Tab(restoring: tab, identity: tab.websiteDataIdentity ?? identity), at: space.tabs.count)
            }
            if let index = stored.activeTabIndex, space.tabs.indices.contains(index) {
                space.setActiveTabID(space.tabs[index].id)
            } else {
                space.setActiveTabID(space.tabs.first?.id)
            }
            return space
        }
        return spaces.isEmpty ? nil : spaces
    }

    /// Merges spaces, folders, pinned sites, and tabs from a snapshot into the current session.
    func mergeSnapshot(_ snapshot: SessionSnapshot, mergeTabs: Bool = true) {
        let snapshot = usesSingleBrowsingCollection ? Self.singleBrowsingSnapshot(snapshot) : snapshot
        guard let incomingSpaces = Self.spaces(from: snapshot), !incomingSpaces.isEmpty else { return }
        if usesSingleBrowsingCollection {
            retainedWebsiteDataIdentities.formUnion(snapshot.retainedWebsiteDataIdentities ?? [])
            retainedWebsiteDataIdentities.formUnion(incomingSpaces.map(\.identity))
        }

        for incomingSpace in incomingSpaces {
            if let existing = (usesSingleBrowsingCollection ? activeSpace : nil) ?? spaces.first(where: {
                $0.name.localizedCaseInsensitiveCompare(incomingSpace.name) == .orderedSame
            }) {
                // Merge groups
                let existingGroupIDs = Set(existing.groups.map(\.id))
                for group in incomingSpace.groups where !existingGroupIDs.contains(group.id) {
                    existing.addGroup(group)
                }

                // Merge pinned sites
                let existingPinIDs = Set(existing.pinnedSites.map(\.id))
                for var pin in incomingSpace.pinnedSites where !existingPinIDs.contains(pin.id) {
                    let identity = pin.websiteDataIdentity ?? incomingSpace.identity
                    if existing.pinnedSites.contains(where: {
                        ($0.websiteDataIdentity ?? existing.identity) == identity && $0.matches(pin.url)
                    }) { continue }
                    if identity != existing.identity { pin.websiteDataIdentity = identity }
                    existing.addPinnedSite(pin)
                }

                // Merge tabs if enabled
                if mergeTabs {
                    let existingURLs = Dictionary(grouping: existing.tabs, by: \.identity)
                        .mapValues { Set($0.map(\.url)) }
                    for tab in incomingSpace.tabs where !(existingURLs[tab.identity]?.contains(tab.url) ?? false) {
                        adopt(tab)
                        existing.insert(tab, at: existing.tabs.count)
                    }
                }
            } else {
                for tab in incomingSpace.tabs { adopt(tab) }
                if incomingSpace.tabs.isEmpty {
                    let tab = Tab(url: settings.newTabURL(isPrivate: incomingSpace.isPrivate), identity: incomingSpace.identity)
                    adopt(tab)
                    incomingSpace.insert(tab, at: 0)
                }
                spaces.append(incomingSpace)
            }
        }

        changes.send(.spaces)
        changes.send(.tabs)
        changes.send(.structure)
        scheduleSave()
    }

    /// Replaces the session completely with the snapshot.
    func replaceWithSnapshot(_ snapshot: SessionSnapshot) {
        let snapshot = usesSingleBrowsingCollection ? Self.singleBrowsingSnapshot(snapshot) : snapshot
        guard let newSpaces = Self.spaces(from: snapshot), !newSpaces.isEmpty else { return }

        for tab in allTabs { forget(tab) }
        self.spaces = newSpaces
        if usesSingleBrowsingCollection {
            retainedWebsiteDataIdentities.formUnion(snapshot.retainedWebsiteDataIdentities ?? [])
            archivedTabs = zip(newSpaces, snapshot.spaces).flatMap { space, stored in
                (stored.archivedTabs ?? []).map {
                    ArchivedTab(snapshot: $0.tab, spaceID: space.id, archivedAt: $0.archivedAt)
                }
            }
        }
        let index = min(max(snapshot.activeSpaceIndex, 0), newSpaces.count - 1)
        self.activeSpaceID = newSpaces[index].id

        for space in newSpaces {
            for tab in space.tabs { adopt(tab) }
            if space.tabs.isEmpty {
                let tab = Tab(url: settings.newTabURL(isPrivate: space.isPrivate), identity: space.identity)
                adopt(tab)
                space.insert(tab, at: 0)
            }
        }

        changes.send(.spaces)
        changes.send(.tabs)
        changes.send(.activeTab)
        changes.send(.structure)
        scheduleSave()
    }

    /// Fetches all bookmarks asynchronously.
    func allBookmarks() async -> [Bookmark] {
        guard let database else { return bookmarks }
        return (try? await database.bookmarks()) ?? bookmarks
    }

    /// Imports sync bookmarks into the database and reloads bookmarks.
    /// The newest visits, for the sync archive. Nothing when history is
    /// off, so a device that keeps no history contributes none.
    func recentVisits(limit: Int = SyncArchive.historyLimit) async -> [SyncVisit] {
        guard let database, !settings.historyDisabled else { return [] }
        return (try? await database.recentVisits(limit: limit)) ?? []
    }

    /// Visits from other devices; the ones already here are skipped.
    @discardableResult
    func importSyncVisits(_ visits: [SyncVisit]) async -> Int {
        guard let database, !visits.isEmpty else { return 0 }
        return (try? await database.mergeVisits(visits)) ?? 0
    }

    func importBackupBookmarks(_ items: [SyncBookmark]) async throws {
        guard !items.isEmpty else { return }
        guard let database else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Kit’s bookmarks database is unavailable."
            ])
        }
        let tuples = items.map { ($0.url, $0.title, $0.folder, $0.created) }
        try await database.importBookmarks(tuples)
        loadBookmarks()
    }


    // MARK: - Bookkeeping

    private func insert(_ tab: Tab, into space: Space, at index: Int, select: Bool) {
        adopt(tab)
        space.insert(tab, at: index)
        if select || space.activeTabID == nil {
            space.setActiveTabID(tab.id)
        }

        if space.id == activeSpaceID {
            changes.send(.tabs)
            if space.activeTabID == tab.id { changes.send(.activeTab) }
        }
        scheduleSave()
    }

    private func adopt(_ tab: Tab) {
        tab.delegate = self
        tabSubscriptions[tab.id] = tab.didChange.sink { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.changes.send(.tab(tab))
            self.scheduleSave()
        }
    }

    /// Stops presenting updates from a tab before releasing its web view.
    private func forget(_ tab: Tab) {
        // Unload publishes a change while the tab is still selected. Stop
        // forwarding changes first so the window cannot recreate its page.
        tabSubscriptions[tab.id] = nil
        tab.delegate = nil
        if tab.isInPictureInPicture {
            tab.exitPictureInPicture()
        }
        WebNotificationCentre.shared.forget(tabID: tab.id)
        tab.discard()
        TabNameStore.shared.forget(tab.id)
    }
}

extension BrowserSession: TabDelegate {
    func tab(_ tab: Tab, requestsNewTabWith configuration: WKWebViewConfiguration) -> Tab {
        adoptChildTab(of: tab, configuration: configuration)
    }

    func tab(_ tab: Tab, requestsOpenInNewTab url: URL, select: Bool, atEnd: Bool) -> Bool {
        guard let space = spaces.first(where: { $0.index(of: tab) != nil }),
              let index = space.index(of: tab) else { return false }
        let opened = Tab(url: url, identity: tab.identity)
        insert(opened, into: space, at: atEnd ? space.tabs.count : index + 1, select: select && space.id == activeSpaceID)
        return true
    }

    func tab(_ tab: Tab, didVisit url: URL, title: String) {
        guard let database, !settings.historyDisabled, !tab.isPrivate,
              !clearingWebsiteHosts.contains(where: { WebsiteData.contains(url, within: $0) }) else { return }
        let key = AddressFormatter.display(url)
        Task { try? await database.recordVisit(url: url, title: title, key: key) }
    }

    func tab(_ tab: Tab, didRetitle url: URL, to title: String) {
        guard let database, !settings.historyDisabled, !tab.isPrivate else { return }
        Task { try? await database.updateLatestVisitTitle(url: url, title: title) }
    }

}
