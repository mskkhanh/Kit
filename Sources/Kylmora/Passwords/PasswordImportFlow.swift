import AppKit
import UniformTypeIdentifiers

/// The steps to bring the Passwords app's logins into Kit: explain the export,
/// pick the file, merge it into the vault, and offer to throw the plain-text
/// file away.
@MainActor
enum PasswordImportFlow {
    static func run(from window: NSWindow?) {
        let intro = NSAlert()
        intro.messageText = "Import passwords from the Passwords app"
        intro.informativeText = """
        1. In the Passwords app, choose File > Export All Passwords to File… and save the file.
        2. Come back here and choose that file.

        Kit copies the logins into its own encrypted vault. Later changes in the Passwords app reach Kit only when you import again.
        """
        intro.addButton(withTitle: "Choose File…")
        intro.addButton(withTitle: "Cancel")
        let hasPasswordsApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Passwords") != nil
        if hasPasswordsApp { intro.addButton(withTitle: "Open Passwords") }
        switch intro.runModal() {
        case .alertFirstButtonReturn:
            break
        case .alertThirdButtonReturn:
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Passwords") {
                NSWorkspace.shared.open(url)
            }
            return
        default:
            return
        }

        let panel = NSOpenPanel()
        panel.title = "Choose the exported passwords file"
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let file = panel.url else { return }
        importFile(file)
    }

    static func importFile(_ file: URL, vault: PasswordVault = .shared) {
        let summary: PasswordVault.ImportSummary
        do {
            let data = try Data(contentsOf: file)
            let text = String(decoding: data, as: UTF8.self)
            let parsed = try PasswordCSVImport.parse(text)
            summary = try vault.importLogins(parsed.logins, skipped: parsed.skipped)
        } catch PasswordCSVImport.ImportError.notAPasswordExport {
            fail("This file is not a passwords export.", "Choose the .csv file the Passwords app saved with File > Export All Passwords to File….")
            return
        } catch PasswordVault.VaultError.keyUnavailable {
            fail("Kit could not open its password vault.", "macOS did not give Kit its vault key. If a Keychain prompt appears, choose Always Allow, then try again.")
            return
        } catch {
            fail("The passwords could not be imported.", error.localizedDescription)
            return
        }

        let done = NSAlert()
        done.messageText = "Imported \(summary.added + summary.updated) logins"
        var lines = ["\(summary.added) new, \(summary.updated) updated, \(summary.unchanged) already in Kit."]
        if summary.skipped > 0 {
            lines.append("\(summary.skipped) skipped (no website or no password, such as app-only entries).")
        }
        lines.append("")
        lines.append("The exported file holds every password as plain text. Move it to the Trash now? Empty the Trash afterwards to remove it for good.")
        done.informativeText = lines.joined(separator: "\n")
        done.addButton(withTitle: "Move File to Trash")
        done.addButton(withTitle: "Keep File")
        if done.runModal() == .alertFirstButtonReturn {
            do {
                try FileManager.default.trashItem(at: file, resultingItemURL: nil)
            } catch {
                fail("The file could not be moved to the Trash.", "Delete \(file.lastPathComponent) yourself in Finder.")
            }
        }
    }

    private static func fail(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }
}
