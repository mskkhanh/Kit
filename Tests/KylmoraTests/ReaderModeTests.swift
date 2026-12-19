import AppKit
import Foundation
import Testing
import WebKit
@testable import Kylmora

private final class TestBox<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

@Suite("Reader Mode & Reading List (F-21)")
@MainActor
struct ReaderModeTests {

    @Test("ReadingListStore adds, retrieves, and checks containment")
    func testReadingListStoreAddAndRetrieve() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("reading-list-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = ReadingListStore(fileURL: tempURL)
        #expect(store.items.isEmpty)
        #expect(store.unreadCount == 0)

        let testURL = URL(string: "https://example.com/article1")!
        _ = store.add(url: testURL, title: "Article One", previewText: "Snippet of article...")

        #expect(store.items.count == 1)
        #expect(store.contains(url: testURL))
        #expect(store.unreadCount == 1)
        #expect(store.items.first?.title == "Article One")
        #expect(store.items.first?.previewText == "Snippet of article...")
        #expect(store.items.first?.isRead == false)

        // Updating same URL updates title and preview without duplicating
        let updated = store.add(url: testURL, title: "Article One Updated", previewText: "New snippet")
        #expect(store.items.count == 1)
        #expect(updated.title == "Article One Updated")
        #expect(updated.previewText == "New snippet")
    }

    @Test("ReadingListStore toggles read status and filters unread articles")
    func testReadingListStoreToggleReadAndFilter() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("reading-list-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = ReadingListStore(fileURL: tempURL)
        let item1 = store.add(url: URL(string: "https://example.com/1")!, title: "One")
        let item2 = store.add(url: URL(string: "https://example.com/2")!, title: "Two")

        #expect(store.unreadCount == 2)
        #expect(store.unreadItems.count == 2)

        store.toggleRead(id: item1.id)
        #expect(store.unreadCount == 1)
        #expect(store.unreadItems.first?.id == item2.id)

        store.markAllRead()
        #expect(store.unreadCount == 0)
        #expect(store.unreadItems.isEmpty)
    }

    @Test("ReadingListStore removes item and clears all")
    func testReadingListStoreRemoveAndClear() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("reading-list-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = ReadingListStore(fileURL: tempURL)
        let item1 = store.add(url: URL(string: "https://example.com/1")!, title: "One")
        let item2 = store.add(url: URL(string: "https://example.com/2")!, title: "Two")

        store.remove(id: item1.id)
        #expect(store.items.count == 1)
        #expect(store.items.first?.id == item2.id)

        store.clearAll()
        #expect(store.items.isEmpty)
    }

    @Test("ReadingListStore persists items to disk and loads them across instances")
    func testReadingListStorePersistence() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("reading-list-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store1 = ReadingListStore(fileURL: tempURL)
        store1.add(url: URL(string: "https://apple.com/news")!, title: "Apple News", previewText: "Cupertino updates")

        let store2 = ReadingListStore(fileURL: tempURL)
        #expect(store2.items.count == 1)
        #expect(store2.items.first?.title == "Apple News")
        #expect(store2.items.first?.previewText == "Cupertino updates")
    }

    @Test("ReaderScript uses a black canvas and includes its reading controls")
    func testReaderScriptGeneration() {
        let toggleOnScript = ReaderScript.toggleScript(force: true)
        #expect(toggleOnScript.contains("kylmora-hud"))
        #expect(toggleOnScript.contains("kylmora-article"))
        #expect(toggleOnScript.contains("kylmoraReader"))
        #expect(toggleOnScript.contains("background: #000 !important"))
        #expect(!toggleOnScript.contains("btn-theme-toggle"))
        #expect(toggleOnScript.contains("var force = true;"))

        let toggleOffScript = ReaderScript.toggleScript(force: false)
        #expect(toggleOffScript.contains("window.__kylmoraOriginalContent"))
        #expect(toggleOffScript.contains("var force = false;"))
    }


    @Test("ReaderModeController registers WKScriptMessageHandler endpoints")
    func testReaderModeControllerRegistration() {
        let controller = ReaderModeController()
        let ucc = WKUserContentController()

        controller.attach(ucc)
        #expect(ReaderModeController.readerHandlerName == "kylmoraReader")
    }

    @Test("CommandCatalog and ShortcutManager include Reader Mode commands")
    func testCommandCatalogAndShortcuts() {
        let commands = CommandCatalog.all

        #expect(commands.contains { $0.id == "reader-mode" })
        #expect(commands.contains { $0.id == "always-use-reader-on-domain" })
        #expect(commands.contains { $0.id == "add-to-reading-list" })
        #expect(commands.contains { $0.id == "show-reading-list" })

        let sm = ShortcutManager()
        #expect(sm.definition(for: "toggle-reader-mode") != nil)
        #expect(sm.definition(for: "add-to-reading-list") != nil)
        #expect(sm.definition(for: "show-reading-list") != nil)
    }

