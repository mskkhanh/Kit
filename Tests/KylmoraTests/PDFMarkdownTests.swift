import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import Kylmora

@Suite("PDF Markdown", .serialized)
struct PDFMarkdownTests {
    private let url = URL(string: "https://example.com/field-notes.pdf")!

    @Test("Hard wraps and split words rejoin across lines")
    func rejoinsParagraphs() throws {
        let data = makePDF([[
            "A hard-wrapped paragraph",
            "continues on the next line.",
            "",
            "Another exam-",
            "ple shows hyphen joining.",
            "",
            "THESE WORDS STAY",
            "with the paragraph."
        ]])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.markdown == """
            A hard-wrapped paragraph continues on the next line.

            Another example shows hyphen joining.

            THESE WORDS STAY with the paragraph.

            """)
    }

    @Test("A word split across pages is rejoined")
    func rejoinsAcrossPages() throws {
        let data = makePositionedPDF([
            [("The experiment measured inter-", 700), ("1", 32)],
            [("actions in the sample.", 700), ("2", 32)]
        ])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.markdown == "The experiment measured interactions in the sample.\n")
    }

    @Test("Page numbers and running lines on half the pages are removed")
    func removesRunningMatter() throws {
        let data = makePositionedPDF([
            [("Archive 1", 770), ("Working papers", 754), ("First page.", 700), ("Internal copy 1", 48), ("1", 32)],
            [("Archive 2", 770), ("Working papers", 754), ("Second page.", 700), ("Internal copy 2", 48), ("2", 32)],
            [("Preface", 770), ("Archive 2026", 700), ("Third page.", 650), ("3", 32)],
            [("Conclusion", 770), ("Fourth page.", 700), ("4", 32)]
        ])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.markdown == "First page.\n\nSecond page.\n\nPreface\n\nArchive 2026\n\nThird page.\n\nConclusion\n\nFourth page.\n")
    }

    @Test("Two-page PDFs keep repeated running text and drop standalone page numbers")
    func keepsRepeatedTextOnShortPDFs() throws {
        let data = makePositionedPDF([
            [("Archive", 770), ("First page.", 700), ("1", 32)],
            [("Archive", 770), ("Second page.", 700), ("2", 32)]
        ])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.markdown == "Archive\n\nFirst page.\n\nArchive\n\nSecond page.\n")
    }

    @Test("Number lines survive in the body and are dropped in the margins")
    func keepsBodyNumbers() throws {
        let data = makePositionedPDF([[
            ("17", 770), ("Page 18", 754), ("01/25", 738),
            ("Worksheet", 700),
            ("1", 650), ("Page 2", 600), ("3 / 4", 550), ("- 5 -", 500),
            ("6 / 20", 48), ("- 7 -", 32)
        ]])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.markdown == "01/25\n\nWorksheet\n\n1\n\nPage 2\n\n3 / 4\n\n- 5 -\n")
    }

    @Test("Aligned folios in wider margins require a run of consecutive page numbers")
    func removesAlignedFolios() throws {
        let data = makePositionedPDF([
            [("First page.", 700), ("11", 77), ("1", 100)],
            [("Second page.", 700), ("12", 77), ("2", 100)],
            [("Third page.", 700), ("13", 77), ("3", 100)],
            [("Fourth page.", 700), ("7", 77)]
        ])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.markdown == "First page.\n\n1\n\nSecond page.\n\n2\n\nThird page.\n\n3\n\nFourth page.\n\n7\n")
    }

    @Test("Repeated lines at the start and end of body text survive")
    func keepsRepeatedBodyText() throws {
        let data = makePDF([
            ["Trial notes", "", "First page.", "", "Keep this."],
            ["Trial notes", "", "Second page.", "", "Keep this."],
            ["Trial notes", "", "Third page.", "", "Keep this."]
        ])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.markdown == "Trial notes\n\nFirst page.\n\nKeep this.\n\nTrial notes\n\nSecond page.\n\nKeep this.\n\nTrial notes\n\nThird page.\n\nKeep this.\n")
    }

    @Test("Bullet markers produce a Markdown list, including wrapped items")
    func formatsLists() throws {
        let data = makePDF([[
            "Items in the study:",
            "",
            "• First item continues",
            "on the next line.",
            "- Second item",
            "– Third item",
            "* Fourth item",
            "1. Ordered item",
            "a) Lettered item"
        ]])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.markdown == """
            Items in the study:

            - First item continues on the next line.
            - Second item
            - Third item
            - Fourth item
            1. Ordered item
            - Lettered item

            """)
    }

    @Test("Separated numbered items remain a list")
    func keepsLooseOrderedList() throws {
        let data = makePDF([["Choose one:", "", "1. First item", "", "2. Second item", "", "Both work."]])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.markdown == "Choose one:\n\n1. First item\n\n2. Second item\n\nBoth work.\n")
    }

    @Test("Standalone uppercase and numbered headings are available as document titles")
    func formatsHeadings() throws {
        let data = makePDF([[
            "Opening remarks.",
            "",
            "INTRODUCTION",
            "",
            "Here is the first paragraph.",
            "",
            "1. Methods",
            "",
            "The samples were taken in July.",
            "",
            "2.3 Results",
            "",
            "THE MEASUREMENTS WERE REPEATED."
        ]])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.title == "INTRODUCTION")
        #expect(article.markdown == """
            Opening remarks.

            ## INTRODUCTION

            Here is the first paragraph.

            ## 1. Methods

            The samples were taken in July.

            ## 2.3 Results

            THE MEASUREMENTS WERE REPEATED.

            """)
    }

    @Test("Bookmarks match destination text and set heading levels through level four")
    func formatsOutlineHeadings() throws {
        let source = try #require(PDFDocument(data: makePDF([
            ["Study One", "Opening remarks.", "", "MIDDLE SECTION", "", "Middle Section", "In depth", "Deeper Still",
             "", "VISUAL GUESS", "", "Page-specific heading"],
            ["Page-specific heading", "Detail."]
        ])))
        let first = try #require(source.page(at: 0))
        let second = try #require(source.page(at: 1))
        let document = PDFDocument()
        document.insert(first, at: 0)
        document.insert(second, at: 1)
        let root = PDFOutline()
        func addBookmark(_ label: String, to parent: PDFOutline, on page: PDFPage) -> PDFOutline {
            let bookmark = PDFOutline()
            bookmark.label = label
            bookmark.destination = PDFDestination(page: page, at: .zero)
            parent.insertChild(bookmark, at: parent.numberOfChildren)
            return bookmark
        }
        let study = addBookmark("  study   ONE ", to: root, on: first)
        let middle = addBookmark("Middle Section", to: study, on: first)
        let inner = addBookmark("In depth", to: middle, on: first)
        _ = addBookmark("Deeper Still", to: inner, on: first)
        _ = addBookmark("Page-specific heading", to: root, on: second)
        document.outlineRoot = root
        let data = try #require(document.dataRepresentation())
        try #require(PDFDocument(data: data)?.outlineRoot?.numberOfChildren == 2)
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.title == "Study One")
        #expect(article.markdown == """
            ## Study One

            Opening remarks.

            MIDDLE SECTION

            ### Middle Section

            #### In depth

            #### Deeper Still

            VISUAL GUESS

            Page-specific heading

            ## Page-specific heading

            Detail.

            """)
    }

    @Test("Meaningful PDF metadata takes precedence over a heading")
    func prefersMetadata() throws {
        let data = makePDF([["INTRODUCTION", "", "A paragraph."]], title: "  Field observations  ")
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.title == "Field observations")
    }

    @Test("Missing and placeholder metadata fall back to the first short line",
          arguments: [nil as String?, "", "Untitled", "report.DOC", "Microsoft Word - report"])
    func usesFirstLine(metadata: String?) throws {
        let data = makePDF([["Field observations", "continue here."]], title: metadata)
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.title == "Field observations")
    }

    @Test("A first line over 120 characters falls back to the URL filename")
    func usesFilename() throws {
        let data = makePDF([[String(repeating: "i", count: 121), "Another line."]])
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url))
        #expect(article.title == "field-notes")
    }

    @Test("A PDF without a text layer yields no article")
    func noText() throws {
        let data = makePDF([[]])
        #expect(try PDFMarkdown.article(from: data, sourceURL: url) == nil)
    }

    @Test("An image-only PDF yields no article")
    func scanned() throws {
        let bitmap = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        bitmap.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let image = try #require(bitmap.makeImage())
        let data = makePositionedPDF([[]], image: image)
        #expect(try PDFMarkdown.article(from: data, sourceURL: url) == nil)
    }

    @Test("Malformed PDFs report an unreadable error")
    func unreadable() {
        #expect(throws: PDFMarkdown.ReadError.unreadable) {
            try PDFMarkdown.article(from: Data(), sourceURL: url)
        }
    }

    @Test("Password-protected PDFs require the correct password")
    func locked() throws {
        let password = "test-password"
        let document = try #require(PDFDocument(data: makePDF([["Protected content."]])))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("locked.pdf")
        try #require(document.write(to: file, withOptions: [
            .userPasswordOption: password,
            .ownerPasswordOption: "test-owner-password"
        ]))
        let data = try Data(contentsOf: file)
        #expect(throws: PDFMarkdown.ReadError.locked) {
            try PDFMarkdown.article(from: data, sourceURL: url)
        }
        #expect(throws: PDFMarkdown.ReadError.locked) {
            try PDFMarkdown.article(from: data, sourceURL: url, password: "wrong")
        }
        let article = try #require(try PDFMarkdown.article(from: data, sourceURL: url, password: password))
        #expect(article.markdown == "Protected content.\n")
    }

    @Test("File PDFs use the PDF path while local HTML is still excluded")
    func filePDFRoute() {
        let file = URL(fileURLWithPath: "/example/paper.PDF")
        let html = URL(fileURLWithPath: "/example/paper.html")
        #expect(NotePDFSource.accepts(file, mimeType: nil))
        #expect(NotePDFSource.accepts(file, mimeType: "application/pdf"))
        #expect(!ArticleMarkdownScript.isWebPage(file))
        #expect(!NotePDFSource.accepts(html, mimeType: "text/html"))
        #expect(!ArticleMarkdownScript.isWebPage(html))
    }

    @Test("PDF response MIME types take precedence over the extension")
    func responsePDFRoute() {
        let download = URL(string: "https://example.com/download?id=2")!
        #expect(NotePDFSource.accepts(download, mimeType: "application/pdf"))
        #expect(NotePDFSource.accepts(download, mimeType: "Application/X-PDF"))
        #expect(!NotePDFSource.accepts(download, mimeType: nil))
        #expect(!NotePDFSource.accepts(url, mimeType: "text/html"))
        #expect(NotePDFSource.accepts(url, mimeType: nil))
    }

    @Test("The translation cutoff allows exactly 15,000 words")
    func translationLimit() {
        let markdown = String(repeating: "word ", count: 15_000)
        #expect(!NotePDFSource.exceedsTranslationLimit(markdown))
        #expect(NotePDFSource.exceedsTranslationLimit(markdown + "word"))
    }

    private func makePDF(_ pages: [[String]], title: String? = nil) -> Data {
        let positionedPages = pages.map { page in
            page.enumerated().map { index, text in (text, CGFloat(700 - index * 16)) }
        }
        return makePositionedPDF(positionedPages, title: title)
    }

    private func makePositionedPDF(
        _ pages: [[(String, CGFloat)]], title: String? = nil, image: CGImage? = nil
    ) -> Data {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data)!
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        var attributes: [String: String] = [:]
        attributes[kCGPDFContextTitle as String] = title
        let context = CGContext(consumer: consumer, mediaBox: &bounds, attributes as CFDictionary)!
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)

        for page in pages {
            context.beginPDFPage(nil)
            let imageBounds = CGRect(x: 48, y: 690, width: 50, height: 50)
            if let image { context.draw(image, in: imageBounds) }
            else if page.isEmpty { context.fill(imageBounds) }
            for (text, y) in page where !text.isEmpty {
                let line = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                context.textPosition = CGPoint(x: 48, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(line), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
