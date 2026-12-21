import Foundation
import Testing
@testable import Kylmora

@Suite("Note article images")
struct NoteArticleImagesTests {
    private let remote = "![A chart](<https://cdn.example.com/chart.png?w=1200&amp;q=80>)"

    @Test("Image lines are kept once in a bilingual note and never sent to translate")
    func bilingualKeepsImageOnce() {
        let english = "The browser keeps pictures in the article.\n\n\(remote)\n\nAnother English sentence follows here."
        let plan = BilingualMarkdown(english)
        #expect(!BilingualMarkdown.isTranslatable(remote))
        let output = plan.interleaved(with: ["Trình duyệt giữ ảnh trong bài.", "Một câu tiếng Anh nữa theo sau."])
        #expect(output.components(separatedBy: remote).count == 2)
        #expect(output == """
        The browser keeps pictures in the article.

        Trình duyệt giữ ảnh trong bài.

        \(remote)

        Another English sentence follows here.

        Một câu tiếng Anh nữa theo sau.
        """)
    }

    @Test("Remote image lines are rewritten to a path relative to the note")
    func rewritesToLocalPath() throws {
        let root = URL(filePath: "/tmp/khanh", directoryHint: .isDirectory)
        let image = root.appending(path: "image/abc.png")
        let markdown = "Intro text.\n\n\(remote)\n\n```\n\(remote)\n```"
        let source = try #require(URL(string: "https://cdn.example.com/chart.png?w=1200&q=80"))
        #expect(NoteImageMarkdown.remoteLines(in: markdown).count == 1)

        let atRoot = NoteImageMarkdown.replacements(in: markdown, files: [source: image],
                                                    beside: root.appending(path: "Article.md"))
        #expect(atRoot[remote] == "![A chart](<image/abc.png>)")
        let nested = NoteImageMarkdown.replacements(in: markdown, files: [source: image],
                                                    beside: root.appending(path: "Đọc sau/Article.md"))
        #expect(nested[remote] == "![A chart](<../image/abc.png>)")

        let rewritten = NoteImageMarkdown.replacingLines(in: markdown, with: atRoot)
        #expect(rewritten == "Intro text.\n\n![A chart](<image/abc.png>)\n\n```\n\(remote)\n```")
    }

    @Test("Image files get stable names and an extension from the type or the URL")
    func namesFiles() throws {
        let url = try #require(URL(string: "https://cdn.example.com/a/photo.JPEG"))
        #expect(NoteArticleImages.stem(for: url) == NoteArticleImages.stem(for: url))
        #expect(NoteArticleImages.stem(for: url).count == 16)
        #expect(NoteArticleImages.fileExtension(mimeType: "image/webp", url: url) == "webp")
        #expect(NoteArticleImages.fileExtension(mimeType: nil, url: url) == "jpg")
        #expect(NoteArticleImages.fileExtension(mimeType: "text/html", url: url) == nil)
    }

    @Test("The image folder is not offered as a note folder")
    func hidesImageFolder() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appending(path: "kit-images-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: directory) }
        for folder in ["image/nested", "Đọc sau/image"] {
            try files.createDirectory(at: directory.appending(path: folder), withIntermediateDirectories: true)
        }
        #expect(Set(NoteFolder.available(in: directory).map(\.path)) == ["Đọc sau", "Đọc sau/image"])
    }
}
