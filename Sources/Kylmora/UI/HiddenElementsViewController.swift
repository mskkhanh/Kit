import AppKit

@MainActor
final class HiddenElementsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let url: URL
    private let blocker: ContentBlocker
    private let onBack: () -> Void
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let empty = NSTextField(labelWithString: "No hidden elements for this site.")
    private var rules: [HiddenElementRule] = []

    init(url: URL, blocker: ContentBlocker = .shared, onBack: @escaping () -> Void) {
        self.url = url
        self.blocker = blocker
        self.onBack = onBack
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("HiddenElementsViewController is created in code only") }

    override func loadView() {
        let size = NSSize(width: 340, height: 300)
        view = NSView(frame: NSRect(origin: .zero, size: size))
        preferredContentSize = size

        let back = NSButton(
            image: NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")!,
            target: self, action: #selector(backTapped)
        )
        back.bezelStyle = .rounded
        back.controlSize = .small
        back.toolTip = "Back to protection"

        let title = NSTextField(labelWithString: "Hidden Elements")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        let site = NSTextField(labelWithString: SiteSettings.normalise(url.host() ?? ""))
        site.font = .systemFont(ofSize: 11)
        site.textColor = .secondaryLabelColor
        site.lineBreakMode = .byTruncatingTail
        let headings = NSStackView(views: [title, site])
        headings.orientation = .vertical
        headings.alignment = .leading
        headings.spacing = 2
        let header = NSStackView(views: [back, headings])
        header.alignment = .centerY
        header.spacing = 8

        let divider = NSBox()
        divider.boxType = .separator

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("hidden-element"))
        column.width = 312
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = [.width]
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = 48
        table.selectionHighlightStyle = .none
        table.setAccessibilityLabel("Hidden elements on this website")
        table.dataSource = self
        table.delegate = self

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        empty.font = .systemFont(ofSize: 12)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center

        let stack = NSStackView(views: [header, divider, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        empty.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        view.addSubview(empty)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])

        reload()
    }

    private func reload() {
        rules = blocker.hiddenElementRules(for: url)
        table.reloadData()
        empty.isHidden = !rules.isEmpty
    }

    @objc private func backTapped() { onBack() }

    func numberOfRows(in tableView: NSTableView) -> Int { rules.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("hidden-element-row")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? HiddenElementRow)
            ?? HiddenElementRow()
        cell.identifier = identifier
        let rule = rules[row]
        cell.show(title: blocker.description(for: rule), selector: rule.selector) { [weak self] in
            guard let self else { return }
            blocker.removeHiddenElement(rule)
            reload()
        }
        return cell
    }
}

@MainActor
private final class HiddenElementRow: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let remove = UnhideButton()
    private var hover: NSTrackingArea?
    private var isHovered = false
    private var onUnhide: (() -> Void)?

    init() {
        super.init(frame: .zero)

        label.font = .systemFont(ofSize: 12, weight: .medium)
        detail.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        detail.textColor = .secondaryLabelColor
        for field in [label, detail] {
            field.lineBreakMode = .byTruncatingMiddle
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        remove.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        remove.imagePosition = .imageOnly
        remove.isBordered = false
        remove.alphaValue = 0
        remove.toolTip = "Unhide element"
        remove.target = self
        remove.action = #selector(unhide)
        remove.onFocusChange = { [weak self] in self?.refreshButton() }
        remove.translatesAutoresizingMaskIntoConstraints = false

        let text = NSStackView(views: [label, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(text)
        addSubview(remove)

        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: remove.leadingAnchor, constant: -8),
            remove.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            remove.centerYAnchor.constraint(equalTo: centerYAnchor),
            remove.widthAnchor.constraint(equalToConstant: 26),
            remove.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    required init?(coder: NSCoder) { fatalError("HiddenElementRow is created in code only") }

    func show(title: String, selector: String, onUnhide: @escaping () -> Void) {
        label.stringValue = title
        detail.stringValue = selector
        toolTip = selector
        remove.setAccessibilityLabel("Unhide \(title)")
        self.onUnhide = onUnhide
        isHovered = isPointerInside
        refreshButton()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover = installHoverTracking(replacing: hover)
        isHovered = isPointerInside
        refreshButton()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshButton()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshButton()
    }

    private func refreshButton() {
        remove.alphaValue = isHovered || remove.hasKeyboardFocus ? 1 : 0
    }

    @objc private func unhide() { onUnhide?() }

    private final class UnhideButton: NSButton {
        var onFocusChange: (() -> Void)?
        private(set) var hasKeyboardFocus = false

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            hasKeyboardFocus = true
            onFocusChange?()
            return true
        }

        override func resignFirstResponder() -> Bool {
            guard super.resignFirstResponder() else { return false }
            hasKeyboardFocus = false
            onFocusChange?()
            return true
        }
    }
}
