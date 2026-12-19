import AppKit

/// Kit’s identity, source and license.
@MainActor
final class AboutSettingsViewController: NSViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("AboutSettingsViewController is created in code only")
    }

    override func loadView() {
        let form = SettingsForm()
        view = SettingsScrollingPane(form: form)
        buildLayout(in: form)
    }

    private func buildLayout(in form: SettingsForm) {
        form.addHero(makeHero())
        form.addRow("Source", Self.link("Kit on GitHub", url: AppInfo.website))
        form.addRow("Releases", Self.link("Kit Releases", url: AppInfo.website.appending(path: "releases")))
        form.addRow("License", Self.link("Apache 2.0 · Credits", url: AppInfo.website.appending(path: "blob/main/NOTICE")))
    }

    private func makeHero() -> NSView {
        let icon = SettingsAppIconTile(side: 58)
        let name = NSTextField(labelWithString: AppInfo.name)
        name.font = .systemFont(ofSize: 25, weight: .semibold)
        name.alignment = .center

        let version = AppInfo.version.replacingOccurrences(
            of: #"-\d+-g[0-9a-f]+(?:-dirty)?$"#, with: "", options: .regularExpression
        )
        let build = NSTextField(labelWithString: "Version \(version) (\(AppInfo.build))")
        build.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        build.textColor = Style.Colors.secondaryText
        build.alignment = .center
        build.isSelectable = true

        let stack = NSStackView(views: [icon, name, build])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 5
        stack.setCustomSpacing(8, after: icon)
        return stack
    }

    private static func link(_ text: String, url: URL) -> NSTextField {
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .link: url, .foregroundColor: Style.Colors.primaryText, .underlineStyle: NSUnderlineStyle.single.rawValue
        ])
        let field = NSTextField(labelWithAttributedString: attributed)
        field.allowsEditingTextAttributes = true
        field.isSelectable = true
        return field
    }
}
