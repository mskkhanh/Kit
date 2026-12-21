import AppKit

struct NoteFolder: Equatable, Sendable {
    static let workspace = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Documents/khanh", directoryHint: .isDirectory)
    static let defaultDirectory = workspace.appending(path: "Source", directoryHint: .isDirectory)

    let url: URL
    let path: String

    static func available(in root: URL = workspace) -> [NoteFolder] {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let entries = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        let rootComponents = root.pathComponents
        var folders: [NoteFolder] = []
        for case let url as URL in entries {
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            if values.isSymbolicLink == true || values.isPackage == true {
                entries.skipDescendants()
                continue
            }
            guard values.isDirectory == true else { continue }
            let components = url.resolvingSymlinksInPath().pathComponents
            guard components.starts(with: rootComponents), components.count > rootComponents.count else { continue }
            // Article images live in the workspace's image folder, not notes.
            if components.count == rootComponents.count + 1, components.last == NoteImageMarkdown.directoryName {
                entries.skipDescendants()
                continue
            }
            let path = components.dropFirst(rootComponents.count).joined(separator: "/")
            folders.append(NoteFolder(url: url, path: path))
        }
        let defaultPath = defaultDirectory.lastPathComponent
        return folders.sorted { lhs, rhs in
            if lhs.path == defaultPath { return rhs.path != defaultPath }
            if rhs.path == defaultPath { return false }
            return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
        }
    }

    static func matching(_ query: String, in folders: [NoteFolder]) -> [NoteFolder] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return folders.filter { folder in
            words.allSatisfy {
                folder.path.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive], locale: .current) != nil
            }
        }
    }
}

