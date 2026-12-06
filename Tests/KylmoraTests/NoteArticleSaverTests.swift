import Foundation
import Testing
@testable import Kylmora

@Suite("Note article files")
struct NoteArticleSaverTests {
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "kit-note-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let url = URL(string: "https://example.com/article")!

    @Test("Note filenames remove unsafe characters and preserve NFC Vietnamese titles")
    func safeNames() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let saver = NoteArticleSaver(directory: directory.appending(path: "Web"))
        let decomposed = "Tiếng Việt".decomposedStringWithCanonicalMapping
        let article = NoteArticle(title: "  \(decomposed) / : \\ ? * \" < > | \u{0007} Bài viết  ", markdown: "Article")
        let file = try saver.save(article: article, url: url)
        #expect(file.lastPathComponent == "Tiếng Việt Bài viết.md")
        let safe = NoteArticleSaver.safeTitle(article.title, fallback: "example.com")
        #expect(Array(safe.utf8) == Array("Tiếng Việt Bài viết".utf8))
        #expect(NoteArticleSaver.safeTitle(String(repeating: "a", count: 150), fallback: "example.com").count == 100)

        let untitled = NoteArticle(title: " / : \\ ? * \" < > | ", markdown: "Another article")
        let fallback = try saver.save(article: untitled, url: url.appending(path: "untitled"))
        #expect(fallback.lastPathComponent == "example.com.md")
    }

    @Test("Saving the same URL replaces article data and preserves the exact quote prefix")
    func replacesArticle() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let saver = NoteArticleSaver(directory: directory)
        let oldURL = URL(string: "\(url.absoluteString)(draft)#old")!
        let newURL = URL(string: "\(url.absoluteString)(draft)#new")!
        let file = try saver.save(article: NoteArticle(title: "Old", markdown: "Old body"), url: oldURL)
        let quotes = "> Giữ nguyên.  \r\n> \r\n> Quote\r\n# A note with spaces  \r\n\r\n"
        let original = try String(contentsOf: file, encoding: .utf8)
        try Data((quotes + original).utf8).write(to: file)

        let article = NoteArticle(title: "New\nTitle", markdown: "## Heading\n\nNew body")
        #expect(try saver.save(article: article, url: newURL) == file)
        let expected = quotes + "# New Title\n\n[link](\(url.absoluteString)\\(draft\\)#new)\n\n## Heading\n\nNew body\n"
        #expect(try Data(contentsOf: file) == Data(expected.utf8))
        #expect(saver.existingFile(for: oldURL) == file)
    }

    @Test("Rewriting the legacy format moves its quote blocks above the article", arguments: [true, false])
    func migratesLegacyNote(savingArticle: Bool) throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let oldURL = URL(string: "\(url.absoluteString)#old")!
        let file = directory.appending(path: "Old.md")
        let body = "Old body\n\n## Quotes\n\nAn article section about quotes."
        let older = "> Older quote\n> \n> Continued\n## Quotes\n\n"
        let newer = "> Newer quote\n A note with spaces  \n\n"
        let legacy = "# Old\n\n\(oldURL.absoluteString)\n2026-12-06\n\n\(body)\n\n## Quotes\n\(older)\(newer.dropLast(2))"
        try Data(legacy.utf8).write(to: file)
        let saver = NoteArticleSaver(directory: directory)
        #expect(saver.existingFile(for: url) == file)

        if savingArticle {
            let article = NoteArticle(title: "New", markdown: "New body")
            #expect(try saver.save(article: article, url: url) == file)
            #expect(try String(contentsOf: file, encoding: .utf8)
                    == newer + older + "# New\n\n[link](\(url.absoluteString))\n\nNew body\n")
        } else {
            let newest = "> Newest quote\n\n"
            #expect(try saver.prependQuote(newest, url: url, titleIfMissing: "New") == file)
            #expect(try String(contentsOf: file, encoding: .utf8)
                    == newest + newer + older + "# Old\n\n[link](\(oldURL.absoluteString))\n\n\(body)\n")
        }
        #expect(saver.existingFile(for: url) == file)
    }

    @Test("Different source URLs with the same title get numbered files")
    func titleCollisions() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let saver = NoteArticleSaver(directory: directory)
        let article = NoteArticle(title: "Same title", markdown: "First body")
        let first = try saver.save(article: article, url: url)
        let firstContents = try Data(contentsOf: first)
        let secondURL = url.appending(queryItems: [URLQueryItem(name: "id", value: "2")])
        let second = try saver.save(article: article, url: secondURL)
        let third = try saver.save(article: article, url: url.appending(path: "different"))

        #expect(first.lastPathComponent == "Same title.md")
        #expect(second.lastPathComponent == "Same title 2.md")
        #expect(third.lastPathComponent == "Same title 3.md")
        #expect(saver.existingFile(for: secondURL) == second)
        #expect(try Data(contentsOf: first) == firstContents)
    }
}
