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

    @Test("Saving the same URL replaces article data and preserves the exact Quotes section")
    func replacesArticle() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let saver = NoteArticleSaver(directory: directory)
        let oldURL = URL(string: "\(url.absoluteString)#old")!
        let newURL = URL(string: "\(url.absoluteString)#new")!
        let file = try saver.save(article: NoteArticle(title: "Old", markdown: "Old body"), url: oldURL)
        let quotes = "## Quotes\r\n\r\n> Giữ nguyên.  \r\n\r\nExtra line"
        try Data("# Old\r\n\r\n\(oldURL.absoluteString)\r\n2001-01-01\r\n\r\nOld body\r\n\r\n\(quotes)".utf8)
            .write(to: file)
        #expect(saver.existingFile(for: url) == file)

        let article = NoteArticle(title: "New\nTitle", markdown: "## Heading\n\nNew body")
        let date = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 6)))
        #expect(try saver.save(article: article, url: newURL, date: date) == file)
        let expected = "# New Title\n\n\(newURL.absoluteString)\n2026-12-06\n\n## Heading\n\nNew body\n\n\(quotes)"
        #expect(try Data(contentsOf: file) == Data(expected.utf8))
        #expect(saver.existingFile(for: oldURL) == file)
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
