import Foundation
import Testing
import WebKit
@testable import Kylmora

@Suite("WebKit article Markdown")
@MainActor
struct ArticleMarkdownScriptTests {
    private let articleText = """
    This article explains how the browser chooses the main text of a page. It has enough readable prose to pass the minimum length and illustrates how the saved file preserves formatting for later use.
    """

    @Test("WebKit extracts formatted article Markdown and leaves the DOM unchanged")
    func extractsArticle() async throws {
        let webView = try await load("""
        <header><h1>Site name</h1></header><nav>Navigation text</nav><aside>Sidebar text</aside>
        <article>
          <header><h1>Article title</h1><span rel="author">Ada</span></header>
          <h2>Section</h2><p>\(articleText)</p>
          <p>Read    <strong>bold</strong> and <em>italic</em> with <code>code</code>.<br>
            Follow <a href="../reference">this link</a>.</p>
          <ul><li>Parent<ul><li>Child</li></ul></li><li>Sibling</li></ul>
          <ol start="3"><li>Third</li><li>Fourth</li></ol>
          <blockquote><p>Quoted text</p><p>More quoted text</p></blockquote>
          <pre><code>one
            two</code></pre>
          <p hidden>Hidden content</p><p aria-hidden="true">Aria content</p>
          <div class="comments">Comment content</div><div class="ad">Ad content</div>
          <div class="related-posts">Related content</div><div class="share-buttons">Share content</div>
          <img alt="Image caption">
        </article><footer>Footer text</footer>
        """)
        let before = try await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String
        let article = try #require(await ArticleMarkdownScript.extract(in: webView))
        #expect(article.title == "Article title")
        #expect(article.byline == "Ada")
        #expect(article.markdown == """
        ## Section

        \(articleText)

        Read **bold** and *italic* with `code`.
        Follow [this link](https://example.com/reference).

        - Parent
          - Child
        - Sibling

        3. Third
        4. Fourth

        > Quoted text
        >
        > More quoted text

        ```
        one
            two
        ```
        """)
        #expect(try await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String == before)
    }

    @Test("WebKit takes the first Facebook post's message only", arguments: [
        ("https://www.facebook.com/person/posts/123", "data-ad-preview"),
        ("https://m.facebook.com/permalink.php?story_fbid=123", "data-ad-comet-preview"),
        ("https://facebook.com/photo.php?fbid=123", "data-ad-preview"),
    ])
    func extractsFacebookPost(url: String, attribute: String) async throws {
        let expected = articleText + " This is the main post."
        let webView = try await load("""
        <div role="article">Other article</div>
        <div role="main">
          <div role="article">
            <div \(attribute)="message">\(expected)</div>
            <div>Like and comment</div>
          </div>
          <div role="article"><div \(attribute)="message">Another post</div></div>
        </div>
        """, url: URL(string: url)!)
        let article = try #require(await ArticleMarkdownScript.extract(in: webView))
        #expect(article.markdown == expected)
    }

    @Test("WebKit rejects short articles even when surrounding content is long")
    func rejectsShortArticle() async throws {
        let webView = try await load("""
        <nav>\(articleText) Navigation</nav>
        <article><p>Too short.</p><p hidden>\(articleText) Hidden</p></article>
        <footer>\(articleText) Footer</footer>
        """)
        #expect(await ArticleMarkdownScript.extract(in: webView) == nil)
    }

    private func load(_ html: String, url: URL = URL(string: "https://example.com/news/article")!) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: config)
        webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
        <!doctype html><meta charset="utf-8"><body id="article-fixture">\(html)</body>
        """)
        for _ in 0..<100 {
            let ready = try? await webView.evaluateJavaScript(
                "document.readyState === 'complete' && document.body.id === 'article-fixture'"
            ) as? Bool
            if ready == true { return webView }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("The article fixture did not finish loading")
        return webView
    }
}
