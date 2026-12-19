import AppKit

/// Sizes for the command bar. These are proportions chosen to make the panel
/// read as a launcher, not pixel measurements: the reference screenshots show
/// the browser at rest, with the command bar closed.
///
/// They live here rather than in `Style` only until the integrator folds
/// them in.
enum CommandBarMetrics {
    /// Wide enough for a long URL and its title, narrow enough that the panel
    /// still reads as a floating object rather than a sheet.
    static let panelWidth: CGFloat = 640
    /// Never let the panel touch the window edge, however narrow the window.
    static let minimumSideGap: CGFloat = 48
    /// Distance from the top of the page area. Roughly the top sixth: high
    /// enough to feel like an overlay, low enough that the eye finds it.
    static let topInset: CGFloat = 96
    /// Breathing room kept below the panel when the results list is at its
    /// tallest, so a full list never runs into the bottom of the window.
    static let bottomGap: CGFloat = 24

    static let cornerRadius: CGFloat = 14
    static let shadowRadius: CGFloat = 30
    static let shadowOpacity: Float = 0.28
    static let shadowOffset = CGSize(width: 0, height: -8)

    /// The query row: one line of 19pt text with generous padding on all sides.
    static let fieldHeight: CGFloat = 56
    static let fieldInset: CGFloat = 20
    static let queryFontSize: CGFloat = 19

    static let rowHeight: CGFloat = 40
    static let rowInset: CGFloat = 14
    static let rowCornerRadius: CGFloat = 8
    static let rowIconSide: CGFloat = 16
    static let rowSpacing: CGFloat = 2
    static let rowLabelSpacing: CGFloat = 8
    static let subtitleFontSize: CGFloat = 11
    /// Padding around the whole result list, inside the panel.
    static let listInset: CGFloat = 6
    static let dividerHeight: CGFloat = 1

    /// Long enough that holding a key down does not queue a query per
    /// keystroke, short enough to still feel like search-as-you-type. Same
    /// reasoning, and the same figure, as `FindController.typingDelay`.
    static let typingDelay = Duration.milliseconds(90)
}

/// The shared address editor and results list. The field can sit in the
/// launcher or in the selected tab's address bar with suggestions below it.
@MainActor
final class CommandBar: NSView, NSTextFieldDelegate {
    /// Supplies rows for a query. Async because history is a database read;
    /// the bar debounces, cancels superseded queries and discards answers that
    /// arrive after the text has moved on.
    /// The engine a bare query searches with: the private one in a private
    /// space. Nil falls back to the ordinary engine.
    var searchEngineProvider: (() -> SearchEngine)?

    var resultsProvider: (@MainActor (_ query: String, _ websiteOnly: Bool) async -> [CommandResult])?

    /// Performs a chosen row, or the address the user typed. The bar resolves
    /// text into a `URL` itself so that the caller has one case to handle
    /// rather than two, but it never navigates: it has no session to navigate.
    var onRun: ((CommandAction) -> Void)?
    var onRemoveHistorySuggestion: ((URL) async -> Void)?
    var onCloseInline: (() -> Void)?

    private let shadowHost = NSView()
    private let panel = NSView()
    private lazy var panelWidth = shadowHost.widthAnchor.constraint(equalToConstant: CommandBarMetrics.panelWidth)
    private let fieldRow = NSView()
    private lazy var leadingInput = field.leadingAnchor.constraint(equalTo: fieldRow.leadingAnchor, constant: CommandBarMetrics.fieldInset)
    private lazy var leadingAfterPill = field.leadingAnchor.constraint(equalTo: siteSearchPill.trailingAnchor, constant: 8)
    private lazy var trailingInput = field.trailingAnchor.constraint(equalTo: fieldRow.trailingAnchor, constant: -CommandBarMetrics.fieldInset)
    private lazy var trailingBeforeHint = field.trailingAnchor.constraint(equalTo: siteSearchHint.leadingAnchor, constant: -8)
    private let siteSearchPill = NSTextField(labelWithString: "")
    private let siteSearchHint = NSTextField(labelWithString: "")
    private let field = NSTextField()
    private let completionLabel = NSTextField(labelWithString: "")
    private weak var addressSelectionEditor: NSTextView?
    private var previousSelectionAttributes: [NSAttributedString.Key: Any]?
    private(set) var activeSiteSearch: SiteSearch?
    private let divider = NSBox()
    private let rowsStack = NSStackView()
    private let resultsContainer = NSStackView()
    private lazy var collapsedResultsHeight = resultsContainer.heightAnchor.constraint(equalToConstant: 0)
    private weak var inlineAddress: AddressField?
    private var inlineConstraints: [NSLayoutConstraint] = []
    private lazy var floatingConstraints = [
        shadowHost.centerXAnchor.constraint(equalTo: centerXAnchor),
        shadowHost.topAnchor.constraint(equalTo: topAnchor, constant: CommandBarMetrics.topInset),
        panelWidth,
        fieldRow.topAnchor.constraint(equalTo: panel.topAnchor),
        fieldRow.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
        fieldRow.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
        fieldRow.heightAnchor.constraint(equalToConstant: CommandBarMetrics.fieldHeight),
        resultsContainer.topAnchor.constraint(equalTo: fieldRow.bottomAnchor)
    ]

