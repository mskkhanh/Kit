import CryptoKit
import Foundation
import Security

/// One login in Kit's own password vault.
struct VaultLogin: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    /// Lowercased host the login belongs to, such as accounts.google.com.
    var host: String
    var title: String
    var username: String
    var password: String
    var notes: String
    var created: Date
    var updated: Date

    init(id: UUID = UUID(), host: String, title: String = "", username: String, password: String, notes: String = "",
         created: Date = Date(), updated: Date = Date()) {
        self.id = id
        self.host = host.lowercased()
        self.title = title
        self.username = username
        self.password = password
        self.notes = notes
        self.created = created
        self.updated = updated
    }

    var credential: PasswordCredential { PasswordCredential(host: host, username: username, password: password) }
}

/// Which saved hosts a page may use.
///
/// A login saved for accounts.google.com fills on accounts.google.com first,
/// and then on any other google.com host -- the way Safari treats a site and
/// its subdomains. Hosts on different sites never match.
enum PasswordHostMatcher {
    /// Second-level labels that are part of a country's public suffix, as in
    /// example.co.uk or example.com.vn: the site is then the last three labels.
    private static let countrySecondLevels: Set<String> = [
        "co", "com", "net", "org", "gov", "edu", "ac", "or", "ne", "go", "gob", "mil", "nic", "info", "biz", "name"
    ]

