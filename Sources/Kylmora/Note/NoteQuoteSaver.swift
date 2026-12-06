import Foundation

struct NoteQuote {
    let text: String
    let note: String

    init?(text: String, note: String) {
        let trimmed = text.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        self.text = trimmed.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                guard let end = line.lastIndex(where: { !$0.isWhitespace }) else { return "" }
                return String(line[...end])
            }
            .joined(separator: "\n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        self.note = note.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .joined(separator: " ")
    }

    var markdownBlock: String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.map { "> \($0)\n" }.joined() + (note.isEmpty ? "" : "\(note)\n") + "\n"
    }
}

struct NoteQuoteSaver {
    private struct InboxRequest: Encodable {
        let version = 1
        let path: String
        let quote: String
        let note: String
        let created_at: Int64
        let url: String
    }

    private let inboxDirectory: URL

    init(inboxDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".note/inbox", directoryHint: .isDirectory)) {
        self.inboxDirectory = inboxDirectory
    }

    func save(_ quote: NoteQuote, url: URL, articles: NoteArticleSaver,
              articleIfMissing: NoteArticle, date: Date = .now) throws {
        let file = try articles.appendQuote(quote.markdownBlock, url: url,
                                            articleIfMissing: articleIfMissing, date: date)
        let request = InboxRequest(
            path: file.absoluteURL.standardizedFileURL.path,
            quote: quote.text,
            note: quote.note,
            created_at: Int64((date.timeIntervalSince1970 * 1_000).rounded(.down)),
            url: url.absoluteString
        )
        let data = try JSONEncoder().encode(request)
        let files = FileManager.default
        if !files.fileExists(atPath: inboxDirectory.path) {
            try files.createDirectory(at: inboxDirectory, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
        }
        let destination = inboxDirectory.appending(path: "\(UUID().uuidString).json", directoryHint: .notDirectory)
        let temporary = destination.appendingPathExtension("tmp")
        do {
            try data.write(to: temporary)
            try files.moveItem(at: temporary, to: destination)
        } catch {
            try? files.removeItem(at: temporary)
            throw error
        }
    }
}
