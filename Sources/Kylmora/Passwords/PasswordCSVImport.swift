import Foundation

/// Reads the CSV that Apple's Passwords app writes with File > Export All
/// Passwords (Title, URL, Username, Password, Notes, OTPAuth). Chrome, Edge,
/// Firefox and most password managers export the same columns under similar
/// names, so those files read too.
enum PasswordCSVImport {
    struct Result: Equatable {
        var logins: [VaultLogin]
        /// Rows with no website or no password, and app-only entries.
        var skipped: Int
    }

    enum ImportError: Error, Equatable {
        /// The file has no column that looks like a website, username or password.
        case notAPasswordExport
    }

    static func parse(_ text: String) throws -> Result {
        let rows = rows(in: text)
        guard let header = rows.first else { throw ImportError.notAPasswordExport }
        let names = header.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func column(_ candidates: [String]) -> Int? {
            for candidate in candidates { if let index = names.firstIndex(of: candidate) { return index } }
            return nil
        }
        guard let urlColumn = column(["url", "website", "login_uri", "login url", "web site", "origin", "hostname"]),
              let passwordColumn = column(["password", "login_password"]) else {
            throw ImportError.notAPasswordExport
        }
        let userColumn = column(["username", "login_username", "user name", "login", "email", "user"])
        let titleColumn = column(["title", "name"])
        let notesColumn = column(["notes", "note", "comments", "extra"])

        var logins: [VaultLogin] = []
        var skipped = 0
        for row in rows.dropFirst() {
            if row.allSatisfy({ $0.isEmpty }) { continue }
            func value(_ index: Int?) -> String {
                guard let index, row.indices.contains(index) else { return "" }
                return row[index]
            }
            let password = value(passwordColumn)
            guard !password.isEmpty, let host = host(from: value(urlColumn)) else {
                skipped += 1
                continue
            }
            logins.append(VaultLogin(
                host: host,
                title: value(titleColumn),
                username: value(userColumn),
                password: password,
                notes: value(notesColumn)
            ))
        }
        return Result(logins: logins, skipped: skipped)
    }

    /// The host a saved website address belongs to. Addresses are often
    /// stored without a scheme; app entries (android://...) have no host.
    static func host(from address: String) -> String? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host(), host.contains(".") || host == "localhost" else { return nil }
        return host.lowercased()
    }

    /// RFC 4180 rows: quoted fields may hold commas, quotes ("") and line breaks.
    static func rows(in text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar?
        func next() -> Unicode.Scalar? {
            if let scalar = pending { pending = nil; return scalar }
            return iterator.next()
        }
        while let scalar = next() {
            if quoted {
                if scalar == "\"" {
                    if let following = next() {
                        if following == "\"" { field.unicodeScalars.append("\"") } else { quoted = false; pending = following }
                    } else {
                        quoted = false
                    }
                } else {
                    field.unicodeScalars.append(scalar)
                }
                continue
            }
            switch scalar {
            case "\"" where field.isEmpty:
                quoted = true
            case ",":
                row.append(field)
                field = ""
            case "\r":
                break
            case "\n":
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            case "\u{FEFF}" where rows.isEmpty && row.isEmpty && field.isEmpty:
                break
            default:
                field.unicodeScalars.append(scalar)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}
