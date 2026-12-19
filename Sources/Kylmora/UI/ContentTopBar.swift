import AppKit

/// One trailing action in the top bar.
///
/// The trailing cluster is caller-supplied rather than hard-coded because
/// other browsers' own buttons there are features Kylmora does not have.
/// Inventing lookalikes would be fake UI; this way the bar shows exactly the
/// commands Kylmora actually has.
struct TopBarAction {
    let symbolName: String
    let label: String
    let handler: () -> Void

    init(symbolName: String, label: String, handler: @escaping () -> Void) {
        self.symbolName = symbolName
        self.label = label
        self.handler = handler
    }
}

/// Navigation, tabs with their address field, and page actions.
@MainActor
final class ContentTopBar: NSView {
    let backButton = IconButton(symbolName: "chevron.left", label: "Back",
                                height: Style.Metrics.compactTopBarHeight,
                                symbolScale: Style.Metrics.compactTopBarScale)
    let forwardButton = IconButton(symbolName: "chevron.right", label: "Forward",
                                   height: Style.Metrics.compactTopBarHeight,
                                   symbolScale: Style.Metrics.compactTopBarScale)
    let addressField = AddressField()
    let downloadsButton = DownloadsToolbarButton()

    let inlineTabArea = NSView()
    private let actionStack = NSStackView()
    private let blockCountdown = NSTextField(labelWithString: "")
    private var blockDeadline: Date?
    private var blockCountdownTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = Style.Colors.topBarFill.cgColor

        let navigation = NSStackView(views: [backButton, forwardButton])
        navigation.orientation = .horizontal
        navigation.spacing = Style.Metrics.iconButtonSpacing
        navigation.setHuggingPriority(.required, for: .horizontal)

        actionStack.orientation = .horizontal
        actionStack.spacing = Style.Metrics.iconButtonSpacing
        actionStack.setHuggingPriority(.required, for: .horizontal)

        blockCountdown.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        blockCountdown.textColor = .secondaryLabelColor
        blockCountdown.toolTip = "Time until this website is blocked"
        blockCountdown.setAccessibilityLabel("Website block countdown")
        blockCountdown.isHidden = true

        let pageControls = NSStackView(views: [blockCountdown, actionStack])
        pageControls.orientation = .horizontal
        pageControls.alignment = .centerY
        pageControls.spacing = Style.Metrics.iconButtonSpacing
        pageControls.setHuggingPriority(.required, for: .horizontal)

        navigation.translatesAutoresizingMaskIntoConstraints = false
        pageControls.translatesAutoresizingMaskIntoConstraints = false
        inlineTabArea.translatesAutoresizingMaskIntoConstraints = false
        addSubview(navigation)
        addSubview(inlineTabArea)
        addSubview(pageControls)
        addSubview(downloadsButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Style.Metrics.compactTopBarHeight),

            navigation.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Style.Metrics.chromeInset),
            navigation.centerYAnchor.constraint(equalTo: centerYAnchor),
            inlineTabArea.leadingAnchor.constraint(equalTo: navigation.trailingAnchor, constant: 10),
            inlineTabArea.widthAnchor.constraint(greaterThanOrEqualToConstant: 158),
            inlineTabArea.topAnchor.constraint(equalTo: topAnchor),
            inlineTabArea.bottomAnchor.constraint(equalTo: bottomAnchor),
            inlineTabArea.trailingAnchor.constraint(equalTo: pageControls.leadingAnchor, constant: -8),

            pageControls.trailingAnchor.constraint(equalTo: downloadsButton.leadingAnchor,
                                                    constant: -Style.Metrics.iconButtonSpacing),
            pageControls.centerYAnchor.constraint(equalTo: centerYAnchor),
            downloadsButton.trailingAnchor.constraint(equalTo: trailingAnchor,
                                                       constant: -Style.Metrics.topBarTrailingInset),
            downloadsButton.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("ContentTopBar is created in code only")
    }

    func isBackgroundHit(_ hit: NSView) -> Bool {
        var view: NSView? = hit
        while let current = view {
            if current === self { return true }
            if current is NSControl || current is TabStripCell || current === addressField { return false }
            view = current.superview
        }
        return false
    }

    /// Rebuilds the configurable actions beside the fixed Downloads button.
    func setActions(_ actions: [TopBarAction]) {
        for view in actionStack.arrangedSubviews {
            actionStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for action in actions {
            actionStack.addArrangedSubview(
                IconButton(symbolName: action.symbolName, label: action.label,
                           height: Style.Metrics.compactTopBarHeight,
                           symbolScale: Style.Metrics.compactTopBarScale,
                           showsHoverFeedback: false, onClick: action.handler)
            )
        }
        actionStack.isHidden = actions.isEmpty
        updateActionVisibility()
    }

    /// Drop buttons from the end first if a side panel leaves too little room
    /// for the address, tabs and every toolbar action.
    private func updateActionVisibility() {
        for (index, button) in actionStack.arrangedSubviews.enumerated() {
            actionStack.setVisibilityPriority(.init(rawValue: 999 - Float(index)), for: button)
        }
    }

    /// The button for one of the actions, to anchor a popover on.
    func actionButton(labelled label: String) -> NSView? {
        actionStack.arrangedSubviews.first { $0.accessibilityLabel() == label }
    }

    func update(canGoBack: Bool, canGoForward: Bool) {
        backButton.isEnabled = canGoBack
        forwardButton.isEnabled = canGoForward
    }

    func showBlockCountdown(until deadline: Date?) {
        guard blockDeadline != deadline else { return }
        blockDeadline = deadline
        blockCountdownTimer?.invalidate()
        blockCountdownTimer = nil
        blockCountdown.isHidden = deadline == nil
        guard let deadline else { return }
        updateBlockCountdown(deadline)

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.updateBlockCountdown(deadline) }
        }
        RunLoop.main.add(timer, forMode: .common)
        blockCountdownTimer = timer
    }

    private func updateBlockCountdown(_ deadline: Date) {
        let seconds = Int(max(0, deadline.timeIntervalSinceNow).rounded(.up))
        blockCountdown.stringValue = String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
