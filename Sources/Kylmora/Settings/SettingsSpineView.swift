import AppKit

/// The list of panes down the left of the Settings window.
///
/// A coloured mark and a name per row, in a column a hundred points narrower
/// than the system's own source list. Two earlier versions of this were thrown
/// away: a 236-point rail of plain rows, which was the same list every Mac app
/// has, and a 66-point column of glyph tiles with no names at all, which looked
/// better and was worse -- a colour you have not learned yet is not a label,
/// and the only way to learn it was to click all thirteen.
///
/// So both: the mark is what you reach for once you know the pane, the name is
/// what tells you the first time.
@MainActor
final class SettingsSpineView: NSView {
    /// A pane was chosen.
    var onSelect: ((SettingsWindowController.Pane) -> Void)?
    /// What was typed in the search field.
    var onSearch: ((String) -> Void)?

    private let ground = SettingsPlateView()
    private let brand = SettingsBrandHeader()

    private let scroll = NSScrollView()
    private let stack = TopDownStackView()
    private var rows: [SettingsWindowController.Pane: RowView] = [:]
    private var headings: [SettingsWindowController.PaneGroup: NSView] = [:]
    private let search = SettingsSearchField()
    private let empty = NSTextField(labelWithString: "No settings match")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        // The moments an exit is never delivered: the window stops being key,
        // or the app goes behind another one.
        for name: NSNotification.Name in [
            NSWindow.didResignKeyNotification,
            NSWindow.didBecomeKeyNotification,
            NSApplication.didResignActiveNotification,
            NSApplication.didBecomeActiveNotification
        ] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(refreshHover), name: name, object: nil
            )
        }

        // A frosted pane over the canvas, with the lake showing faintly
        // through its lower half and a hairline down its trailing edge.
        ground.fill = Style.Colors.settingsSpineGround
        addSubview(ground)
        let edge = SettingsHairlineView()
        addSubview(edge)
        addSubview(brand)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Style.SettingsUI.spineTileGap
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 16, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = stack
        addSubview(scroll)

        search.onChange = { [weak self] query in self?.onSearch?(query) }
        addSubview(search)

        empty.font = Style.Fonts.settingsNote
        empty.textColor = Style.Colors.tertiaryText
        empty.isHidden = true
        empty.translatesAutoresizingMaskIntoConstraints = false
        addSubview(empty)

        let inset = Style.SettingsUI.railInset

        NSLayoutConstraint.activate([
            ground.topAnchor.constraint(equalTo: topAnchor),
            ground.leadingAnchor.constraint(equalTo: leadingAnchor),
            ground.trailingAnchor.constraint(equalTo: trailingAnchor),
            ground.bottomAnchor.constraint(equalTo: bottomAnchor),
            edge.topAnchor.constraint(equalTo: topAnchor),
            edge.bottomAnchor.constraint(equalTo: bottomAnchor),
            edge.trailingAnchor.constraint(equalTo: trailingAnchor),
            edge.widthAnchor.constraint(equalToConstant: 1),

            brand.topAnchor.constraint(equalTo: topAnchor, constant: Style.SettingsUI.titlebarHeight - 8),
            brand.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset + 4),
            brand.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),

            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: Style.SettingsUI.spineWidth),
            search.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 14),
            search.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            search.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            empty.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 14),
            empty.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset + 8),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])

        build()
        setAccessibilityRole(.list)
        setAccessibilityLabel("Settings panes")
    }

    required init?(coder: NSCoder) {
        fatalError("SettingsSpineView is created in code only")
    }

    private func build() {
        var lastGroup: SettingsWindowController.PaneGroup?
        for pane in SettingsWindowController.Pane.allCases {
            if pane.group != lastGroup {
                let heading = HeadingView(title: pane.group.title, isFirst: lastGroup == nil)
                headings[pane.group] = heading
                stack.addArrangedSubview(heading)
                heading.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                lastGroup = pane.group
            }
            let row = RowView(
                title: pane.title, symbolName: pane.symbolName, accent: Style.Colors.secondaryText
            ) { [weak self] in self?.onSelect?(pane) }
            row.showsChevronWhenChosen = true
            rows[pane] = row
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

    }


    /// Every row works out again whether the pointer is on it.
    ///
    /// Called when the window stops being the key one and when the app is no
    /// longer in front: those are the moments a row is left lit with nothing
    /// under it, because an exit is never delivered to a background app.
    @objc func refreshHover() {
        for row in rows.values { row.refreshHover() }
    }

    func select(_ pane: SettingsWindowController.Pane) {
        for (each, row) in rows { row.isChosen = each == pane }
    }

    /// The row for a pane, so a test can look at what the list drew.
    func row(for pane: SettingsWindowController.Pane) -> RowView? { rows[pane] }

    /// Whether the list is showing this pane as the chosen one.
    func isChosen(_ pane: SettingsWindowController.Pane) -> Bool {
        rows[pane]?.isChosen ?? false
    }

    /// Shows only these panes, and only the headings that still have one.
    func show(_ visible: [SettingsWindowController.Pane]) {
        let visible = Set(visible)
        for (pane, row) in rows { row.isHidden = !visible.contains(pane) }
        for (group, heading) in headings {
            heading.isHidden = !visible.contains { $0.group == group }
        }
        empty.isHidden = !visible.isEmpty
    }

    /// Puts the keyboard in the search field.
    func focusSearch() { search.focus() }

    /// A stack that fills from the top.
    ///
    /// An `NSScrollView`'s document view is bottom-left by default, so a plain
    /// stack of rows hangs from the bottom of the clip and the first heading is
    /// cut off at the top the moment the list is taller than the window.
    private final class TopDownStackView: NSStackView {
        override var isFlipped: Bool { true }
    }

    // MARK: - A group heading

    private final class HeadingView: NSView {
        init(title: String, isFirst: Bool) {
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            let label = NSTextField(labelWithString: "")
            label.attributedStringValue = NSAttributedString(
                string: title.uppercased(),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: Style.Colors.secondaryText,
                    .kern: 1.2
                ]
            )
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(
                    equalTo: leadingAnchor,
                    constant: Style.SettingsUI.railInset + 8
                ),
                label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
                label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
                label.topAnchor.constraint(equalTo: topAnchor, constant: isFirst ? 6 : 16)
            ])
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) {
            fatalError("HeadingView is created in code only")
        }
    }

    // MARK: - A pane row

    /// The rows are `SettingsRailRow`, which the Websites pane's category list
    /// uses too. It began here, as a private class; it moved out the moment a
    /// second list in the window needed to look and behave the same.
    typealias RowView = SettingsRailRow

}