    private static let xArticleParagraph = "Today we are excited to announce a new way to write and share long-form content with the people who follow you here."

    private func readerOutput(_ html: String, title: String, url: String) async throws -> (title: String, body: String, meta: String) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        webView.loadSimulatedRequest(URLRequest(url: URL(string: url)!), responseHTML: """
        <!doctype html><meta charset="utf-8"><title>\(title)</title>
        <meta property="og:site_name" content="X (formerly Twitter)">
        <body id="reader-fixture">\(html)</body>
        """)
        for _ in 0..<100 {
            let ready = try? await webView.evaluateJavaScript(
                "document.readyState === 'complete' && document.body.id === 'reader-fixture'"
            ) as? Bool
            if ready == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        _ = try? await webView.callAsyncJavaScript(
            ReaderScript.toggleScript(), arguments: [:], in: nil, contentWorld: .defaultClient
        )
        let result = try await webView.evaluateJavaScript("""
        JSON.stringify({
          title: document.querySelector('.kylmora-article h1').textContent,
          body: document.querySelector('.kylmora-body').textContent.replace(/\\s+/g, ' ').trim(),
          meta: (document.querySelector('.kylmora-meta') || {}).textContent || ''
        })
        """) as? String
        let json = try #require(result?.data(using: .utf8))
        let values = try #require(try JSONSerialization.jsonObject(with: json) as? [String: String])
        return (values["title"] ?? "", values["body"] ?? "", values["meta"] ?? "")
    }

    @Test("Reader keeps only an X article's title and body")
    func readerCleansXArticle() async throws {
        let paragraph = Self.xArticleParagraph
        let output = try await readerOutput("""
        <main><article>
          <div><a href="/Write"><span>Write</span></a><a href="/Write"><span>@Write</span></a></div>
          <div>
            <a data-article-part="cover" href="/Write/article/1/media/2"><img alt="Article cover image" src="https://pbs.twimg.com/media/cover.jpg"></a>
            <h1 data-article-part="title">Introducing Articles on X</h1>
            <div data-article-part="byline"><span>1 min read</span></div>
            <div data-article-part="body"><style>.x{}</style><div><div data-article-body-html="">
              <p><span>\(paragraph)</span></p>
              <p><b>Composing an Article</b></p>
              <p><span>Use </span><b>bold</b><span>,</span><i>italic</i><span> and 2 lists.</span></p>
            </div></div></div>
          </div>
          <section><a href="/Write"><span>Write</span></a><div>Building a home for writers.</div><div><a href="/Write/articles">More Articles</a></div><div>Join 54.1K followers</div></section>
          <div><span><a href="/Write/status/1">6:36 AM · Mar 8, 2024</a></span><a href="/Write/status/1"><div>18K</div><div>Views</div></a></div>
          <div role="group"><div data-engagement-action="reply"><button>550</button></div></div>
        </article></main>
        """, title: "Write on X: \"Introducing Articles on X\" / X", url: "https://x.com/Write/status/1")

        #expect(output.title == "Introducing Articles on X")
        #expect(output.body == "\(paragraph) Composing an Article Use bold,italic and 2 lists.")
        #expect(output.meta.isEmpty)
    }

    @Test("Reader strips social chrome when an X article has no article markers")
    func readerCleansUnmarkedXArticle() async throws {
        let paragraph = Self.xArticleParagraph
        let output = try await readerOutput("""
        <main><article>
          <div><a href="/jane"><span>Jane Doe</span></a><span><a href="/jane">@jane</a></span></div>
          <div><span>The real headline</span></div>
          <div><span>4 min read</span></div>
          <div><span>18K</span></div>
          <p>\(paragraph) It mentions <a href="/jane">@jane</a> and 12 things.</p>
          <p>\(paragraph)</p>
          <div><a href="/jane/status/1"><time>3:04 PM · Nov 2, 2026</time></a><span>·</span><span>18.3K</span><span>Views</span></div>
          <div><a href="/jane/status/1/quotes">View quotes</a></div>
        </article></main>
        """, title: "Jane Doe on X: \"The real headline\" / X", url: "https://x.com/jane/status/1")

        #expect(output.title == "The real headline")
        #expect(output.body == "\(paragraph) It mentions @jane and 12 things. \(paragraph)")
        #expect(output.meta.isEmpty)
    }

    @Test("Reader no longer shows a reading time")
    func readerHasNoReadingTime() {
        #expect(!ReaderScript.toggleScript().contains("min read</span>"))
    }
}
