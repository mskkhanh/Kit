import AppKit

/// The Passwords pane: where saved logins come from, the AutoFill switches, and
/// a way to manage what is stored. Kylmora's own AutoFill is backed by the macOS
/// login Keychain.
@MainActor
final class PasswordsSettingsViewController: NSViewController {
    private let settings: Settings
    private let useKeychain = NSButton(checkboxWithTitle: "Use Kit’s saved passwords", target: nil, action: nil)
    private let offerAutofill = NSButton(checkboxWithTitle: "Offer to AutoFill saved passwords", target: nil, action: nil)
    private let offerSave = NSButton(checkboxWithTitle: "Offer to save passwords", target: nil, action: nil)
    private let submitAutomatically = NSButton(checkboxWithTitle: "Submit form automatically", target: nil, action: nil)
    private let useTouchID = NSButton(checkboxWithTitle: "Use Touch ID", target: nil, action: nil)
    private var manager: PasswordsManagerWindowController?
    private let identityAutofill = NSButton(checkboxWithTitle: "AutoFill names, addresses and contact details", target: nil, action: nil)
    private let cardAutofill = NSButton(checkboxWithTitle: "AutoFill payment cards", target: nil, action: nil)
    private var autofillManager: AutofillManagerWindowController?

    init(settings: Settings = .shared) {
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("PasswordsSettingsViewController is created in code only")
    }

    override func loadView() {
        let form = SettingsForm()
        view = form

        form.addNote("Kit keeps saved logins in its own encrypted vault, locked with a key in your macOS Keychain.")
        form.addRow("", useKeychain)

        for box in [useKeychain, offerAutofill, offerSave, submitAutomatically, useTouchID] {
            box.target = self
            box.action = #selector(toggleChanged)
        }
        let manage = NSButton(title: "Manage Passwords\u{2026}", target: self, action: #selector(managePasswords))
        manage.bezelStyle = .rounded
        form.addRow("Password AutoFill", offerAutofill)
        form.addContinuation(offerSave)
        form.addContinuation(submitAutomatically)
        form.addContinuation(useTouchID)
        form.addContinuation(manage)

        form.addSection("Apple Passwords")
        let importButton = NSButton(title: "Import from Passwords App\u{2026}", target: self, action: #selector(importFromPasswordsApp))
        importButton.bezelStyle = .rounded
        form.addRow("Import", importButton)
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Passwords") != nil {
            let openPasswords = NSButton(title: "Open Passwords", target: self, action: #selector(openApplePasswords))
            openPasswords.bezelStyle = .rounded
            form.addContinuation(openPasswords)
        }
        form.addNote("Apple does not let other browsers read the Passwords app directly. Export from Passwords (File > Export All Passwords) and import the file here; Kit copies the logins into its vault. Changes you make later in Passwords do not reach Kit until you import again.")

        form.addSection("Identities and cards")
        for box in [identityAutofill, cardAutofill] {
            box.target = self
            box.action = #selector(toggleChanged)
        }
        form.addRow("", identityAutofill)
        form.addRow("", cardAutofill)
        let manageAutofill = NSButton(title: "Manage Identities & Cards\u{2026}", target: self, action: #selector(manageAutofill))
        manageAutofill.bezelStyle = .rounded
        form.addContinuation(manageAutofill)
        form.addNote("Click into a form and Kit fills the fields it recognises from your first identity. Cards are filled only on secure pages, after Touch ID when that is on above, and never submitted; the security code is never stored.")

        reload()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reload()
    }

    private func reload() {
        useKeychain.state = settings.passwordProvider == .keychain ? .on : .off
        offerAutofill.state = settings.passwordOfferAutofill ? .on : .off
        offerSave.state = settings.passwordOfferSave ? .on : .off
        submitAutomatically.state = settings.passwordSubmitAutomatically ? .on : .off
        useTouchID.state = settings.passwordUsesTouchID ? .on : .off
        identityAutofill.state = settings.formAutofillEnabled ? .on : .off
        cardAutofill.state = settings.cardAutofillEnabled ? .on : .off
    }



    @objc private func toggleChanged() {
        settings.passwordProvider = useKeychain.state == .on ? .keychain : .others
        settings.passwordOfferAutofill = offerAutofill.state == .on
        settings.passwordOfferSave = offerSave.state == .on
        settings.passwordSubmitAutomatically = submitAutomatically.state == .on
        settings.passwordUsesTouchID = useTouchID.state == .on
        settings.formAutofillEnabled = identityAutofill.state == .on
        settings.cardAutofillEnabled = cardAutofill.state == .on
    }

    @objc private func manageAutofill() {
        let controller = autofillManager ?? AutofillManagerWindowController()
        autofillManager = controller
        controller.showWindow(self)
        controller.window?.makeKeyAndOrderFront(self)
    }

    @objc private func managePasswords() {
        let controller = manager ?? PasswordsManagerWindowController()
        manager = controller
        controller.showWindow(self)
        controller.window?.makeKeyAndOrderFront(self)
    }

    @objc private func importFromPasswordsApp() {
        PasswordImportFlow.run(from: view.window)
    }

    @objc private func openApplePasswords() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Passwords") else { return }
        NSWorkspace.shared.open(url)
    }

}

/// A small window listing the logins in Kit's vault, with a filter and a way to
/// remove them. Passwords are never shown in the list -- only which sites and
/// usernames are stored.
@MainActor
final class PasswordsManagerWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private var credentials: [VaultLogin] = []
    private let tableView = NSTableView()
    private let empty = NSTextField(labelWithString: "No saved passwords yet.")
    private let search = NSSearchField()
    private let count = NSTextField(labelWithString: "")

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Passwords"
        super.init(window: window)
        window.center()
        window.isReleasedWhenClosed = false
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("PasswordsManagerWindowController is created in code only")
    }

