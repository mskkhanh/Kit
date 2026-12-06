import AppKit
import Foundation
import Testing
@testable import Kylmora

@Suite("Note quotes")
struct NoteQuoteSaverTests {
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "kit-quote-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let url = URL(string: "https://example.com/article#selection")!
    private let article = NoteArticle(title: "Page title", markdown: "Page body")

    @Test("Normalised quotes have the exact Markdown block")
    func quoteBlocks() throws {
        let single = try #require(NoteQuote(text: "\n  Một câu. \t", note: ""))
        #expect(single.text == "Một câu.")
        #expect(single.markdownBlock == "> Một câu.\n\n")

        let multiline = try #require(NoteQuote(text: "  first  \r\n  second \r\n\r\n\r\nlast\n",
                                               note: "one\r\ntwo\nthree"))
        #expect(multiline.text == "first\n  second\n\nlast")
        #expect(multiline.note == "one two three")
        #expect(multiline.markdownBlock == "> first\n>   second\n> \n> last\none two three\n\n")

        let spacedNote = try #require(NoteQuote(text: "first\nlast", note: " one\ntwo "))
        #expect(spacedNote.markdownBlock == "> first\n> last\n one two \n\n")
        #expect(NoteQuote(text: "\r\n  \t", note: "note") == nil)
    }

    @Test("Appending creates the Quotes section and leaves prior entries in order")
    func appendsQuotes() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let articles = NoteArticleSaver(directory: directory.appending(path: "Web"))
        let inbox = directory.appending(path: "inbox")
        let saver = NoteQuoteSaver(inboxDirectory: inbox)
        let file = try articles.save(article: article, url: url)
        let before = try String(contentsOf: file, encoding: .utf8)

        try saver.save(#require(NoteQuote(text: "first", note: "")), url: url,
                       articles: articles, articleIfMissing: article)
        #expect(try String(contentsOf: file, encoding: .utf8) == before + "\n## Quotes\n> first\n\n")

        // Also accept an existing section whose last quote has no final newline.
        let existing = before + "\n## Quotes\n> first"
        try Data(existing.utf8).write(to: file)
        try saver.save(#require(NoteQuote(text: "second\n\nlast", note: "a note")), url: url,
                       articles: articles, articleIfMissing: article)
        #expect(try String(contentsOf: file, encoding: .utf8) == existing + "\n\n> second\n> \n> last\na note\n\n")
    }

    @Test("A page without an article gets a header and an inbox request with the exact fields")
    func writesInboxRequest() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let web = directory.appending(path: "Web")
        let inbox = directory.appending(path: ".note/inbox")
        let articles = NoteArticleSaver(directory: web.appending(path: "."))
        let saver = NoteQuoteSaver(inboxDirectory: inbox)
        let date = Date(timeIntervalSince1970: 1_800_000_000.125)
        let emptyArticle = NoteArticle(title: article.title, markdown: "")
        let quote = try #require(NoteQuote(text: " first  \r\n\r\n\r\nlast ", note: "line one\r\nline two"))

        try saver.save(quote, url: url, articles: articles, articleIfMissing: emptyArticle, date: date)

        let file = try #require(articles.existingFile(for: url))
        let markdown = try String(contentsOf: file, encoding: .utf8)
        let dateLine = try #require(markdown.split(whereSeparator: \.isNewline).dropFirst(2).first)
        #expect(dateLine.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil)
        #expect(markdown == "# Page title\n\n\(url.absoluteString)\n\(dateLine)\n\n\n\n## Quotes\n"
                + "> first\n> \n> last\nline one line two\n\n")

        let files = FileManager.default
        let entries = try files.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
        #expect(entries.count == 1)
        let requestFile = try #require(entries.first)
        #expect(requestFile.pathExtension == "json")
        #expect(UUID(uuidString: requestFile.deletingPathExtension().lastPathComponent) != nil)
        let attributes = try files.attributesOfItem(atPath: inbox.path)
        #expect(attributes[.posixPermissions] as? Int == 0o700)
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: requestFile))
        let request = try #require(object as? [String: Any])
        #expect(Set(request.keys) == ["version", "path", "quote", "note", "created_at", "url"])
        #expect(request["version"] as? Int == 1)
        #expect(request["path"] as? String == web.appending(path: "Page title.md").path)
        #expect(request["quote"] as? String == "first\n\nlast")
        #expect(request["note"] as? String == "line one line two")
        #expect(request["created_at"] as? Int64 == 1_800_000_000_125)
        #expect(request["url"] as? String == url.absoluteString)
    }

    @Test("Re-saving the article keeps the appended quote bytes")
    func preservesQuotesOnResave() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let articles = NoteArticleSaver(directory: directory.appending(path: "Web"))
        let saver = NoteQuoteSaver(inboxDirectory: directory.appending(path: "inbox"))
        let file = try articles.save(article: article, url: url)
        try saver.save(#require(NoteQuote(text: "first\n\nlast", note: "## Quotes")), url: url,
                       articles: articles, articleIfMissing: article)
        try saver.save(#require(NoteQuote(text: "second", note: "")), url: url,
                       articles: articles, articleIfMissing: article)

        let updated = NoteArticle(title: "New title", markdown: "New body")
        #expect(try articles.save(article: updated, url: url) == file)
        let markdown = try String(contentsOf: file, encoding: .utf8)
        #expect(markdown.hasPrefix("# New title\n"))
        #expect(markdown.hasSuffix("New body\n\n## Quotes\n> first\n> \n> last\n## Quotes\n\n> second\n\n"))
    }

    @Test("An article write failure leaves the inbox untouched")
    func stopsAfterArticleError() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let web = directory.appending(path: "Web")
        try Data().write(to: web)
        let inbox = directory.appending(path: "inbox")
        let saver = NoteQuoteSaver(inboxDirectory: inbox)
        let quote = try #require(NoteQuote(text: "Selected", note: ""))

        #expect(throws: (any Error).self) {
            try saver.save(quote, url: url, articles: NoteArticleSaver(directory: web), articleIfMissing: article)
        }
        #expect(!FileManager.default.fileExists(atPath: inbox.path))
    }

    @Test("Cmd+H quotes a page selection and hides in other contexts")
    func quoteShortcutRouting() {
        #expect(NoteQuoteRoute.action(for: "\n selected \t", isShowingPage: true, isEditingNativeText: false)
                == .quote("selected"))
        #expect(NoteQuoteRoute.action(for: nil, isShowingPage: true, isEditingNativeText: false) == .hide)
        #expect(NoteQuoteRoute.action(for: " \n \t", isShowingPage: true, isEditingNativeText: false) == .hide)
        #expect(NoteQuoteRoute.action(for: "selected", isShowingPage: false, isEditingNativeText: false) == .hide)
        #expect(NoteQuoteRoute.action(for: "selected", isShowingPage: true, isEditingNativeText: true) == .hide)
    }

    @Test("The menu keeps both system hide shortcuts and gives quoting its own command")
    @MainActor
    func quoteMenuItems() {
        let app = NSApplication.shared
        let windowsMenu = app.windowsMenu
        defer { app.windowsMenu = windowsMenu }
        let stub = MenuDelegateStub()
        let menu = MainMenu.build(bookmarks: stub, history: stub, tabs: stub, pinnedSites: stub)
        let appMenu = menu.items.first?.submenu
        let hide = appMenu?.item(withTitle: "Hide Kit")
        #expect(hide?.action == #selector(AppDelegate.quoteSelectionOrHide(_:)))
        #expect(hide?.keyEquivalent == "h")
        #expect(hide?.keyEquivalentModifierMask == .command)
        let hideOthers = appMenu?.item(withTitle: "Hide Others")
        #expect(hideOthers?.action == #selector(NSApplication.hideOtherApplications(_:)))
        #expect(hideOthers?.keyEquivalent == "h")
        #expect(hideOthers?.keyEquivalentModifierMask == [.command, .option])
        let quote = menu.item(withTitle: "Edit")?.submenu?.item(withTitle: "Add Quote to Note")
        #expect(quote?.action == #selector(AppDelegate.addQuoteToNote(_:)))
        #expect(quote?.keyEquivalent == "")
    }
}