@MainActor
final class NoteFolderPicker: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static let panelWidth: CGFloat = 432
    private static let headerHeight: CGFloat = 46
    private static let rowHeight: CGFloat = 30
    private static let maximumVisibleRows = 6

    private let folders: [NoteFolder]
    private var visibleFolders: [NoteFolder] = []
    private let sheet = NoteFolderSheet(
        contentRect: NSRect(x: 0, y: 0, width: NoteFolderPicker.panelWidth, height: 80),
        styleMask: .borderless, backing: .buffered, defer: false
    )
    private let search = NSTextField()
    private let table = NSTableView()
    private let emptyMessage = NSTextField(labelWithString: "No matching folders")
    private let saveButton = IconButton(symbolName: "return", label: "Save to selected folder", side: 26)

    init(folders: [NoteFolder]) {
        self.folders = folders
        super.init()

        sheet.title = "Add to Note"
        sheet.appearance = NSAppearance(named: .darkAqua)
        sheet.isOpaque = false
        sheet.backgroundColor = .clear
        sheet.hasShadow = true
        let panel = NSView()
        panel.wantsLayer = true
        panel.layer?.backgroundColor = NSColor.black.cgColor
        panel.layer?.cornerCurve = .continuous
        panel.layer?.cornerRadius = CommandBarMetrics.cornerRadius
        panel.layer?.masksToBounds = true
        panel.layer?.borderWidth = Style.Metrics.hairline
        panel.layer?.borderColor = NSColor(white: 1, alpha: 0.13).cgColor
        sheet.contentView = panel

        search.placeholderString = "Save to folder…"
        search.setAccessibilityLabel("Search note folders")
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 16)
        search.textColor = Style.Colors.primaryText
        search.usesSingleLineMode = true
        search.cell?.isScrollable = true
        search.delegate = self
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)

        saveButton.setClickHandler { [weak self] in self?.submit() }
        saveButton.keyEquivalent = "\r"
        let cancelButton = IconButton(symbolName: "xmark", label: "Cancel", side: 26) { [weak self] in
            self?.dismiss()
        }
        cancelButton.keyEquivalent = "\u{1b}"
        let header = NSStackView(views: [search, saveButton, cancelButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 4
        header.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 8)

        let divider = NSBox()
        divider.boxType = .separator

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("noteFolder"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.autoresizingMask = [.width]
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel("Note folders")
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(submit)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        emptyMessage.font = Style.Fonts.body
        emptyMessage.textColor = Style.Colors.secondaryText
        let list = NSView()
        list.addSubview(scroll)
        list.addSubview(emptyMessage)
        for view in [header, divider, list] { panel.addSubview(view) }
        for view in [header, divider, list, scroll, emptyMessage] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: panel.topAnchor),
            header.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: Self.headerHeight),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: CommandBarMetrics.dividerHeight),
            list.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: CommandBarMetrics.listInset),
            list.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: CommandBarMetrics.listInset),
            list.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -CommandBarMetrics.listInset),
            list.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -CommandBarMetrics.listInset),
            scroll.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: list.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            emptyMessage.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            emptyMessage.centerYAnchor.constraint(equalTo: list.centerYAnchor),
        ])
        updateResults()
    }

    func choose(in window: NSWindow) async -> NoteFolder? {
        sheet.initialFirstResponder = search
        let response: NSApplication.ModalResponse = await withCheckedContinuation { continuation in
            window.beginSheet(sheet) { response in continuation.resume(returning: response) }
            sheet.makeFirstResponder(search)
        }
        return response == .OK ? selectedFolder : nil
    }

    private var selectedFolder: NoteFolder? {
        visibleFolders.indices.contains(table.selectedRow) ? visibleFolders[table.selectedRow] : nil
    }

    private func updateResults() {
        visibleFolders = NoteFolder.matching(search.stringValue, in: folders)
        table.reloadData()
        if !visibleFolders.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
        emptyMessage.isHidden = !visibleFolders.isEmpty
        saveButton.isEnabled = selectedFolder != nil
        let rows = max(1, min(Self.maximumVisibleRows, visibleFolders.count))
        sheet.setContentSize(NSSize(width: Self.panelWidth,
                                    height: Self.headerHeight + CGFloat(rows) * Self.rowHeight
                                        + CommandBarMetrics.dividerHeight + 2 * CommandBarMetrics.listInset))
    }

    func controlTextDidChange(_ notification: Notification) { updateResults() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            if !visibleFolders.isEmpty {
                let step = selector == #selector(NSResponder.moveUp(_:)) ? -1 : 1
                let row = min(max(0, table.selectedRow + step), visibleFolders.count - 1)
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                table.scrollRowToVisible(row)
            }
        case #selector(NSResponder.insertNewline(_:)):
            submit()
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss()
        default:
            return false
        }
        return true
    }

    @objc private func submit() {
        guard selectedFolder != nil else { return }
        sheet.sheetParent?.endSheet(sheet, returnCode: .OK)
    }

    private func dismiss() {
        sheet.sheetParent?.endSheet(sheet, returnCode: .cancel)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visibleFolders.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let folder = visibleFolders[row]
        let title = NSTextField(labelWithString: folder.url.lastPathComponent)
        title.font = Style.Fonts.body
        title.textColor = Style.Colors.primaryText
        title.lineBreakMode = .byTruncatingTail
        let parent = NSTextField(labelWithString: "")
        if let separator = folder.path.lastIndex(of: "/") {
            parent.stringValue = String(folder.path[..<separator])
        } else {
            parent.isHidden = true
        }
        parent.font = .systemFont(ofSize: CommandBarMetrics.subtitleFontSize)
        parent.textColor = Style.Colors.secondaryText
        parent.lineBreakMode = .byTruncatingMiddle
        parent.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let labels = NSStackView(views: [title, parent])
        labels.alignment = .lastBaseline
        labels.spacing = CommandBarMetrics.rowLabelSpacing
        labels.translatesAutoresizingMaskIntoConstraints = false
        let cell = NSTableCellView()
        cell.toolTip = folder.path
        cell.addSubview(labels)
        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -12),
            labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        NoteFolderRow()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        saveButton.isEnabled = selectedFolder != nil
    }
}

private final class NoteFolderSheet: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class NoteFolderRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        guard isSelected else { return }
        Style.Colors.rowSelectedFill.setFill()
        let radius = Style.Metrics.rowCornerRadius
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius).fill()
    }
}
