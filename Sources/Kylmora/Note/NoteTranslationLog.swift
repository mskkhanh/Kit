import Foundation

/// A plain-text record of Add to Note translations that went wrong, so the
/// cause can be looked up later. It stays on this Mac.
struct NoteTranslationLog: Sendable {
    let file: URL
    /// Past this size the file moves to "….old.log" and a new one starts.
    var maxBytes = 1_000_000

    static let shared = NoteTranslationLog(
        file: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Kit/note-translation.log")
    )
    /// The article being translated, named in each entry.
    @TaskLocal static var article = ""
    /// Where entries go. Tests point it somewhere else.
    @TaskLocal static var current = shared

    private static let lock = NSLock()

    static func record(_ event: String, details: [(String, String)] = []) {
        current.append(event, details: details)
    }

    static func describe(_ error: Error) -> String {
        if let error = error as? NoteTranslationError { return error.localizedDescription }
        let detail = error as NSError
        return "\(detail.localizedDescription) [\(detail.domain) \(detail.code)]"
    }

    func append(_ event: String, details: [(String, String)] = []) {
        var entry = "[\(Date().formatted(.iso8601.time(includingFractionalSeconds: false)))] \(event)\n"
        if !Self.article.isEmpty { entry += "  article: \(Self.article)\n" }
        for (name, value) in details where !value.isEmpty {
            // The start of a reply is enough to see what came back.
            let shown = value.count > 2000 ? value.prefix(2000) + "… (\(value.count) characters)" : value[...]
            entry += "  \(name): \(shown.replacingOccurrences(of: "\n", with: "\n    "))\n"
        }
        Self.lock.withLock {
            let files = FileManager.default
            try? files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let size = (try? files.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
            if size > maxBytes {
                let old = file.deletingPathExtension().appendingPathExtension("old.log")
                try? files.removeItem(at: old)
                try? files.moveItem(at: file, to: old)
            }
            if !files.fileExists(atPath: file.path) {
                files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(entry.utf8))
        }
    }
}