    private func build() {
        guard let window else { return }
        let host = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("host"))
        host.title = "Website"
        host.width = 230
        let user = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("user"))
        user.title = "Username"
        user.width = 210
        tableView.addTableColumn(host)
        tableView.addTableColumn(user)
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        search.placeholderString = "Search websites and usernames"
        search.delegate = self
        search.translatesAutoresizingMaskIntoConstraints = false
        count.textColor = .secondaryLabelColor
        tableView.dataSource = self
        tableView.delegate = self

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        empty.textColor = .secondaryLabelColor
        empty.translatesAutoresizingMaskIntoConstraints = false

        let remove = NSButton(title: "Remove", target: self, action: #selector(removeSelected))
        remove.bezelStyle = .rounded
        let done = NSButton(title: "Done", target: self, action: #selector(closeWindow))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        let importButton = NSButton(title: "Import\u{2026}", target: self, action: #selector(importLogins))
        importButton.bezelStyle = .rounded
        let buttons = NSStackView(views: [remove, importButton, count, NSView(), done])
        buttons.orientation = .horizontal
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(search)
        container.addSubview(scroll)
        container.addSubview(empty)
        container.addSubview(buttons)
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            search.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            search.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12),
            buttons.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            buttons.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            buttons.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16)
        ])
        window.contentView = container
        PasswordVault.shared.onChange = { [weak self] in self?.reload() }
        reload()
    }

    override func showWindow(_ sender: Any?) {
        reload()
        super.showWindow(sender)
    }

    private func reload() {
        let all = PasswordVault.shared.all()
        let term = search.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        credentials = term.isEmpty ? all : all.filter {
            $0.host.contains(term) || $0.username.lowercased().contains(term) || $0.title.lowercased().contains(term)
        }
        empty.stringValue = all.isEmpty ? "No saved passwords yet. Import them from the Passwords app." : "No matches."
        empty.isHidden = !credentials.isEmpty
        count.stringValue = all.count == 1 ? "1 login" : "\(all.count) logins"
        tableView.reloadData()
    }

    func controlTextDidChange(_ obj: Notification) {
        reload()
    }

    @objc private func importLogins() {
        PasswordImportFlow.run(from: window)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { credentials.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard credentials.indices.contains(row) else { return nil }
        let credential = credentials[row]
        let text = tableColumn?.identifier.rawValue == "host" ? credential.host : credential.username
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    @objc private func removeSelected() {
        let rows = tableView.selectedRowIndexes.filter { credentials.indices.contains($0) }
        guard !rows.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = rows.count == 1 ? "Remove this login from Kit?" : "Remove \(rows.count) logins from Kit?"
        alert.informativeText = "This removes them from Kit only. The Passwords app keeps its own copy."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        for row in rows {
            PasswordVault.shared.remove(id: credentials[row].id)
        }
        reload()
    }

    @objc private func closeWindow() {
        window?.close()
    }
}
