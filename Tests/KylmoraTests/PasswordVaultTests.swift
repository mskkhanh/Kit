import AppKit
import CryptoKit
import Foundation
import Testing
import WebKit
@testable import Kylmora

/// Holds the vault key in memory so tests never touch the real Keychain.
final class MemoryVaultKey: VaultKeyProviding {
    var key: SymmetricKey?
    var refuses = false
    func loadKey() -> SymmetricKey? { key }
    func storeKey(_ key: SymmetricKey) -> Bool {
        guard !refuses else { return false }
        self.key = key
        return true
    }
}

@Suite("Password vault and Passwords app import")
@MainActor
struct PasswordVaultTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "vault-\(UUID().uuidString).vault")
    }

    @Test("The Passwords app's export parses, quotes, line breaks and all")
    func parsesAppleExport() throws {
        let csv = "\u{FEFF}Title,URL,Username,Password,Notes,OTPAuth\r\n"
            + "accounts.google.com (ada@gmail.com),https://accounts.google.com/,ada@gmail.com,\"p,a\"\"ss\",\"line 1\nline 2\",\r\n"
            + "facebook.com,www.facebook.com,ada,fbpass,,\r\n"
            + "An app,android://abc@com.example.app/,ada,x,,\r\n"
            + "No password,https://example.com/,ada,,,\r\n"
        let result = try PasswordCSVImport.parse(csv)
        #expect(result.logins.count == 2)
        #expect(result.skipped == 2)
        let google = try #require(result.logins.first)
        #expect(google.host == "accounts.google.com")
        #expect(google.username == "ada@gmail.com")
        #expect(google.password == "p,a\"ss")
        #expect(google.notes == "line 1\nline 2")
        #expect(result.logins[1].host == "www.facebook.com")
    }

    @Test("Chrome's export reads too; other CSV files are refused")
    func otherFormats() throws {
        let chrome = "name,url,username,password,note\nGitHub,https://github.com/login,ada,gh,\n"
        #expect(try PasswordCSVImport.parse(chrome).logins.first?.host == "github.com")
        #expect(throws: PasswordCSVImport.ImportError.notAPasswordExport) {
            try PasswordCSVImport.parse("date,amount\n2026-01-01,4\n")
        }
    }

    @Test("A login fills on its own site and its subdomains, never on another site")
    func hostMatching() {
        #expect(PasswordHostMatcher.rank(saved: "accounts.google.com", page: "accounts.google.com") == 0)
        #expect(PasswordHostMatcher.rank(saved: "www.facebook.com", page: "facebook.com") == 0)
        #expect(PasswordHostMatcher.rank(saved: "accounts.google.com", page: "mail.google.com") == 1)
        #expect(PasswordHostMatcher.rank(saved: "google.com", page: "evilgoogle.com") == nil)
        #expect(PasswordHostMatcher.rank(saved: "shop.example.co.uk", page: "other.co.uk") == nil)
        #expect(PasswordHostMatcher.rank(saved: "a.example.co.uk", page: "b.example.co.uk") == 1)
        #expect(PasswordHostMatcher.rank(saved: "vnexpress.net", page: "id.vnexpress.net") == 1)
        #expect(PasswordHostMatcher.site(of: "shopee.com.vn") == "shopee.com.vn")
    }

    @Test("The same account saved under two addresses is offered once")
    func distinctAccounts() {
        let logins = [
            VaultLogin(host: "accounts.google.com", username: "ada@gmail.com", password: "a"),
            VaultLogin(host: "google.com", username: "Ada@gmail.com", password: "a"),
            VaultLogin(host: "google.com", username: "ada@gmail.com", password: "old"),
            VaultLogin(host: "google.com", username: "grace@gmail.com", password: "g")
        ]
        let shown = PasswordAutofill.distinct(logins)
        #expect(shown.map(\.host) == ["accounts.google.com", "google.com", "google.com"])
        #expect(shown.map(\.password) == ["a", "old", "g"])
    }

    @Test("Logins are sealed on disk, reopen with the key, and not without it")
    func sealedRoundTrip() throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let keys = MemoryVaultKey()
        let vault = PasswordVault(fileURL: file, keys: keys)
        #expect(vault.save(host: "github.com", username: "ada", password: "secret-123"))
        let raw = try Data(contentsOf: file)
        #expect(raw.range(of: Data("secret-123".utf8)) == nil, "the password is not in the file as text")
        #expect(raw.range(of: Data("github.com".utf8)) == nil)

        let reopened = PasswordVault(fileURL: file, keys: keys)
        #expect(reopened.logins(forPageHost: "github.com").first?.password == "secret-123")

        let otherKey = MemoryVaultKey()
        otherKey.key = SymmetricKey(size: .bits256)
        #expect(throws: PasswordVault.VaultError.unreadable) { try PasswordVault(fileURL: file, keys: otherKey).open() }
        let noKey = MemoryVaultKey()
        noKey.refuses = true
        #expect(throws: PasswordVault.VaultError.keyUnavailable) { try PasswordVault(fileURL: file, keys: noKey).open() }
        #expect(FileManager.default.fileExists(atPath: file.path), "a vault it cannot open is left alone")
    }

    @Test("Importing again adds new logins, updates changed ones and leaves the rest")
    func importMerges() throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let vault = PasswordVault(fileURL: file, keys: MemoryVaultKey())
        let first = try vault.importLogins([
            VaultLogin(host: "github.com", username: "ada", password: "one"),
            VaultLogin(host: "gitlab.com", username: "ada", password: "two")
        ], skipped: 1)
        #expect(first == .init(added: 2, updated: 0, unchanged: 0, skipped: 1))
        let second = try vault.importLogins([
            VaultLogin(host: "github.com", username: "ada", password: "changed"),
            VaultLogin(host: "gitlab.com", username: "ada", password: "two"),
            VaultLogin(host: "github.com", username: "grace", password: "three")
        ])
        #expect(second == .init(added: 1, updated: 1, unchanged: 1, skipped: 0))
        #expect(vault.all().count == 3)
        let github = vault.logins(forPageHost: "github.com")
        #expect(Set(github.map(\.username)) == ["ada", "grace"])
        #expect(github.first { $0.username == "ada" }?.password == "changed")
        vault.removeAll()
        #expect(PasswordVault(fileURL: file, keys: MemoryVaultKey()).isOpen == false)
    }

    @Test("A sign-in page in Kit gets its saved login filled")
    func fillsInPage() async throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let vault = PasswordVault(fileURL: file, keys: MemoryVaultKey())
        vault.save(host: "login.example.com", username: "ada@example.com", password: "hunter2")
        vault.save(host: "other.test", username: "nope", password: "nope")
        let defaults = UserDefaults(suiteName: "kit.passwords.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        settings.passwordUsesTouchID = false
        settings.passwordOfferAutofill = true
        settings.passwordProvider = .keychain
        let autofill = PasswordAutofill(settings: settings, vault: vault)
        autofill.migratesLegacyKeychain = false

        let configuration = WKWebViewConfiguration()
        autofill.attach(configuration.userContentController)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        webView.loadHTMLString("""
        <html><body><form id="f"><input id="u" type="email" name="email"><input id="p" type="password" name="pw"></form></body></html>
        """, baseURL: URL(string: "https://login.example.com/signin"))
        var ready = false
        for _ in 0..<100 {
            if (try? await webView.evaluateJavaScript("document.getElementById('p') && document.getElementById('p').dataset.kylmoraWired === '1'")) as? Bool == true {
                ready = true
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(ready)
        _ = try await webView.evaluateJavaScript("document.getElementById('p').dispatchEvent(new FocusEvent('focus')); true")
        var values: [String] = []
        for _ in 0..<100 {
            let result = try await webView.evaluateJavaScript("document.getElementById('u').value + '|' + document.getElementById('p').value") as? String ?? ""
            values = result.components(separatedBy: "|")
            if values.last?.isEmpty == false { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(values == ["ada@example.com", "hunter2"])

        // The same form on another site gets nothing.
        webView.loadHTMLString("""
        <html><body><form><input id="u" type="email"><input id="p" type="password"></form></body></html>
        """, baseURL: URL(string: "https://login.example.org/"))
        ready = false
        for _ in 0..<100 {
            if (try? await webView.evaluateJavaScript("location.host === 'login.example.org' && document.getElementById('p') && document.getElementById('p').dataset.kylmoraWired === '1'")) as? Bool == true {
                ready = true
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(ready)
        _ = try await webView.evaluateJavaScript("document.getElementById('p').dispatchEvent(new FocusEvent('focus')); true")
        try await Task.sleep(for: .milliseconds(500))
        let other = try await webView.evaluateJavaScript("document.getElementById('u').value + document.getElementById('p').value") as? String
        #expect(other == "")
    }
}
