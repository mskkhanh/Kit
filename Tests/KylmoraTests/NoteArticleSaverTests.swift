import AppKit
import Foundation
import Testing
@testable import Kylmora

@Suite("Note article files")
struct NoteArticleSaverTests {
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "kit-note-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let url = URL(string: "https://example.com/article")!

    @Test("Folder destinations include nested folders and filter Vietnamese paths as typed")
    func findsNoteFolders() throws {
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        for folder in ["Source", "Tiếng Việt/Ý tưởng", "Another/Ý tưởng", ".Private"] {
            try files.createDirectory(at: directory.appending(path: folder), withIntermediateDirectories: true)
        }
        try files.createSymbolicLink(
            at: directory.appending(path: "Alias"), withDestinationURL: directory.appending(path: "Tiếng Việt")
        )
        try Data("A note".utf8).write(to: directory.appending(path: "Article.md"))

        let folders = NoteFolder.available(in: directory)
        #expect(folders.first?.path == "Source")
        #expect(Set(folders.map(\.path)) == ["Source", "Tiếng Việt", "Tiếng Việt/Ý tưởng", "Another", "Another/Ý tưởng"])
        #expect(NoteFolder.matching("tieng tuong", in: folders).map(\.path) == ["Tiếng Việt/Ý tưởng"])
        #expect(NoteFolder.matching("unknown", in: folders).isEmpty)
    }

    @Test("The folder sheet filters without leaving the search field and Return chooses the highlighted row")
    @MainActor
    func chooseFolderWithKeyboard() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 360),
                              styleMask: .titled, backing: .buffered, defer: false)
        let folders = ["Source", "Tiếng Việt/A", "Tiếng Việt/B"].map {
            NoteFolder(url: directory.appending(path: $0), path: $0)
        }
        let picker = NoteFolderPicker(folders: folders)
        let choice = Task { await picker.choose(in: window) }
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
            window.orderOut(nil)
        }
        for _ in 0..<50 where window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(10)) }
        let sheet = try #require(window.attachedSheet)
        let content = try #require(sheet.contentView)
        let search = try #require(UITestSupport.textFields(in: content).first {
            $0.accessibilityLabel() == "Search note folders"
        })
        search.stringValue = "tieng viet"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
        let editor = NSTextView()
        #expect(picker.control(search, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        #expect(picker.control(search, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(await choice.value == folders[2])
    }

    @Test("A new folder goes directly in the root, and a name it already has gives that folder back")
    func createsFolderInRoot() throws {
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        try files.createDirectory(at: directory.appending(path: "Source/Deep"), withIntermediateDirectories: true)
        try Data("A note".utf8).write(to: directory.appending(path: "Taken"))

        #expect(try NoteFolder.create(named: "  Ý tưởng mới ", in: directory).path == "Ý tưởng mới")
        #expect(NoteFolder.available(in: directory).map(\.path).contains("Ý tưởng mới"))
        #expect(try NoteFolder.create(named: "Source", in: directory).path == "Source")
        for name in ["", " ", ".hidden", "..", "Source/Inside", "a:b", "image", "Image", "Taken"] {
            #expect(throws: NoteFolder.NameError.self) { try NoteFolder.create(named: name, in: directory) }
        }
        #expect(Set(NoteFolder.available(in: directory).map(\.path)) == ["Source", "Source/Deep", "Ý tưởng mới"])
    }

    @Test("The folder sheet's button makes a folder in the root and selects it for saving")
    @MainActor
    func createFolderFromSheet() async throws {
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        for folder in ["Source/Deep", "Another"] {
            try files.createDirectory(at: directory.appending(path: folder), withIntermediateDirectories: true)
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 360),
                              styleMask: .titled, backing: .buffered, defer: false)
        let picker = NoteFolderPicker(folders: NoteFolder.available(in: directory), root: directory)
        let choice = Task { await picker.choose(in: window) }
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
            window.orderOut(nil)
        }
        for _ in 0..<50 where window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(10)) }
        let sheet = try #require(window.attachedSheet)
        let content = try #require(sheet.contentView)
        content.layoutSubtreeIfNeeded()
        func snapshot(_ name: String) throws {
            guard let folder = ProcessInfo.processInfo.environment["KIT_SNAPSHOTS"] else { return }
            content.layoutSubtreeIfNeeded()
            let image = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: image)
            try image.representation(using: .png, properties: [:])?
                .write(to: URL(filePath: folder).appending(path: "\(name).png"))
        }
        func newFolderButton(in view: NSView) -> IconButton? {
            if let button = view as? IconButton, button.accessibilityLabel() == "New folder",
               !button.isHiddenOrHasHiddenAncestor { return button }
            return view.subviews.lazy.compactMap { newFolderButton(in: $0) }.first
        }
        // performClick stops the main run loop, which ends a test process that has no running NSApplication.
        func press(_ button: IconButton) { button.sendAction(button.action, to: button.target) }
        let search = try #require(UITestSupport.textFields(in: content).first {
            $0.accessibilityLabel() == "Search note folders"
        })
        let editor = NSTextView()
        let changed = Notification(name: NSControl.textDidChangeNotification, object: search)
        try snapshot("list")

        // Escape in the name goes back to the list, not out of the sheet.
        try press(#require(newFolderButton(in: content)))
        #expect(search.accessibilityLabel() == "New folder name")
        try snapshot("naming")
        #expect(picker.control(search, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(search.accessibilityLabel() == "Search note folders")
        #expect(window.attachedSheet != nil)

        // A search without a match becomes the name.
        search.stringValue = "Mới"
        picker.controlTextDidChange(changed)
        try snapshot("empty")
        try press(#require(newFolderButton(in: content)))
        #expect(search.stringValue == "Mới")
        #expect(picker.control(search, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(files.fileExists(atPath: directory.appending(path: "Mới").path))
        try snapshot("created")
        #expect(window.attachedSheet != nil)
        #expect(picker.control(search, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(await choice.value?.path == "Mới")
    }

    @Test("Original and translated notes stay in the selected existing folder")
    func savesInSelectedFolder() throws {
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        let destination = directory.appending(path: "Research", directoryHint: .isDirectory)
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        let saver = NoteArticleSaver(directory: destination, within: directory)
        let file = try saver.save(article: NoteArticle(title: "Article", markdown: "Original"), url: url)
        #expect(file.deletingLastPathComponent() == destination)
        let translated = try saver.save(article: NoteArticle(title: "Article", markdown: "Vietnamese"), url: url)
        #expect(translated == file)
        #expect(try String(contentsOf: translated, encoding: .utf8).contains("Vietnamese"))

        try files.removeItem(at: destination)
        #expect(throws: CocoaError.self) {
            try saver.save(article: NoteArticle(title: "Article", markdown: "Original"), url: url)
        }
        #expect(!files.fileExists(atPath: destination.path))
    }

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
