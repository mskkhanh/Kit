import AppKit
import WebKit

/// The selected tab shows a centered favicon and site address until editing begins.
@MainActor
final class AddressField: NSView {
    var onBeginEditing: (() -> Bool)?
    var onFinishEditing: (() -> Void)?
    var onOpenPageMenu: ((NSView) -> Void)?

    let pageMenuButton = IconButton(symbolName: "chevron.down", label: "Page Menu", side: 24,
                                    symbolScale: Style.Metrics.compactTopBarScale)
    private let favicon = FaviconImageView(side: FaviconImageView.side * Style.Metrics.compactTopBarScale)
    private let addressLabel = NSTextField(labelWithString: "")
    private lazy var summary = NSStackView(views: [favicon, addressLabel])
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

        pageMenuButton.setClickHandler { [weak self] in
            guard let self else { return }
            self.onOpenPageMenu?(self.pageMenuButton)
        }
        for control in [summary, pageMenuButton] { addSubview(control) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Style.Metrics.iconButtonSide * Style.Metrics.compactTopBarScale),
            summary.centerXAnchor.constraint(equalTo: centerXAnchor),
            summary.centerYAnchor.constraint(equalTo: centerYAnchor),
            summary.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Self.sideInset),
            summary.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.sideInset),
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
    }

    private var showsBlockedWebsite = false

    var editableAddress: String { currentURL?.absoluteString ?? currentDisplay }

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
        guard editAreaContains(location), !isEditing else { return false }
        return onBeginEditing?() ?? false
    }

    func finishEditing() {
        if isEditing { onFinishEditing?() }
    }

    func setEditing(_ editing: Bool) {
        isEditing = editing
        summary.isHidden = editing
        updateHighlight()
    }

}
