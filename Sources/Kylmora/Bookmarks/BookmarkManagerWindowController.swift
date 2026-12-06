import AppKit
import Combine
import Foundation

/// A window shared by bookmark management and full-text history search.
@MainActor
final class BookmarkManagerWindowController: NSWindowController {
    private let manager: BookmarkManagerViewController

    init(session: BrowserSession) {
        manager = BookmarkManagerViewController(session: session)
        let window = BookmarkManagerWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Bookmark Manager & Search"
        window.contentMinSize = NSSize(width: 480, height: 320)
        window.contentViewController = manager
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("BookmarkManagerWindowController is created in code only")
    }

    func present(_ mode: BookmarkManagerViewController.Mode) {
        manager.selectMode(mode)
        window?.makeKeyAndOrderFront(nil)
        manager.focusSearch()
    }
}

private final class BookmarkManagerWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        // Handle Escape before the search field's editor consumes it.
        if event.type == .keyDown, event.keyCode == 53, attachedSheet == nil,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            performClose(nil)
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class BookmarkManagerViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    enum Mode: Int {
        case bookmarks = 0
        case history = 1
    }

    private let session: BrowserSession?
    private(set) var currentMode: Mode = .bookmarks

    private let modeSegment = NSSegmentedControl(labels: ["Bookmarks", "History"], trackingMode: .selectOne, target: nil, action: nil)
    private let cleanupDuplicatesButton = NSButton(title: "Clean Duplicates", target: nil, action: nil)
    private let newFolderButton = NSButton(title: "New Folder…", target: nil, action: nil)
    private let searchField = NSSearchField()
    private let tagFilterControl = NSPopUpButton(frame: .zero, pullsDown: false)
    private let folderFilterControl = NSPopUpButton(frame: .zero, pullsDown: false)
    private let tableView = BookmarkTableView()
    private let emptyLabel = NSTextField(labelWithString: "No matching items found")

    private var displayedBookmarks: [Bookmark] = []
    private var displayedHistory: [HistoryEntry] = []
    private var selectedTag: String?
    private var selectedFolder: String?
    private var sessionObserver: AnyCancellable?
    private var reloadTask: Task<Void, Never>?

    init(session: BrowserSession? = nil, initialMode: Mode = .bookmarks) {
        self.session = session
        self.currentMode = initialMode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("BookmarkManagerViewController is created in code only")
    }

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 560))
        view = container

        // Top bar: Mode Segment + Clean Duplicates
        modeSegment.selectedSegment = currentMode.rawValue
        modeSegment.target = self
        modeSegment.action = #selector(modeChanged)

        cleanupDuplicatesButton.bezelStyle = .rounded
        cleanupDuplicatesButton.font = .systemFont(ofSize: 11)
        cleanupDuplicatesButton.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Clean Duplicates")
        cleanupDuplicatesButton.imagePosition = .imageLeading
        cleanupDuplicatesButton.target = self
        cleanupDuplicatesButton.action = #selector(cleanupDuplicatesClicked)

        newFolderButton.bezelStyle = .rounded
        newFolderButton.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: nil)
        newFolderButton.imagePosition = .imageLeading
        newFolderButton.target = self
        newFolderButton.action = #selector(createFolder)

        let topRow = NSStackView(views: [modeSegment, NSView(), newFolderButton, cleanupDuplicatesButton])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY

        // Filter Controls: Search field + Tag dropdown
        searchField.placeholderString = "Search bookmarks, folders, or #tags\u{2026}"
        searchField.target = self
        searchField.action = #selector(searchChanged)

        tagFilterControl.target = self
        tagFilterControl.action = #selector(tagFilterChanged)
        tagFilterControl.font = .systemFont(ofSize: 12)
        tagFilterControl.setAccessibilityLabel("Filter by tag")

        folderFilterControl.target = self
        folderFilterControl.action = #selector(folderFilterChanged)
        folderFilterControl.font = .systemFont(ofSize: 12)
        folderFilterControl.setAccessibilityLabel("Filter by folder")
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let filterRow = NSStackView(views: [searchField, folderFilterControl, tagFilterControl])
        filterRow.orientation = .horizontal
        filterRow.spacing = 8

        // Table View
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MainColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.style = .plain
        tableView.intercellSpacing = .zero
        tableView.headerView = nil
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.autoresizingMask = [.width]
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 64
        tableView.selectionHighlightStyle = .regular
        tableView.target = self
        tableView.doubleAction = #selector(rowDoubleClicked)
        tableView.onDeleteSelection = { [weak self] in self?.deleteSelection() ?? false }
        tableView.onContextMenu = { [weak self] row in self?.bookmarkMenu(for: row) }

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        emptyLabel.alignment = .center
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.isHidden = true

        let stack = NSStackView(views: [topRow, filterRow, scrollView])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        container.addSubview(emptyLabel)

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),

            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            filterRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            folderFilterControl.widthAnchor.constraint(equalToConstant: 128),
            tagFilterControl.widthAnchor.constraint(equalToConstant: 88),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])

        sessionObserver = session?.changes.sink { [weak self] change in
            if case .bookmarks = change, self?.currentMode == .bookmarks {
                self?.reloadContent()
            }
        }
        updateModeUI()
        reloadContent()
    }

    private func updateModeUI() {
        if currentMode == .bookmarks {
            searchField.placeholderString = "Search bookmarks…"
            cleanupDuplicatesButton.isHidden = false
            newFolderButton.isHidden = false
            folderFilterControl.isHidden = false
            tagFilterControl.isHidden = false
            tableView.rowHeight = 68
        } else {
            searchField.placeholderString = "Search page titles and addresses\u{2026}"
            cleanupDuplicatesButton.isHidden = true
            newFolderButton.isHidden = true
            folderFilterControl.isHidden = true
            tagFilterControl.isHidden = true
            tableView.rowHeight = 24
        }
    }

    func selectMode(_ mode: Mode) {
        _ = view
        if mode == .history { searchField.stringValue = "" }
        modeSegment.selectedSegment = mode.rawValue
        currentMode = mode
        updateModeUI()
        reloadContent()
    }

    func focusSearch() {
        view.window?.makeFirstResponder(searchField)
    }

    @objc private func modeChanged() {
        selectMode(Mode(rawValue: modeSegment.selectedSegment) ?? .bookmarks)
    }

    @objc private func searchChanged() {
        reloadContent()
    }

    @objc private func tagFilterChanged() {
        let selectedTitle = tagFilterControl.titleOfSelectedItem ?? "All Tags"
        if selectedTitle == "All Tags" {
            selectedTag = nil
        } else {
            selectedTag = selectedTitle.replacingOccurrences(of: "#", with: "")
        }
        reloadContent()
    }

    @objc private func folderFilterChanged() {
        selectedFolder = folderFilterControl.selectedItem?.representedObject as? String
        reloadContent()
    }

    @objc private func createFolder() {
        guard let session, let window = view.window, window.attachedSheet == nil else { return }
        let parent = selectedFolder ?? ""
        let location = parent.isEmpty ? "Bookmarks (Top Level)" : parent
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        name.placeholderString = "Folder name"
        name.setAccessibilityLabel("Folder name")
        let alert = NSAlert()
        alert.messageText = "New Bookmark Folder"
        alert.informativeText = "Create a folder in \(location)."
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.accessoryView = name
        alert.window.initialFirstResponder = name
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            Task {
                do {
                    selectedFolder = try await session.createBookmarkFolder(named: name.stringValue, in: parent)
                    searchField.stringValue = ""
                    selectedTag = nil
                    reloadContent()
                } catch BrowserSession.BookmarkLibraryError.invalidFolderName {
                    showError("Enter a folder name without a slash (/).")
                } catch {
                    showError("Could not create the folder.")
                }
            }
        }
    }

    @objc private func cleanupDuplicatesClicked() {
        guard let session else { return }
        Task {
            let removed = await session.cleanupDuplicateBookmarks()
            if removed > 0 {
                session.showToast?(Toast(
                    symbolName: "sparkles",
                    message: "Cleaned up \(removed) duplicate bookmark\(removed == 1 ? "" : "s")",
                    identity: "duplicate-bookmarks-cleaned"
                ))
            } else {
                session.showToast?(Toast(
                    symbolName: "checkmark",
                    message: "No duplicate bookmarks found",
                    identity: "no-duplicate-bookmarks"
                ))
            }
            reloadContent()
        }
    }

    func reloadContent() {
        guard let session else { return }
        reloadTask?.cancel()
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentMode == .bookmarks {
            reloadBookmarks(session, query: query)
        } else {
            reloadTask = Task { [weak self] in
                let results = await session.searchHistory(query: query)
                guard let self, !Task.isCancelled else { return }
                displayedHistory = results
                emptyLabel.stringValue = query.isEmpty
                    ? "No Browsing History"
                    : "No History Matching \"\(query)\""
                emptyLabel.isHidden = !results.isEmpty
                tableView.reloadData()
            }
        }
    }

    private func reloadBookmarks(_ session: BrowserSession, query: String) {
        let folders = session.bookmarkFolders
        if let selectedFolder, !selectedFolder.isEmpty, !folders.contains(selectedFolder) {
            self.selectedFolder = nil
        }
        BookmarkEditor.fill(folderFilterControl, folders: folders, selection: selectedFolder, includeAll: true)

        let tags = Set(session.bookmarks.flatMap(\.tags)).sorted()
        updateTagMenu(tags)
        let selected = displayedBookmarks.indices.contains(tableView.selectedRow)
            ? displayedBookmarks[tableView.selectedRow].id : nil
        displayedBookmarks = Bookmark.search(session.bookmarks, query: query, tag: selectedTag).filter {
            selectedFolder == nil || $0.folder.split(separator: "/").joined(separator: "/") == selectedFolder
        }
        emptyLabel.stringValue = query.isEmpty && selectedTag == nil
            ? (selectedFolder == nil ? "No Bookmarks Saved" : "This Folder Is Empty")
            : "No Matching Bookmarks"
        emptyLabel.isHidden = !displayedBookmarks.isEmpty
        tableView.reloadData()
        if let index = displayedBookmarks.firstIndex(where: { $0.id == selected }) {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
    }

    private func updateTagMenu(_ availableTags: [String]) {
        tagFilterControl.removeAllItems()
        tagFilterControl.addItem(withTitle: "All Tags")
        for tag in availableTags {
            tagFilterControl.addItem(withTitle: "#\(tag)")
        }
        if let selectedTag, availableTags.contains(selectedTag) {
            tagFilterControl.selectItem(withTitle: "#\(selectedTag)")
        } else {
            selectedTag = nil
            tagFilterControl.selectItem(withTitle: "All Tags")
        }
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        currentMode == .bookmarks ? displayedBookmarks.count : displayedHistory.count
    }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if currentMode == .bookmarks {
            guard row < displayedBookmarks.count else { return nil }
            let bookmark = displayedBookmarks[row]
            return makeBookmarkCell(bookmark: bookmark)
        } else {
            guard row < displayedHistory.count else { return nil }
            let result = displayedHistory[row]
            return makeHistoryCell(result: result)
        }
    }

    private func makeBookmarkCell(bookmark: Bookmark) -> NSView {
        let cell = NSView()

        let titleLabel = NSTextField(labelWithString: bookmark.title.isEmpty ? bookmark.url.absoluteString : bookmark.title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail

        var subtitleText = bookmark.url.host() ?? bookmark.url.absoluteString
        if !bookmark.folder.isEmpty {
            subtitleText += " • \(bookmark.folder.replacingOccurrences(of: "/", with: " / "))"
        }
        let subtitleLabel = NSTextField(labelWithString: subtitleText)
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail

        // Tags stack
        let tagsStack = NSStackView()
        tagsStack.orientation = .horizontal
        tagsStack.spacing = 4
        let editTagsButton = NSButton(title: "Edit Tags", target: self, action: #selector(editTagsClicked(_:)))
        editTagsButton.bezelStyle = .inline
        editTagsButton.font = .systemFont(ofSize: 10)
        if !bookmark.tags.isEmpty {
            let tags = NSTextField(labelWithString: bookmark.tags.map { "#\($0)" }.joined(separator: " "))
            tags.font = .systemFont(ofSize: 10, weight: .medium)
            tags.textColor = .systemBlue
            tags.lineBreakMode = .byTruncatingTail
            tags.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            tagsStack.addArrangedSubview(tags)
        }
        tagsStack.addArrangedSubview(editTagsButton)

        let leftStack = NSStackView(views: [titleLabel, subtitleLabel, tagsStack])
        leftStack.orientation = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 2
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(leftStack)

        let deleteButton = NSButton(image: NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete")!, target: self, action: #selector(deleteBookmarkClicked(_:)))
        deleteButton.isBordered = false
        deleteButton.setAccessibilityLabel("Delete Bookmark")
        deleteButton.toolTip = "Delete Bookmark"
        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(deleteButton)

        NSLayoutConstraint.activate([
            leftStack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            leftStack.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -8),
            leftStack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),

            deleteButton.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            deleteButton.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            deleteButton.widthAnchor.constraint(equalToConstant: 24),
            deleteButton.heightAnchor.constraint(equalToConstant: 24)
        ])

        return cell
    }

    private func makeHistoryCell(result: HistoryEntry) -> NSView {
        let cell = NSView()
        cell.toolTip = result.url.absoluteString

        let titleLabel = NSTextField(labelWithString: result.title.isEmpty ? result.url.absoluteString : result.title)
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.maximumNumberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            titleLabel.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])

        return cell
    }

    @objc private func rowDoubleClicked() {
        let row = tableView.clickedRow
        guard row >= 0 else { return }

        let targetURL: URL
        if currentMode == .bookmarks {
            guard row < displayedBookmarks.count else { return }
            targetURL = displayedBookmarks[row].url
        } else {
            guard row < displayedHistory.count else { return }
            targetURL = displayedHistory[row].url
        }

        view.window?.close()
        if NSEvent.modifierFlags.contains(.command) || session?.activeTab == nil {
            session?.newTab(url: targetURL)
        } else {
            session?.activeTab?.load(targetURL)
        }
    }

    @objc private func deleteBookmarkClicked(_ sender: NSButton) {
        removeBookmark(at: tableView.row(for: sender))
    }

    private func deleteSelection() -> Bool {
        guard currentMode == .bookmarks, displayedBookmarks.indices.contains(tableView.selectedRow) else { return false }
        removeBookmark(at: tableView.selectedRow)
        return true
    }

    private func removeBookmark(at row: Int) {
        guard currentMode == .bookmarks, displayedBookmarks.indices.contains(row), let session else { return }
        let bookmark = displayedBookmarks[row]
        Task {
            do {
                try await session.removeBookmark(bookmark)
            } catch {
                showError("Could not delete the bookmark.")
            }
        }
    }

    private struct MoveDestination {
        let bookmark: Bookmark
        let folder: String
    }

    private func bookmarkMenu(for row: Int) -> NSMenu? {
        guard currentMode == .bookmarks, displayedBookmarks.indices.contains(row), let session else { return nil }
        let bookmark = displayedBookmarks[row]
        let folders = ([""] + session.bookmarkFolders).filter { $0 != bookmark.folder }
        guard !folders.isEmpty else { return nil }
        let destinations = NSMenu()
        for path in folders {
            let item = BookmarkEditor.folderItem(path)
            item.target = self
            item.action = #selector(moveBookmark(_:))
            item.representedObject = MoveDestination(bookmark: bookmark, folder: path)
            destinations.addItem(item)
        }
        let move = NSMenuItem(title: "Move to Folder", action: nil, keyEquivalent: "")
        move.submenu = destinations
        let menu = NSMenu()
        menu.addItem(move)
        return menu
    }

    @objc private func moveBookmark(_ sender: NSMenuItem) {
        guard let destination = sender.representedObject as? MoveDestination, let session else { return }
        Task {
            do {
                try await session.moveBookmark(destination.bookmark, to: destination.folder)
            } catch {
                showError("Could not move the bookmark.")
            }
        }
    }

    private func showError(_ message: String) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.beginSheetModal(for: window, completionHandler: nil)
    }

    @objc private func editTagsClicked(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard displayedBookmarks.indices.contains(row), let session else { return }
        let bm = displayedBookmarks[row]

        let alert = NSAlert()
        alert.messageText = "Edit Tags for Bookmark"
        alert.informativeText = "Enter comma-separated tags (e.g. swift, research, docs):"
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.stringValue = bm.tags.joined(separator: ", ")
        alert.accessoryView = input

        if alert.runModal() == .alertFirstButtonReturn {
            let raw = input.stringValue
            let newTags = raw.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            Task {
                await session.setBookmarkTags(newTags, for: bm.url)
                self.reloadContent()
            }
        }
    }
}

private final class BookmarkTableView: NSTableView {
    var onDeleteSelection: (() -> Bool)?
    var onContextMenu: ((Int) -> NSMenu?)?

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.utf16.first
        if modifiers.isEmpty,
           key == UInt16(NSDeleteCharacter) || key == UInt16(NSDeleteFunctionKey),
           onDeleteSelection?() == true {
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onContextMenu?(row(at: convert(event.locationInWindow, from: nil))) ?? super.menu(for: event)
    }
}
