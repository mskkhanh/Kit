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
                                symbolScale: Style.Metrics.compactTopBarScale)
    let forwardButton = IconButton(symbolName: "chevron.right", label: "Forward",
                                   symbolScale: Style.Metrics.compactTopBarScale)
    let addressField = AddressField()
    let downloadsButton = DownloadsToolbarButton()

    let inlineTabArea = NSView()
    private let actionStack = NSStackView()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        let navigation = NSStackView(views: [backButton, forwardButton])
        navigation.orientation = .horizontal
        navigation.spacing = Style.Metrics.iconButtonSpacing
        navigation.setHuggingPriority(.required, for: .horizontal)

        actionStack.orientation = .horizontal
        actionStack.spacing = Style.Metrics.iconButtonSpacing
        actionStack.setHuggingPriority(.required, for: .horizontal)

        navigation.translatesAutoresizingMaskIntoConstraints = false
        actionStack.translatesAutoresizingMaskIntoConstraints = false
        inlineTabArea.translatesAutoresizingMaskIntoConstraints = false
        addSubview(navigation)
        addSubview(inlineTabArea)
        addSubview(actionStack)
        addSubview(downloadsButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Style.Metrics.compactTopBarHeight),

            navigation.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Style.Metrics.chromeInset),
            navigation.centerYAnchor.constraint(equalTo: centerYAnchor),
            inlineTabArea.leadingAnchor.constraint(equalTo: navigation.trailingAnchor, constant: 10),
            inlineTabArea.widthAnchor.constraint(greaterThanOrEqualToConstant: 158),
            inlineTabArea.centerYAnchor.constraint(equalTo: centerYAnchor),
            inlineTabArea.heightAnchor.constraint(equalToConstant: TabStripView.height),
            inlineTabArea.trailingAnchor.constraint(equalTo: actionStack.leadingAnchor, constant: -8),

            actionStack.trailingAnchor.constraint(equalTo: downloadsButton.leadingAnchor,
                                                   constant: -Style.Metrics.iconButtonSpacing),
            actionStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            downloadsButton.trailingAnchor.constraint(equalTo: trailingAnchor,
                                                       constant: -Style.Metrics.topBarTrailingInset),
            downloadsButton.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("ContentTopBar is created in code only")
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
                           symbolScale: Style.Metrics.compactTopBarScale, onClick: action.handler)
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
}
