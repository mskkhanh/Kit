import AppKit
import WebKit

/// The selected tab shows a centered favicon and site address until editing begins.
@MainActor
final class AddressField: NSView, NSTextFieldDelegate {
    var onNavigate: ((String) -> Void)?
    var onOpenPageMenu: ((NSView) -> Void)?

    let pageMenuButton = IconButton(symbolName: "chevron.down", label: "Page Menu", side: 24,
                                    symbolScale: Style.Metrics.compactTopBarScale)
    private let favicon = FaviconImageView(side: FaviconImageView.side * Style.Metrics.compactTopBarScale)
    private let addressLabel = NSTextField(labelWithString: "")
    private lazy var summary = NSStackView(views: [favicon, addressLabel])
    private let field = NSTextField()
    private var currentDisplay = ""
    private var currentURL: URL?
    private var highlight: RowHighlight?
    private var isHovered = false
    private var isEditing = false

    private static let placeholder = "Search or enter address"
    private static let cornerRadius: CGFloat = 8 * Style.Metrics.compactTopBarScale
    private static let sideInset: CGFloat = 32

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        if let layer { highlight = RowHighlight(in: layer, depth: .flat) }

        addressLabel.font = Style.Fonts.body
        addressLabel.lineBreakMode = .byTruncatingMiddle
        addressLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summary.orientation = .horizontal
        summary.alignment = .centerY
        summary.spacing = 6
        summary.detachesHiddenViews = true
        summary.translatesAutoresizingMaskIntoConstraints = false

        field.translatesAutoresizingMaskIntoConstraints = false
        field.delegate = self
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Style.Fonts.body
        field.textColor = Style.Colors.primaryText
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.isHidden = true
        field.placeholderString = Self.placeholder
        field.setAccessibilityLabel("Address")

        pageMenuButton.setClickHandler { [weak self] in
            guard let self else { return }
            self.onOpenPageMenu?(self.pageMenuButton)
        }
        for control in [summary, field, pageMenuButton] { addSubview(control) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Style.Metrics.iconButtonSide * Style.Metrics.compactTopBarScale),
            summary.centerXAnchor.constraint(equalTo: centerXAnchor),
            summary.centerYAnchor.constraint(equalTo: centerYAnchor),
            summary.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Self.sideInset),
            summary.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.sideInset),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.sideInset),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            pageMenuButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            pageMenuButton.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        show(display: nil, url: nil)
    }

    required init?(coder: NSCoder) { fatalError("AddressField is created in code only") }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(
            roundedRect: bounds.insetBy(dx: Style.Metrics.hairline / 2, dy: Style.Metrics.hairline / 2),
            xRadius: Self.cornerRadius,
            yRadius: Self.cornerRadius
        )
        Style.Colors.fieldFill.setFill()
        shape.fill()
        shape.lineWidth = Style.Metrics.hairline
        Style.Colors.fieldStroke.setStroke()
        shape.stroke()
    }

    override func layout() {
        super.layout()
        highlight?.layout(
            bounds, in: bounds.height, flipped: isFlipped,
            radius: Self.cornerRadius, scale: highlightScale
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        highlight?.refresh(appearance: effectiveAppearance)
        needsDisplay = true
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        updateHighlight()
    }

    private func updateHighlight() {
        highlight?.apply(
            isEditing ? .selected : (isHovered ? .hover : .rest),
            appearance: effectiveAppearance
        )
    }

    func show(display: String?, url: URL?, webView: WKWebView? = nil, isPrivate: Bool = false) {
        currentDisplay = display ?? ""
        let blocked = url.map { WebsiteBlocks.shared.contains($0) } ?? false
        if url != currentURL || blocked != showsBlockedWebsite {
            if let url {
                favicon.show(for: url, in: webView, isPrivate: isPrivate)
            } else {
                favicon.clear()
            }
        }
        showsBlockedWebsite = blocked
        currentURL = url
        favicon.isHidden = url == nil
        summary.toolTip = url?.absoluteString
        addressLabel.stringValue = currentDisplay.isEmpty ? Self.placeholder : currentDisplay
        addressLabel.textColor = currentDisplay.isEmpty ? .placeholderTextColor : Style.Colors.primaryText
        pageMenuButton.isHidden = url == nil
        if !isEditing { field.stringValue = editableAddress }
    }

    private var showsBlockedWebsite = false

    private var editableAddress: String { currentURL?.absoluteString ?? currentDisplay }

    func toolbarButton(at location: NSPoint) -> IconButton? {
        guard !pageMenuButton.isHidden,
              pageMenuButton.frame.contains(convert(location, from: nil)) else { return nil }
        return pageMenuButton
    }

    func textCursor(at location: NSPoint) -> NSCursor? {
        editAreaContains(location) ? .iBeam : nil
    }

    private func editAreaContains(_ location: NSPoint) -> Bool {
        bounds.insetBy(dx: Self.sideInset, dy: 0).contains(convert(location, from: nil))
    }

    func beginEditing(at location: NSPoint) -> Bool {
        guard editAreaContains(location), !isEditing, let window else { return false }
        field.stringValue = editableAddress
        setEditing(true)
        guard window.makeFirstResponder(field) else {
            setEditing(false)
            return false
        }
        field.currentEditor()?.selectAll(nil)
        return true
    }

    func finishEditing() {
        guard isEditing else { return }
        window?.makeFirstResponder(nil)
        setEditing(false)
    }

    private func setEditing(_ editing: Bool) {
        isEditing = editing
        summary.isHidden = editing
        field.isHidden = !editing
        updateHighlight()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        setEditing(false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            let text = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            finishEditing()
            if !text.isEmpty { onNavigate?(text) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            finishEditing()
            return true
        default:
            return false
        }
    }
}
