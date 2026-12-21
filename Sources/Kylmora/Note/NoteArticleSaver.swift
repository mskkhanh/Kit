import Foundation

struct NoteArticle: Sendable {
    let title: String
    let markdown: String
    var byline: String? = nil
}

struct NoteArticleSaver: Sendable {
    private let directory: URL
    private let workspace: URL?
    // Keep filename selection and the atomic write together across Kit saves.
    private static let writeLock = NSLock()

    init(directory: URL = NoteFolder.defaultDirectory, within workspace: URL? = nil) {
        self.directory = directory
        self.workspace = workspace
    }

    @discardableResult
    func save(article: NoteArticle, url: URL) throws -> URL {
        try write(title: article.title, url: url) { existing in
            (existing?.quotes ?? "") + NoteFileMarkdown.article(title: article.title, url: url, body: article.markdown)
        }
    }

    func prependQuote(_ block: String, url: URL, titleIfMissing: String) throws -> URL {
        try write(title: titleIfMissing, url: url) { existing in
            block + (existing.map { $0.quotes + $0.article } ?? NoteFileMarkdown.article(title: titleIfMissing, url: url))
        }
    }

    private func write(title: String, url: URL, contents: (NoteFileMarkdown?) -> String) throws -> URL {
        try Self.writeLock.withLock {
            let files = FileManager.default
            if let workspace {
                let root = workspace.resolvingSymlinksInPath().standardizedFileURL.path
                let target = directory.resolvingSymlinksInPath().standardizedFileURL.path
                guard (target == root || target.hasPrefix(root + "/")),
                      try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                    throw CocoaError(.fileNoSuchFile)
                }
            } else {
                try files.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let existing = try matchingFile(for: url)
            let destination = existing?.url ?? availableFile(title: title, url: url)
            try Data(contents(existing?.note).utf8).write(to: destination, options: .atomic)
            return destination
        }
    }

    func existingFile(for url: URL) -> URL? {
        try? matchingFile(for: url)?.url
    }

    /// Updates a saved article in place, preserving its current quotes. The
    /// caller decides whether the current article is still safe to update.
    @discardableResult
    func update(_ file: URL, source: URL, article: (String) -> String?) throws -> Bool {
        try Self.writeLock.withLock {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return false }
            let contents = try String(contentsOf: file, encoding: .utf8)
            guard let note = NoteFileMarkdown(contents), contents == note.quotes + note.article,
                  note.source.prefix(while: { $0 != "#" }) == source.absoluteString.prefix(while: { $0 != "#" }),
                  let updated = article(note.article) else { return false }
            if updated != note.article {
                try Data((note.quotes + updated).utf8).write(to: file, options: .atomic)
            }
            return true
        }
    }

    private func matchingFile(for url: URL) throws -> (url: URL, note: NoteFileMarkdown)? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        let source = url.absoluteString.prefix(while: { $0 != "#" })
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension.lowercased() == "md" {
            guard let values = try? file.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let contents = try? String(contentsOf: file, encoding: .utf8),
                  let note = NoteFileMarkdown(contents),
                  note.source.prefix(while: { $0 != "#" }) == source
            else { continue }
            let destination = directory.appending(path: file.lastPathComponent, directoryHint: .notDirectory)
            return (destination, note)
        }
        return nil
    }

    private func availableFile(title: String, url: URL) -> URL {
        let name = Self.safeTitle(title, fallback: url.host() ?? "Untitled")
        let files = FileManager.default
        var suffix = 1
        while true {
            let filename = suffix == 1 ? "\(name).md" : "\(name) \(suffix).md"
            let file = directory.appending(path: filename, directoryHint: .notDirectory)
            // Item attributes also detect a dangling symbolic link.
            if (try? files.attributesOfItem(atPath: file.path)) == nil { return file }
            suffix += 1
        }
    }

    static func safeTitle(_ title: String, fallback: String) -> String {
        let primary = fileStem(title)
        if !primary.isEmpty { return primary }
        let host = fileStem(fallback)
        return host.isEmpty ? "Untitled" : host
    }

    private static func fileStem(_ title: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?*\"<>|").union(.controlCharacters)
        let cleaned = title.unicodeScalars.filter { !invalid.contains($0) }
        let normalized = oneLine(String(String.UnicodeScalarView(cleaned))).precomposedStringWithCanonicalMapping
        var name = ""
        // Leave room for the extension and collision suffix on filesystems
        // that limit filenames by bytes.
        for character in normalized.prefix(100) {
            guard name.utf8.count + String(character).utf8.count <= 240 else { break }
            name.append(character)
        }
        return oneLine(name)
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