    private var queryTask: Task<Void, Never>?
    private var resultsQuery: String?
    private var removingHistoryIDs: Set<String> = []
    private var websiteOnly = false
    private enum Selection {
        case automatic
        case manual(Int?)
    }
    private var selection = Selection.automatic
    /// Whatever held focus when the bar opened -- in practice the page. Weak
    /// because a tab can close while the bar is open, and the bar has no
    /// business keeping that view alive.
    private weak var previousResponder: NSResponder?

    /// Everything the ranker returned, in order.
    private(set) var results: [CommandResult] = []
    /// The rows actually built, which is `results` clipped to what fits the
    /// window. See `maximumVisibleRows(inHeight:)`.
    private(set) var visibleResults: [CommandResult] = []
    var selectedIndex: Int? {
        switch selection {
        case .automatic: automaticSelection
        case .manual(let index): index.flatMap { visibleResults.indices.contains($0) ? $0 : nil }
        }
    }

    /// Whether the selected URL should open in a separate tab.
    private(set) var isNewTabMode = false

    var queryText: String { field.stringValue }

    var inlineCompletionSuffix: String? { inlineCompletion?.suffix }

    var isOpen: Bool { !isHidden }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
        buildPanel()
        applyShadowColor()
        NotificationCenter.default.addObserver(
            self, selector: #selector(fieldEditorSelectionChanged(_:)),
            name: NSTextView.didChangeSelectionNotification, object: nil
        )
        setAccessibilityRole(.group)
        setAccessibilityLabel("Command Bar")
    }

    required init?(coder: NSCoder) {
        fatalError("CommandBar is created in code only")
    }

    // MARK: - Construction

    private func buildPanel() {
        shadowHost.wantsLayer = true
        shadowHost.layer?.cornerCurve = .continuous
        shadowHost.layer?.cornerRadius = CommandBarMetrics.cornerRadius
        shadowHost.layer?.shadowRadius = CommandBarMetrics.shadowRadius
        shadowHost.layer?.shadowOpacity = CommandBarMetrics.shadowOpacity
        shadowHost.layer?.shadowOffset = CommandBarMetrics.shadowOffset
        shadowHost.translatesAutoresizingMaskIntoConstraints = false

        // Keep text contrast independent of the page. The shadow belongs to
        // the outer host so the black panel can clip to its rounded corners.
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.wantsLayer = true
        panel.layer?.backgroundColor = NSColor.black.cgColor
        panel.layer?.cornerCurve = .continuous
        panel.layer?.cornerRadius = CommandBarMetrics.cornerRadius
        panel.layer?.masksToBounds = true
        panel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(shadowHost)
        shadowHost.addSubview(panel)

        buildFieldRow()
        buildResultsContainer()

        panel.addSubview(fieldRow)
        panel.addSubview(resultsContainer)

        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: shadowHost.topAnchor),
            panel.leadingAnchor.constraint(equalTo: shadowHost.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: shadowHost.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: shadowHost.bottomAnchor),

            resultsContainer.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            resultsContainer.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            resultsContainer.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            collapsedResultsHeight
        ])
        NSLayoutConstraint.activate(floatingConstraints)
    }

    private func buildFieldRow() {
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: CommandBarMetrics.queryFontSize)
        field.textColor = Style.Colors.primaryText
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.placeholderString = "Search, enter address, or type a command"
        field.delegate = self
        field.setAccessibilityLabel("Search, enter address, or type a command")
        field.translatesAutoresizingMaskIntoConstraints = false

        siteSearchPill.font = .systemFont(ofSize: 12, weight: .semibold)
        siteSearchPill.textColor = .white
        siteSearchPill.wantsLayer = true
        siteSearchPill.layer?.cornerRadius = 6
        siteSearchPill.layer?.masksToBounds = true
        siteSearchPill.isHidden = true
        siteSearchPill.setContentHuggingPriority(.required, for: .horizontal)
        siteSearchPill.setContentCompressionResistancePriority(.required, for: .horizontal)

        siteSearchHint.font = .systemFont(ofSize: 11, weight: .medium)
        siteSearchHint.textColor = Style.Colors.secondaryText
        siteSearchHint.isHidden = true
        siteSearchHint.setContentHuggingPriority(.required, for: .horizontal)
        siteSearchHint.setContentCompressionResistancePriority(.required, for: .horizontal)

        fieldRow.translatesAutoresizingMaskIntoConstraints = false
        siteSearchPill.translatesAutoresizingMaskIntoConstraints = false
        siteSearchHint.translatesAutoresizingMaskIntoConstraints = false
        fieldRow.addSubview(siteSearchPill)
        fieldRow.addSubview(field)
        fieldRow.addSubview(siteSearchHint)
        completionLabel.font = field.font
        completionLabel.lineBreakMode = .byClipping
        completionLabel.cell?.usesSingleLineMode = true
        completionLabel.setAccessibilityElement(false)
        completionLabel.translatesAutoresizingMaskIntoConstraints = false
        completionLabel.isHidden = true
        fieldRow.addSubview(completionLabel, positioned: .below, relativeTo: field)

        NSLayoutConstraint.activate([
            completionLabel.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            completionLabel.trailingAnchor.constraint(equalTo: field.trailingAnchor),
            completionLabel.firstBaselineAnchor.constraint(equalTo: field.firstBaselineAnchor),
            leadingInput,
            trailingInput,
            field.centerYAnchor.constraint(equalTo: fieldRow.centerYAnchor),
            siteSearchPill.leadingAnchor.constraint(equalTo: fieldRow.leadingAnchor, constant: CommandBarMetrics.fieldInset),
            siteSearchPill.centerYAnchor.constraint(equalTo: fieldRow.centerYAnchor),
            siteSearchHint.trailingAnchor.constraint(equalTo: fieldRow.trailingAnchor, constant: -CommandBarMetrics.fieldInset),
            siteSearchHint.centerYAnchor.constraint(equalTo: fieldRow.centerYAnchor)
        ])
    }

    private func buildResultsContainer() {
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = CommandBarMetrics.rowSpacing
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        resultsContainer.orientation = .vertical
        resultsContainer.alignment = .leading
        resultsContainer.spacing = CommandBarMetrics.listInset
        resultsContainer.edgeInsets = NSEdgeInsets(
            top: 0,
            left: CommandBarMetrics.listInset,
            bottom: 0,
            right: CommandBarMetrics.listInset
        )
        resultsContainer.detachesHiddenViews = true
        resultsContainer.setViews([divider, rowsStack], in: .top)
        resultsContainer.translatesAutoresizingMaskIntoConstraints = false
        // Hidden, and therefore collapsed by the enclosing stack: with nothing
        // to show, the panel is exactly one row tall.
        resultsContainer.isHidden = true
        divider.isHidden = true
        rowsStack.isHidden = true

        let inset = -2 * CommandBarMetrics.listInset
        NSLayoutConstraint.activate([
            divider.heightAnchor.constraint(equalToConstant: CommandBarMetrics.dividerHeight),
            divider.widthAnchor.constraint(equalTo: resultsContainer.widthAnchor, constant: inset),
            rowsStack.widthAnchor.constraint(equalTo: resultsContainer.widthAnchor, constant: inset)
        ])
    }

    // MARK: - Installing

    /// Adds the bar over `host`, filling it. Called once; the bar stays hidden
    /// until it is opened.
    ///
    /// It fills the host rather than sitting at the top of it because the empty
    /// area *is* the dismiss target: a click anywhere outside the panel closes
    /// the bar, and a view cannot receive a click it does not cover.
    func install(in host: NSView) {
        host.addSubview(self)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: host.topAnchor),
            leadingAnchor.constraint(equalTo: host.leadingAnchor),
            trailingAnchor.constraint(equalTo: host.trailingAnchor),
            bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
    }

    // MARK: - Opening and closing

    /// Opens the bar with `text` selected, so the first keystroke replaces it.
    func open(text: String = "", openInNewTab: Bool = false, websiteOnly: Bool = false) {
        if inlineAddress != nil { close() }
        present(text: text, openInNewTab: openInNewTab, websiteOnly: websiteOnly)
    }

    /// Uses the actual toolbar address bar for input and opens only the results
    /// list below it once the user starts typing.
    func openInline(in address: AddressField) -> Bool {
        close()
        guard address.window === window, window != nil, !address.isHiddenOrHasHiddenAncestor else { return false }
        inlineAddress = address
        NSLayoutConstraint.deactivate(floatingConstraints)
        fieldRow.removeFromSuperview()
        address.addSubview(fieldRow, positioned: .below, relativeTo: address.pageMenuButton)
        address.setEditing(true)
        updateFieldTypography()
        let sideInset = AddressField.sideInset - CommandBarMetrics.fieldInset
        let minimumInputWidth = field.widthAnchor.constraint(greaterThanOrEqualToConstant: 64)
        minimumInputWidth.priority = .defaultHigh
        inlineConstraints = [
            fieldRow.topAnchor.constraint(equalTo: address.topAnchor),
            fieldRow.leadingAnchor.constraint(equalTo: address.leadingAnchor, constant: sideInset),
            fieldRow.trailingAnchor.constraint(equalTo: address.trailingAnchor, constant: -sideInset),
            fieldRow.bottomAnchor.constraint(equalTo: address.bottomAnchor),
            field.heightAnchor.constraint(lessThanOrEqualTo: fieldRow.heightAnchor, constant: -2),
            minimumInputWidth,
            shadowHost.topAnchor.constraint(equalTo: address.bottomAnchor),
            shadowHost.leadingAnchor.constraint(equalTo: address.leadingAnchor),
            shadowHost.widthAnchor.constraint(equalTo: address.widthAnchor),
            resultsContainer.topAnchor.constraint(equalTo: panel.topAnchor)
        ]
        NSLayoutConstraint.activate(inlineConstraints)
        present(text: address.editableAddress, openInNewTab: false, websiteOnly: true)
        if fieldHasFocus { return true }
        close()
        return false
    }

    private func present(text: String, openInNewTab: Bool, websiteOnly: Bool) {
        isNewTabMode = openInNewTab
        self.websiteOnly = websiteOnly || openInNewTab
        if !isOpen {
            previousResponder = window?.firstResponder
        }
        isHidden = false
        updateFieldPrompt()
        field.stringValue = text
        updateSiteSearchHint(for: text)
        setResults([])
        // AppKit sizes the field editor when it takes focus. Lay out the
        // expanded bar first so the editor has the full address field width.
        // The overlay's constraints may have been laid out while it was
        // hidden. Refresh both its window-sized frame and its internal layout.
        window?.contentView?.layoutSubtreeIfNeeded()
        updatePanelWidth()
        layoutSubtreeIfNeeded()
        focusField()
        if !text.isEmpty { scheduleQuery(for: text) }
    }

    /// Hides the bar, clears the input, and returns focus when it still owns it.
    func close(restoreFocus: Bool = true) {
        guard isOpen else { return }
        isNewTabMode = false
        websiteOnly = false
        restoreSelectionAttributes()
        queryTask?.cancel()
        queryTask = nil
        isHidden = true
        setSiteSearch(nil)
        field.stringValue = ""
        setResults([])
        if restoreFocus { restoreResponder() }
        previousResponder = nil
        if let address = inlineAddress {
            inlineAddress = nil
            NSLayoutConstraint.deactivate(inlineConstraints)
            inlineConstraints.removeAll()
            fieldRow.removeFromSuperview()
            panel.addSubview(fieldRow)
            NSLayoutConstraint.activate(floatingConstraints)
            updateFieldTypography()
            address.setEditing(false)
            shadowHost.isHidden = false
            onCloseInline?()
        }
    }

    /// Cmd-L: open the bar; close it if it is open and being typed into; and
    /// if it is open but the page has the keyboard, give it back to the bar
    /// with the text selected, which is what the shortcut means everywhere.
    func toggle() {
        guard isOpen else { open(); return }
        // Open, but the keyboard is elsewhere because a click moved it: Cmd-L
        // brings it back rather than closing a bar the user cannot type into.
        // Only with a real window to read focus from; otherwise close as usual.
        if window != nil, !fieldHasFocus { focusField(); return }
        close()
    }

    /// Whether keystrokes reach the bar: the field editor is the responder
    /// while the field is being edited, so the field itself never is.
    var fieldHasFocus: Bool {
        guard let responder = window?.firstResponder else { return false }
        if responder === field { return true }
        return (responder as? NSTextView)?.delegate === field
    }

    private func focusField() {
        window?.makeFirstResponder(field)
        if inlineAddress != nil, let editor = field.currentEditor() as? NSTextView, addressSelectionEditor !== editor {
            restoreSelectionAttributes()
            addressSelectionEditor = editor
            previousSelectionAttributes = editor.selectedTextAttributes
            editor.selectedTextAttributes[.backgroundColor] = NSColor(srgbRed: 0.25, green: 0.25, blue: 0.25, alpha: 1)
        }
        field.currentEditor()?.selectAll(nil)
        updateInlineCompletion()
    }

    /// The window reuses its field editor for other controls after editing ends.
    private func restoreSelectionAttributes() {
        if let previousSelectionAttributes {
            addressSelectionEditor?.selectedTextAttributes = previousSelectionAttributes
        }
        addressSelectionEditor = nil
        previousSelectionAttributes = nil
    }

    /// Hands first responder back to whatever had it, which is the page.
    ///
    /// The fallback is the window itself rather than a guess at which view
    /// ought to have focus: an unfocused window is recoverable with one click,
    /// while focusing the wrong view sends the next keystroke somewhere the
    /// user cannot see.
    private func restoreResponder() {
        guard let window else { return }
        if let previous = previousResponder as? NSView,
           previous.window === window,
           !previous.isDescendant(of: self) {
            window.makeFirstResponder(previous)
        } else {
            window.makeFirstResponder(nil)
        }
        previousResponder = nil
    }

    // MARK: - Results

    /// Replaces the list and computes the default from the new ranking.
    func setResults(_ newResults: [CommandResult]) {
        results = newResults.filter { !removingHistoryIDs.contains($0.id) }
        resultsQuery = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        selection = .automatic
        rebuildRows()
    }

    private func rebuildRows() {
        visibleResults = Array(results.prefix(fittingRows))

        for view in rowsStack.arrangedSubviews {
            rowsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for (index, result) in visibleResults.enumerated() {
            let row = CommandRowView()
            row.configure(result)
            // AppKit sends mouseEntered when a new row appears under a still
            // pointer. Keep the address prompt's keyboard choice independent.
            if !websiteOnly { row.onHover = { [weak self] in self?.select(index) } }
            row.onClick = { [weak self] in
                guard let self, self.isOpen else { return }
                self.run(result.action, openInNewTab: self.isNewTabMode)
            }
            if result.kind == .history, onRemoveHistorySuggestion != nil {
                row.onRemove = { [weak self] in self?.removeHistorySuggestion(result) }
            }
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }
        let collapsed = visibleResults.isEmpty
        shadowHost.isHidden = inlineAddress != nil && collapsed
        if resultsContainer.isHidden != collapsed {
            if !collapsed { collapsedResultsHeight.isActive = false }
            divider.isHidden = collapsed
            rowsStack.isHidden = collapsed
            resultsContainer.isHidden = collapsed
            resultsContainer.edgeInsets.bottom = collapsed ? 0 : CommandBarMetrics.listInset
            if collapsed { collapsedResultsHeight.isActive = true }
        }
        applySelectionToRows()
    }

    /// How many rows fit between the panel's top inset and the bottom of the
    /// window. A launcher whose list runs off the screen is worse than a
    /// shorter list, and this is cheaper and steadier than a scroll view for a
    /// list that is capped at eight rows anyway.
    static func maximumVisibleRows(
        inHeight height: CGFloat,
        inputInset: CGFloat = CommandBarMetrics.topInset + CommandBarMetrics.fieldHeight
    ) -> Int {
        let chrome = inputInset
            + CommandBarMetrics.dividerHeight
            + CommandBarMetrics.listInset * 2
            + CommandBarMetrics.bottomGap
        let available = height - chrome
        guard available > 0 else { return 0 }
        let pitch = CommandBarMetrics.rowHeight + CommandBarMetrics.rowSpacing
        return max(0, Int((available + CommandBarMetrics.rowSpacing) / pitch))
    }

    private var fittingRows: Int {
        guard let address = inlineAddress else { return Self.maximumVisibleRows(inHeight: bounds.height) }
        let addressFrame = convert(address.bounds, from: address)
        return Self.maximumVisibleRows(inHeight: bounds.height, inputInset: max(0, bounds.maxY - addressFrame.minY))
    }

    private func updatePanelWidth() {
        let available = max(0, bounds.width - 2 * CommandBarMetrics.minimumSideGap)
        let width = min(CommandBarMetrics.panelWidth, available)
        if panelWidth.constant != width { panelWidth.constant = width }
    }

    /// A resize can change how many rows fit, and the list has to follow it or
    /// a taller window keeps a truncated list forever.
    override func layout() {
        updatePanelWidth()
        super.layout()
        let expected = min(fittingRows, results.count)
        if expected != visibleResults.count { rebuildRows() }
    }

    // MARK: - Selection

    /// Moves the selection by `delta`. Moving up off the first row returns to
    /// the query line itself (no selection), which is what makes "type an
    /// address, then think better of the suggestion" a single keystroke.
    func moveSelection(by delta: Int) {
        guard !visibleResults.isEmpty else { return }
        guard let current = selectedIndex else {
            select(delta > 0 ? 0 : visibleResults.count - 1)
            return
        }
        let next = current + delta
        if next < 0 {
            select(nil)
        } else {
            select(min(next, visibleResults.count - 1))
        }
    }

    func select(_ index: Int?) {
        if let index, !visibleResults.indices.contains(index) { return }
        selection = .manual(index)
        applySelectionToRows()
    }

    private func applySelectionToRows() {
        let selectedIndex = selectedIndex
        for (index, view) in rowsStack.arrangedSubviews.enumerated() {
            (view as? CommandRowView)?.isSelected = index == selectedIndex
        }
        updateInlineCompletion()
    }

    private var canCompleteAtCaret: Bool {
        guard let editor = field.currentEditor() as? NSTextView else { return window == nil }
        return !editor.hasMarkedText() && editor.selectedRange() == NSRange(location: editor.string.utf16.count, length: 0)
    }

    private var automaticSelection: Int? {
        let query = queryText
        guard websiteOnly, isOpen, activeSiteSearch == nil, canCompleteAtCaret,
              !query.isEmpty, resultsQuery == query,
              let first = visibleResults.first, first.kind != .search else { return nil }
        if suggestedCompletion != nil { return 0 }
        // A complete typed URL or an engine keyword remains a direct action.
        guard !URLResolver.isAddressInput(query),
              URLResolver.quickSearch(query, engines: Settings.shared.searchEngines) == nil else { return nil }
        return 0
    }

    private var inlineCompletion: (result: CommandResult, suffix: String)? {
        if case .manual(let index) = selection, websiteOnly || index != nil { return nil }
        return suggestedCompletion
    }

    private var suggestedCompletion: (result: CommandResult, suffix: String)? {
        let query = queryText
        guard isOpen, activeSiteSearch == nil, canCompleteAtCaret, !query.isEmpty,
              query == resultsQuery, let result = results.first, let address = result.completionAddress,
              let prefix = address.range(of: query, options: [.anchored, .caseInsensitive]),
              prefix.upperBound < address.endIndex else { return nil }
        return (result, String(address[prefix.upperBound...]))
    }

    private func updateInlineCompletion() {
        guard let suffix = inlineCompletionSuffix, let font = field.font else {
            completionLabel.isHidden = true
            field.setAccessibilityHelp(nil)
            return
        }
        // The editor still owns just the typed text. The transparent prefix
        // places the preview after it without changing the selection or undo.
        let preview = NSMutableAttributedString(string: queryText, attributes: [.font: font, .foregroundColor: NSColor.clear])
        preview.append(NSAttributedString(string: suffix, attributes: [.font: font, .foregroundColor: Style.Colors.secondaryText]))
        completionLabel.attributedStringValue = preview
        completionLabel.isHidden = false
        field.setAccessibilityHelp("Press Return to open \(queryText)\(suffix).")
    }

    @objc private func fieldEditorSelectionChanged(_ notification: Notification) {
        guard notification.object as? NSTextView === field.currentEditor() else { return }
        applySelectionToRows()
    }

    // MARK: - Running

    private func removeHistorySuggestion(_ result: CommandResult) {
        guard let onRemoveHistorySuggestion, case .openURL(let url) = result.action,
              removingHistoryIDs.insert(result.id).inserted else { return }
        results.removeAll { $0.id == result.id }
        selection = .automatic
        rebuildRows()

        Task { [weak self] in
            await onRemoveHistorySuggestion(url)
            guard let self else { return }
            self.removingHistoryIDs.remove(result.id)
            if self.isOpen, self.activeSiteSearch == nil {
                self.scheduleQuery(for: self.queryText)
            }
        }
    }

    private func run(_ action: CommandAction, openInNewTab: Bool) {
        close()
        isNewTabMode = openInNewTab
        onRun?(action)
        isNewTabMode = false
    }

    /// Return opens the selected row, then the inline suggestion, then the raw query.
    func submit() {
        let openInNewTab = isNewTabMode || NSEvent.modifierFlags.contains(.command)
        if let site = activeSiteSearch {
            guard let url = site.searchURL(for: field.stringValue) else { return }
            run(.openURL(url), openInNewTab: openInNewTab)
            return
        }
        let query = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        if canCompleteAtCaret, query == queryText, !query.isEmpty, resultsQuery != query, resultsProvider != nil {
            // If Return beats the typing debounce, ask for the latest results now.
            scheduleQuery(for: query, submitInNewTab: openInNewTab)
            return
        }
        submitResolved(openInNewTab: openInNewTab)
    }

    private func submitResolved(openInNewTab: Bool) {
        if resultsQuery == queryText.trimmingCharacters(in: .whitespacesAndNewlines),
           let selectedIndex, visibleResults.indices.contains(selectedIndex) {
            run(visibleResults[selectedIndex].action, openInNewTab: openInNewTab)
            return
        }
        if let completion = inlineCompletion {
            run(completion.result.action, openInNewTab: openInNewTab)
            return
        }
        let engine = searchEngineProvider?() ?? Settings.shared.searchEngine
        guard let url = URLResolver.resolve(queryText, using: engine, engines: Settings.shared.searchEngines) else { return }
        run(.openURL(url), openInNewTab: openInNewTab)
    }

    // MARK: - Querying

    private func scheduleQuery(for text: String, submitInNewTab: Bool? = nil) {
        queryTask?.cancel()
        resultsQuery = nil
        selection = .automatic
        applySelectionToRows()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let resultsProvider else {
            setResults([])
            return
        }
        let websiteOnly = self.websiteOnly
        queryTask = Task { [weak self] in
            if submitInNewTab == nil { try? await Task.sleep(for: CommandBarMetrics.typingDelay) }
            guard !Task.isCancelled, let self else { return }
            let found = await resultsProvider(query, websiteOnly)
            // The text can have moved on while the database was read; showing
            // rows for a query that is no longer on screen is worse than none.
            guard !Task.isCancelled, self.websiteOnly == websiteOnly,
                  self.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == query
            else { return }
            self.setResults(found)
            if let submitInNewTab { self.submitResolved(openInNewTab: submitInNewTab) }
        }
    }

    // MARK: - Appearance

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyShadowColor()
    }

    /// A `CGColor` does not follow the appearance, so the one colour in this
    /// component that has to be a `CGColor` is re-resolved by hand -- the same
    /// exception `ContentContainerView` makes, for the same reason.
    private func applyShadowColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            shadowHost.layer?.shadowColor = NSColor.shadowColor.cgColor
        }
    }

    // MARK: - Events

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return inlineAddress != nil && hit === self ? nil : hit
    }

    func closeInlineIfOutside(_ location: NSPoint) {
        guard let address = inlineAddress, !address.bounds.contains(address.convert(location, from: nil)) else { return }
        if shadowHost.isHidden || !shadowHost.bounds.contains(shadowHost.convert(location, from: nil)) {
            close()
        }
    }

    /// A click that lands on the bar and not on the panel is a click outside
    /// the panel, because the panel is the only thing on it.
    override func mouseDown(with event: NSEvent) {
        close()
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    // MARK: - NSTextFieldDelegate

    func setSiteSearch(_ site: SiteSearch?) {
        activeSiteSearch = site
        updateFieldPrompt()
        if let site {
            queryTask?.cancel()
            siteSearchPill.stringValue = "  Search \(site.name)  "
            siteSearchPill.layer?.backgroundColor = site.badgeColor.cgColor
            siteSearchPill.isHidden = false
            siteSearchHint.isHidden = true
            updateInputInsets()
            setResults([])
        } else {
            siteSearchPill.isHidden = true
            updateSiteSearchHint(for: field.stringValue)
        }
    }

    private func updateFieldPrompt() {
        let prompt: String
        if let site = activeSiteSearch {
            prompt = "Search \(site.name)..."
        } else if websiteOnly {
            prompt = "Search or enter address"
        } else {
            prompt = "Search, enter address, or type a command"
        }
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
    }

    private func updateFieldTypography() {
        let inline = inlineAddress != nil
        field.font = inline ? AddressField.textFont : .systemFont(ofSize: CommandBarMetrics.queryFontSize)
        completionLabel.font = field.font
        siteSearchPill.font = .systemFont(ofSize: inline ? 10 : 12, weight: .semibold)
        siteSearchHint.font = .systemFont(ofSize: inline ? 10 : 11, weight: .medium)
        for label in [siteSearchPill, siteSearchHint] {
            label.lineBreakMode = inline ? .byTruncatingTail : .byClipping
            label.setContentCompressionResistancePriority(inline ? .defaultLow : .required, for: .horizontal)
        }
    }

    private func updateSiteSearchHint(for text: String) {
        if activeSiteSearch == nil, let site = SiteSearch.match(text) {
            siteSearchHint.stringValue = "Tab ⇥ Search \(site.name)"
            siteSearchHint.isHidden = false
        } else {
            siteSearchHint.isHidden = true
        }
        updateInputInsets()
    }

    private func updateInputInsets() {
        NSLayoutConstraint.deactivate([leadingInput, leadingAfterPill, trailingInput, trailingBeforeHint])
        NSLayoutConstraint.activate([
            siteSearchPill.isHidden ? leadingInput : leadingAfterPill,
            siteSearchHint.isHidden ? trailingInput : trailingBeforeHint
        ])
    }

    func controlTextDidChange(_ obj: Notification) {
        updateSiteSearchHint(for: field.stringValue)
        if activeSiteSearch != nil {
            setResults([])
            return
        }
        scheduleQuery(for: field.stringValue)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        restoreSelectionAttributes()
        guard isOpen, inlineAddress != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.inlineAddress != nil, !self.fieldHasFocus else { return }
            self.close(restoreFocus: false)
        }
    }

    /// The keyboard contract, in one place: arrows move the selection, Return
    /// runs it, Escape dismisses.
    ///
    /// Handled here rather than by making the bar first responder, so the field
    /// keeps focus throughout: the user is always typing, even while walking
    /// the list, and one more keystroke can narrow it again.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
            return true
        case #selector(NSResponder.insertTab(_:)):
            if activeSiteSearch == nil, let site = SiteSearch.match(field.stringValue) {
                setSiteSearch(site)
                field.stringValue = ""
                return true
            }
            if let selectedIndex, visibleResults.indices.contains(selectedIndex) {
                let item = visibleResults[selectedIndex]
                let fillText: String
                switch item.kind {
                case .search, .command, .space:
                    fillText = item.title
                case .openTab, .history, .bookmark, .blockedWebsite, .addressShortcut:
                    fillText = item.subtitle
                }
                field.stringValue = fillText
                field.currentEditor()?.moveToEndOfLine(nil)
                scheduleQuery(for: fillText)
                return true
            }
            return false
        case #selector(NSResponder.insertNewline(_:)):
            guard !textView.hasMarkedText() else { return false }
            submit()
            return true
        case #selector(NSResponder.deleteBackward(_:)):
            if activeSiteSearch != nil, field.stringValue.isEmpty {
                setSiteSearch(nil)
                return true
            }
            return false
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
    }
}
