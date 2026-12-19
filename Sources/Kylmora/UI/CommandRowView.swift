import AppKit

/// One row of the command bar's result list: symbol, primary label, secondary
/// label.
///
/// The selection shows what Return opens. The address prompt gives
/// pointer hover a quieter highlight while keeping that selection in place.
@MainActor
final class CommandRowView: NSView {
    var onClick: (() -> Void)?
    /// Called when the pointer enters the row; the bar answers by selecting it.
    var onHover: (() -> Void)?
    var onRemove: (() -> Void)? {
        didSet {
            shortcutAtEdge.isActive = false
            shortcutBeforeRemove.isActive = false
            (onRemove == nil ? shortcutAtEdge : shortcutBeforeRemove).isActive = true
            updateRemoveButton()
        }
    }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let shortcutLabel = NSTextField(labelWithString: "")
    private let removeButton = IconButton(symbolName: "xmark", label: "Remove from History", side: 28)
    private lazy var shortcutAtEdge = shortcutLabel.trailingAnchor.constraint(
        equalTo: trailingAnchor, constant: -CommandBarMetrics.rowInset
    )
    private lazy var shortcutBeforeRemove = shortcutLabel.trailingAnchor.constraint(
        equalTo: removeButton.leadingAnchor, constant: -4
    )
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            applySelectionColours()
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.setAccessibilityElement(false)

        titleLabel.font = Style.Fonts.body
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.usesSingleLineMode = true
        titleLabel.setAccessibilityElement(false)

        subtitleLabel.font = .systemFont(ofSize: CommandBarMetrics.subtitleFontSize)
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.cell?.usesSingleLineMode = true
        subtitleLabel.setAccessibilityElement(false)
        // The address is the row's caption, not its point: it gives way first.
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        shortcutLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        shortcutLabel.alignment = .right
        shortcutLabel.cell?.usesSingleLineMode = true
        shortcutLabel.setAccessibilityElement(false)
        shortcutLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        shortcutLabel.setContentHuggingPriority(.required, for: .horizontal)
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false

        let labels = NSStackView(views: [titleLabel, subtitleLabel])
        labels.orientation = .horizontal
        labels.alignment = .lastBaseline
        labels.spacing = CommandBarMetrics.rowLabelSpacing
        labels.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(labels)
        addSubview(shortcutLabel)
        removeButton.isHidden = true
        removeButton.setClickHandler { [weak self] in self?.onRemove?() }
        addSubview(removeButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: CommandBarMetrics.rowHeight),
            iconView.leadingAnchor.constraint(
                equalTo: leadingAnchor,
                constant: CommandBarMetrics.rowInset
            ),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: CommandBarMetrics.rowIconSide),
            iconView.heightAnchor.constraint(equalToConstant: CommandBarMetrics.rowIconSide),
            labels.leadingAnchor.constraint(
                equalTo: iconView.trailingAnchor,
                constant: Style.Metrics.rowContentSpacing
            ),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            removeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            shortcutAtEdge,
            shortcutLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            labels.trailingAnchor.constraint(
                lessThanOrEqualTo: shortcutLabel.leadingAnchor,
                constant: -Style.Metrics.rowContentSpacing
            )
        ])

        setAccessibilityRole(.button)
        applySelectionColours()
    }

    required init?(coder: NSCoder) {
        fatalError("CommandRowView is created in code only")
    }

    func configure(_ result: CommandResult) {
        iconView.image = NSImage(systemSymbolName: result.symbolName, accessibilityDescription: nil)
        titleLabel.stringValue = result.title
        subtitleLabel.stringValue = result.subtitle
        let accessibilityLabel = result.symbolName == "lock.fill"
            ? "\(result.title), \(result.subtitle), website blocked"
            : "\(result.title), \(result.subtitle)"
        if let shortcut = result.shortcut, !shortcut.isEmpty {
            shortcutLabel.stringValue = shortcut
            shortcutLabel.isHidden = false
            setAccessibilityLabel("\(accessibilityLabel), shortcut \(shortcut)")
        } else {
            shortcutLabel.stringValue = ""
            shortcutLabel.isHidden = true
            setAccessibilityLabel(accessibilityLabel)
        }
    }

    /// Raise text and icon contrast against the selected row's gray fill.
    private func applySelectionColours() {
        titleLabel.textColor = isSelected ? .alternateSelectedControlTextColor : Style.Colors.primaryText
        subtitleLabel.textColor = isSelected ? .alternateSelectedControlTextColor : Style.Colors.secondaryText
        shortcutLabel.textColor = isSelected ? .alternateSelectedControlTextColor : Style.Colors.tertiaryText
        iconView.contentTintColor = isSelected ? .alternateSelectedControlTextColor : Style.Colors.secondaryText
        removeButton.contentTintColor = iconView.contentTintColor
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isSelected || (isHovered && onHover == nil) else { return }
        let fill = NSColor.white.withAlphaComponent(isSelected ? 0.17 : 0.08)
        fill.setFill()
        NSBezierPath(
            roundedRect: bounds,
            xRadius: CommandBarMetrics.rowCornerRadius,
            yRadius: CommandBarMetrics.rowCornerRadius
        ).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingArea = installHoverTracking(replacing: trackingArea)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateRemoveButton()
        onHover?()
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateRemoveButton()
        needsDisplay = true
    }

    private func updateRemoveButton() {
        removeButton.isHidden = onRemove == nil || !isHovered
    }

    /// The squeeze the row gives under a click. See `SpringPress`.
    ///
    /// This row is one of the few that acts on `mouseUp`, so it can hold the
    /// squeeze for as long as the button is actually held rather than flicking
    /// on a fixed clock.
    private lazy var press = SpringPress(view: self)

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === removeButton || hit.isDescendant(of: removeButton) ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        if acceptsSpringPress { press.down() }
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else {
            press.cancel()
            return
        }
        press.up()
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}