    static func site(of host: String) -> String {
        let labels = host.lowercased().split(separator: ".").map(String.init)
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        // An IP address is its own site.
        if labels.allSatisfy({ Int($0) != nil }) { return labels.joined(separator: ".") }
        let tld = labels[labels.count - 1]
        let second = labels[labels.count - 2]
        let keep = tld.count == 2 && countrySecondLevels.contains(second) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    /// 0 for the same host, 1 for the same site, nil for no match.
    static func rank(saved: String, page: String) -> Int? {
        let saved = saved.lowercased(), page = page.lowercased()
        guard !saved.isEmpty, !page.isEmpty else { return nil }
        if saved == page { return 0 }
        if strippingWWW(saved) == strippingWWW(page) { return 0 }
        return site(of: saved) == site(of: page) ? 1 : nil
    }

    private static func strippingWWW(_ host: String) -> String {
        host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// The key that seals the vault, kept as one item in the login Keychain.
///
/// One item rather than one per login: macOS ties a Keychain item to the app
/// that made it, so a rebuilt Kit is asked about each item again. With a single
/// key that is one prompt, not one per saved website.
protocol VaultKeyProviding {
    func loadKey() -> SymmetricKey?
    func storeKey(_ key: SymmetricKey) -> Bool
}

struct KeychainVaultKey: VaultKeyProviding {
    static let service = "Kylmora Password Vault"
    static let account = "vault-key"

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account
        ]
    }

    func loadKey() -> SymmetricKey? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    func storeKey(_ key: SymmetricKey) -> Bool {
        var attributes = query
        attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        attributes[kSecAttrLabel as String] = Self.service
        attributes[kSecAttrDescription as String] = "Kit password vault key"
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    /// Whether the key item exists, asked without reading its secret -- so
    /// it never raises a Keychain prompt.
    var exists: Bool {
        var query = query
        query[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
}

/// Kit's saved logins: one AES-GCM sealed file in Application Support, whose
/// key is in the login Keychain. Opened on first use (a login form, the import,
/// the manager), never at launch, and held in memory after that.
@MainActor
final class PasswordVault {
    static let shared = PasswordVault()

    enum VaultError: Error {
        /// The Keychain refused the key, or the user denied access.
        case keyUnavailable
        /// The file is there but does not open with the key.
        case unreadable
    }

    private let fileURL: URL
    private let keys: VaultKeyProviding
    private var key: SymmetricKey?
    private var logins: [VaultLogin]?
    var onChange: (() -> Void)?

    init(fileURL: URL = AppPaths.supportDirectory.appending(path: "passwords.vault"),
         keys: VaultKeyProviding = KeychainVaultKey()) {
        self.fileURL = fileURL
        self.keys = keys
    }

    /// Opens the vault if needed. A vault that has never been written is empty.
    func open() throws -> [VaultLogin] {
        if let logins { return logins }
        let exists = FileManager.default.fileExists(atPath: fileURL.path)
        if let stored = keys.loadKey() {
            key = stored
        } else if exists {
            // A file with no key can never be read again; leave it for the
            // user rather than overwrite it.
            throw VaultError.keyUnavailable
        } else {
            let fresh = SymmetricKey(size: .bits256)
            guard keys.storeKey(fresh) else { throw VaultError.keyUnavailable }
            key = fresh
        }
        var loaded: [VaultLogin] = []
        if exists {
            guard let key, let sealed = try? Data(contentsOf: fileURL),
                  let box = try? AES.GCM.SealedBox(combined: sealed),
                  let plain = try? AES.GCM.open(box, using: key),
                  let decoded = try? Self.decoder.decode([VaultLogin].self, from: plain) else {
                throw VaultError.unreadable
            }
            loaded = decoded
        }
        logins = loaded
        return loaded
    }

    var isOpen: Bool { logins != nil }

    /// Every login, sorted by site then username. Empty when the vault will not open.
    func all() -> [VaultLogin] {
        ((try? open()) ?? []).sorted {
            $0.host == $1.host ? $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending : $0.host < $1.host
        }
    }

    /// The logins a page on `host` may fill, the exact host first, then the
    /// same site, most recently changed first within each.
    func logins(forPageHost host: String) -> [VaultLogin] {
        guard !host.isEmpty, let all = try? open() else { return [] }
        var ranked: [(login: VaultLogin, rank: Int)] = []
        for login in all {
            if let rank = PasswordHostMatcher.rank(saved: login.host, page: host) { ranked.append((login, rank)) }
        }
        ranked.sort { a, b in a.rank == b.rank ? a.login.updated > b.login.updated : a.rank < b.rank }
        return ranked.map { $0.login }
    }

    /// Adds a login, or updates the password of the one with the same host and username.
    @discardableResult
    func save(host: String, username: String, password: String, title: String = "", notes: String = "") -> Bool {
        guard var all = try? open() else { return false }
        let host = host.lowercased()
        if let index = all.firstIndex(where: { $0.host == host && $0.username == username }) {
            all[index].password = password
            all[index].updated = Date()
            if !title.isEmpty { all[index].title = title }
            if !notes.isEmpty { all[index].notes = notes }
        } else {
            all.append(VaultLogin(host: host, title: title, username: username, password: password, notes: notes))
        }
        return commit(all)
    }

    func remove(id: UUID) {
        guard var all = try? open() else { return }
        all.removeAll { $0.id == id }
        commit(all)
    }

    func removeAll() {
        guard (try? open()) != nil else { return }
        commit([])
    }

    struct ImportSummary: Equatable {
        var added = 0
        var updated = 0
        var unchanged = 0
        var skipped = 0
    }

    /// Merges imported logins: new ones are added, a changed password replaces
    /// the stored one, identical ones are left as they are.
    func importLogins(_ incoming: [VaultLogin], skipped: Int = 0) throws -> ImportSummary {
        var all = try open()
        var summary = ImportSummary(skipped: skipped)
        for login in incoming {
            if let index = all.firstIndex(where: { $0.host == login.host && $0.username == login.username }) {
                if all[index].password == login.password {
                    summary.unchanged += 1
                    continue
                }
                all[index].password = login.password
                if !login.title.isEmpty { all[index].title = login.title }
                if !login.notes.isEmpty { all[index].notes = login.notes }
                all[index].updated = Date()
                summary.updated += 1
            } else {
                all.append(login)
                summary.added += 1
            }
        }
        guard commit(all) else { throw VaultError.unreadable }
        return summary
    }

    @discardableResult
    private func commit(_ updated: [VaultLogin]) -> Bool {
        guard let key, let plain = try? Self.encoder.encode(updated),
              let sealed = try? AES.GCM.seal(plain, using: key).combined else { return false }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try sealed.write(to: fileURL, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            return false
        }
        logins = updated
        onChange?()
        return true
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
