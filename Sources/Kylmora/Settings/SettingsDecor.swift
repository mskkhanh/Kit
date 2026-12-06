import AppKit

/// The app's icon on a white tile, the way the design puts it everywhere the
/// brand appears: the top of the spine, the default-browser banner.
@MainActor
final class SettingsAppIconTile: SettingsPlateView {
    init(side: CGFloat) {
        super.init(frame: .zero)
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setAccessibilityElement(false)
        addSubview(icon)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 1),
            icon.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 1)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("SettingsAppIconTile is created in code only")
    }
}

/// The app identity above Settings navigation.
@MainActor
final class SettingsBrandHeader: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        let icon = SettingsAppIconTile(side: 32)
        let name = NSTextField(labelWithString: AppInfo.name)
        name.font = .systemFont(ofSize: 16, weight: .semibold)
        name.textColor = Style.Colors.primaryText
        name.translatesAutoresizingMaskIntoConstraints = false

        addSubview(icon)
        addSubview(name)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Style.SettingsUI.brandHeight),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            name.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            name.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(AppInfo.name)
    }

    required init?(coder: NSCoder) {
        fatalError("SettingsBrandHeader is created in code only")
    }
}

/// The pane's name, large, and a line under it saying what the page is for.
@MainActor
final class SettingsPageHeader: NSView {
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        title.font = Style.Fonts.settingsTitle
        title.textColor = Style.Colors.primaryText
        title.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: 14)
        subtitle.textColor = Style.Colors.secondaryText
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [title, subtitle])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setClippingResistancePriority(.defaultLow, for: .horizontal)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("SettingsPageHeader is created in code only")
    }

    func show(title: String, subtitle: String) {
        self.title.stringValue = title
        self.subtitle.stringValue = subtitle
        self.subtitle.isHidden = subtitle.isEmpty
        setAccessibilityLabel(title)
    }

    /// What the header says, for a test.
    var shownTitle: String { title.stringValue }
}

/// One section of a pane, as the design draws it: a panel holding a pastel
/// tile, the section's name and a line about it, then the card of rows.
///
/// The form puts a section's cards into `stack` instead of onto the page, so a
/// pane declares rows exactly as it always has and they land inside.
@MainActor
final class SettingsSectionPanel: SettingsPlateView {
    let stack = NSStackView()
    let title: String

    /// A panel with no header of its own: the form puts the section's
    /// heading in as the first thing in `stack`. Every pane that names its
    /// sections with a plain title gets the same panel General's do.
    init(plainTitled title: String) {
        self.title = title
        super.init(frame: .zero)
        dress()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setHuggingPriority(.defaultHigh, for: .vertical)
        addSubview(stack)
        let padding = Style.SettingsUI.sectionPanelPadding
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: padding + 2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
    }

    private func dress() {
        fill = Style.Colors.settingsSectionPanel
        stroke = Style.Colors.settingsCardStroke
        cornerRadius = Style.SettingsUI.sectionPanelRadius
    }

    /// A panel whose every row a pane has hidden goes too, rather than
    /// leaving an empty plate with a heading in it.
    override func layout() {
        refreshEmptiness()
        super.layout()
    }

    override func viewWillDraw() {
        refreshEmptiness()
        super.viewWillDraw()
    }

    private func refreshEmptiness() {
        let content = stack.arrangedSubviews.filter { ($0 as? SettingsFormRow)?.style != .header }
        guard !content.isEmpty else { return }
        let empty = content.allSatisfy(\.isHidden)
        if isHidden != empty { isHidden = empty }
    }

    init(title: String, subtitle: String?, symbolName: String, tint _: NSColor) {
        self.title = title
        super.init(frame: .zero)
        dress()

        let side = Style.SettingsUI.sectionTileSide
        let tile = SettingsPlateView()
        tile.fill = Style.Colors.settingsRailHover
        tile.cornerRadius = 13
        let glyph = NSImageView()
        glyph.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        glyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        glyph.contentTintColor = Style.Colors.secondaryText
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyph.setAccessibilityElement(false)
        tile.addSubview(glyph)

        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 17, weight: .bold)
        name.textColor = Style.Colors.primaryText
        let words = NSStackView(views: [name])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 3
        words.translatesAutoresizingMaskIntoConstraints = false
        if let subtitle {
            let line = NSTextField(wrappingLabelWithString: subtitle)
            line.font = .systemFont(ofSize: 12.5)
            line.textColor = Style.Colors.secondaryText
            line.maximumNumberOfLines = 2
            line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            words.addArrangedSubview(line)
        }

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(tile)
        header.addSubview(words)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        // Holds its content's height, so a panel stretched beside a taller
        // one keeps its card at the top instead of sliding it to the foot.
        stack.setHuggingPriority(.defaultHigh, for: .vertical)

        addSubview(header)
        addSubview(stack)
        let padding = Style.SettingsUI.sectionPanelPadding
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: side),
            tile.heightAnchor.constraint(equalToConstant: side),
            glyph.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: tile.centerYAnchor),

            header.topAnchor.constraint(equalTo: topAnchor, constant: padding),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding + 4),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding),
            tile.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            tile.topAnchor.constraint(equalTo: header.topAnchor),
            header.bottomAnchor.constraint(greaterThanOrEqualTo: tile.bottomAnchor),
            words.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 16),
            words.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor),
            words.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            words.topAnchor.constraint(greaterThanOrEqualTo: header.topAnchor),
            header.bottomAnchor.constraint(greaterThanOrEqualTo: words.bottomAnchor),

            stack.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -padding)
        ])
        // Only a ceiling at the foot, and the panel otherwise as short as it
        // can be: a panel stretched to match a taller one beside it keeps its
        // rows at the top and leaves the air below them.
        let shortest = heightAnchor.constraint(equalToConstant: 0)
        shortest.priority = .init(1)
        shortest.isActive = true
        // The header is as tall as its tile, or its words if they run longer,
        // and never stretched to soak up a taller neighbour's height.
        let snug = header.bottomAnchor.constraint(equalTo: tile.bottomAnchor)
        snug.priority = .defaultHigh
        snug.isActive = true

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) {
        fatalError("SettingsSectionPanel is created in code only")
    }

    override var isFlipped: Bool { true }
}
