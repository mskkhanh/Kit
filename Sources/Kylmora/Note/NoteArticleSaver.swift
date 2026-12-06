import Foundation

struct NoteArticle: Sendable {
    let title: String
    let markdown: String
    var byline: String? = nil
}

struct NoteArticleSaver: Sendable {
    private let directory: URL
    // Keep filename selection and the atomic write together across Kit saves.
    private static let writeLock = NSLock()

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Documents/khanh/Web", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    @discardableResult
    func save(article: NoteArticle, url: URL, date: Date = .now) throws -> URL {
        try Self.writeLock.withLock {
            let files = FileManager.default
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let existing = try matchingFile(for: url)
            let destination = existing?.url ?? availableFile(title: article.title, url: url)
            let quotes = existing.flatMap { Self.quotesSection(in: $0.contents) }
            let markdown = Self.markdown(article: article, url: url, date: date, quotes: quotes)
            try Data(markdown.utf8).write(to: destination, options: .atomic)
            return destination
        }
    }

    func existingFile(for url: URL) -> URL? {
        try? matchingFile(for: url)?.url
    }

    private func matchingFile(for url: URL) throws -> (url: URL, contents: String)? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        let source = url.absoluteString.prefix(while: { $0 != "#" })
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension.lowercased() == "md" {
            guard let values = try? file.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let contents = try? String(contentsOf: file, encoding: .utf8),
                  Self.sourceURL(in: contents) == source
            else { continue }
            let destination = directory.appending(path: file.lastPathComponent, directoryHint: .notDirectory)
            return (destination, contents)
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

    private static func sourceURL(in markdown: String) -> Substring? {
        let lines = markdown.split(maxSplits: 3, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count >= 3 else { return nil }
        return lines[2].prefix(while: { $0 != "#" })
    }

    private static func quotesSection(in markdown: String) -> Substring? {
        guard let marker = markdown.split(whereSeparator: \.isNewline).last(where: { $0 == "## Quotes" })
        else { return nil }
        return markdown[marker.startIndex...]
    }

    private static func markdown(article: NoteArticle, url: URL, date: Date, quotes: Substring?) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        let title = oneLine(article.title)
        let body = article.markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        return "# \(title.isEmpty ? url.host() ?? "Untitled" : title)\n\n\(url.absoluteString)\n\(formatter.string(from: date))\n\n\(body)\n"
            + (quotes.map { "\n\($0)" } ?? "")
    }
}
