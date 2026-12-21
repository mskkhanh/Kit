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

    @Test("WebKit keeps article images in place, picks a large srcset candidate and skips icons")
    func keepsImages() async throws {
        let webView = try await load("""
        <article>
        <p>\(articleText)</p>
        <img src="/icons/share.png" width="24" height="24" alt="share">
        <figure><img src="/small.jpg" srcset="/photo-400.jpg 400w, /photo-1600.jpg 1600w, /photo-4000.jpg 4000w" alt="A [river] view"><figcaption>The river at dawn</figcaption></figure>
        <p><img class="avatar" src="/people/me.jpg" alt="me"></p>
        <img data-src="/lazy.png" src="data:image/gif;base64,R0lGOD" alt="Lazy">
        <p>\(articleText)</p>
        </article>
        """)
        let article = try #require(await ArticleMarkdownScript.extract(in: webView))
        #expect(article.markdown == """
        \(articleText)

        ![A river view](<https://example.com/photo-1600.jpg>)

        *The river at dawn*

        ![Lazy](<https://example.com/lazy.png>)

        \(articleText)
        """)
    }

    @Test("WebKit takes the first Facebook post's message only", arguments: [
        ("https://www.facebook.com/person/posts/123", "data-ad-preview"),
        ("https://m.facebook.com/permalink.php?story_fbid=123", "data-ad-comet-preview"),
        ("https://facebook.com/photo.php?fbid=123", "data-ad-preview"),
    ])
    func extractsFacebookPost(url: String, attribute: String) async throws {
        let expected = "This is the main post."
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

    @Test("X Articles use the focused article's title and formatted body", arguments: [
        ("x.com", "twitterArticleRichTextView"),
        ("mobile.twitter.com", "longformRichTextComponent"),
        ("twitter.com", "other"),
    ])
    func extractsXArticle(host: String, container: String) async throws {
        let url = URL(string: "https://\(host)/ada/status/123")!
        let webView = try await load("""
        <title>Conversation / X</title>
        <article data-testid="tweet"><div data-testid="tweetText">Unrelated post</div></article>
        <main role="main">
          <h1>Conversation</h1>
          <article data-testid="tweet">
            <div><span>Pinned</span></div>
            <div data-testid="User-Name"><a href="/ada">Ada</a><a href="/ada">@ada</a></div>
            <div>Click to Subscribe to ada</div>
            <div role="button">Follow Ada</div>
            <div data-testid="\(container)">
              <div data-testid="twitter-article-title">How to fix your entire life in 1 day</div>
              <h2>Begin here</h2>
              <p>Make a <strong>small change</strong> with <a href="/reference">this guide</a>.</p>
              <ul><li>Pick a time</li><li>Write it down</li></ul>
              <a href="/ada">Ada</a>
              <a href="/channel" rel="publisher">Channel</a>
              <a href="/ada/status/123"><span>Posted</span><time>12:58 AM</time></a>
              <a href="/ada/status/123/analytics">309M</a>
              <a href="/ada/status/123/quotes?sort=recent">Quotes</a>
              <a href="/ada/status/123/likes">Likes</a>
              <a href="/ada/status/123/retweets/">Retweets</a>
              <a href="/ada/status/123/reposts">Reposts</a>
              <span>311.9K Views</span>
              <div role="group">21 Replies · 50 Likes · Share · Bookmark</div>
              <div>View quotes</div><div>Show more</div><div>Translate post</div>
            </div>
          </article>
          <article data-testid="tweet"><div data-testid="tweetText">A reply</div></article>
        </main>
        """, url: url)
        let article = try #require(await ArticleMarkdownScript.extract(in: webView))
        #expect(article.title == "How to fix your entire life in 1 day")
        #expect(article.markdown == """
        ## Begin here

        Make a **small change** with [this guide](https://\(host)/reference).

        - Pick a time
        - Write it down
        """)
    }

    @Test("A short X post keeps its message and takes its title from the first sentence")
    func extractsXPost() async throws {
        let webView = try await load("""
        <title>Post / X</title>
        <div data-testid="primaryColumn">
          <h1>Post</h1>
          <article data-testid="tweet">
            <div data-testid="User-Name">Ada <span>@ada</span></div>
            <div data-testid="tweetText">Start small.<br>Try <strong>today</strong>.</div>
            <div role="group">Like and repost</div>
          </article>
          <article data-testid="tweet"><div data-testid="tweetText">A reply</div></article>
        </div>
        """, url: URL(string: "https://x.com/ada/status/123")!)
        let article = try #require(await ArticleMarkdownScript.extract(in: webView))
        #expect(article.title == "Start small.")
        #expect(article.markdown == "Start small.\nTry **today**.")
    }

    @Test("X posts without text use the display name for the quote title")
    func usesXAuthorForQuoteTitle() async throws {
        let webView = try await load("""
        <div role="main">
          <article data-testid="tweet">
            <div data-testid="User-Name"><a href="/ada">Ada Lovelace</a><span>@ada</span></div>
            <img alt="A photograph">
          </article>
        </div>
        """, url: URL(string: "https://x.com/ada/status/123")!)
        #expect(try await ArticleMarkdownScript.title(in: webView) == "Ada Lovelace on X")
        #expect(await ArticleMarkdownScript.extract(in: webView) == nil)
    }

    @Test("The candidate's heading beats the page heading and metadata and appears only in the title")
    func prefersCandidateHeading() async throws {
        let webView = try await load("""
        <title>Browser title | Site</title><meta property="og:title" content="Metadata title">
        <h1>Conversation</h1>
        <article><h2><strong>Real title</strong></h2><p>\(articleText) Keep reading.</p></article>
        """)
        let article = try #require(await ArticleMarkdownScript.extract(in: webView))
        #expect(article.title == "Real title")
        #expect(article.markdown == articleText + " Keep reading.")
    }

    @Test("Metadata naming the site is skipped and document titles have site wrappers stripped", arguments: [
        ("https://x.com/page", "Ada on X: “A real title - with punctuation” / X", "", "A real title - with punctuation"),
        ("https://x.com/page", "The real title / X", "", "The real title"),
        ("https://example.com/page", "The real title | Example Site", "", "The real title"),
        ("https://example.com/page", "The real title - Example Site", "", "The real title"),
        ("https://example.com/page", "Ignored document title", "Twitter metadata", "Twitter metadata"),
        ("https://example.com/page", "Home", "", "example.com"),
    ])
    func cleansMetadataTitle(url: String, documentTitle: String, twitterTitle: String, expected: String) async throws {
        let webView = try await load("""
        <title>\(documentTitle)</title>
        <meta property="og:site_name" content="Example Site">
        <meta property="og:title" content="Example Site">
        <meta name="twitter:title" content="\(twitterTitle)">
        <h1>Conversation</h1><article><p>\(articleText) Keep reading.</p></article>
        """, url: URL(string: url)!)
        let article = try #require(await ArticleMarkdownScript.extract(in: webView))
        #expect(article.title == expected)
    }

    @Test("Post titles are shortened at a word boundary while the full message is saved")
    func shortensPostTitle() async throws {
        let prefix = String(repeating: "word ", count: 17) + "end"
        let message = prefix + " remaining words."
        let webView = try await load("""
        <main><article data-testid="tweet"><div data-testid="tweetText">\(message)</div></article></main>
        """, url: URL(string: "https://mobile.x.com/ada/status/123")!)
        let article = try #require(await ArticleMarkdownScript.extract(in: webView))
        #expect(article.title == prefix + "…")
        #expect(article.markdown == message)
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

    @Test("WebKit uses the Reader article, not a teaser card marked as an article")
    func usesReaderArticle() async throws {
        let teaser = "Teaser card text that is long enough to count as an article by itself, more than two hundred characters of words so the old rule would happily pick this card instead of the story that the reader is actually looking at on the page."
        let webView = try await load("""
        <div role="article"><p>\(teaser)</p></div>
        <div class="story"><p>\(articleText)</p><p>\(articleText)</p></div>
        """)
        let article = try #require(await ArticleMarkdownScript.extract(in: webView))
        #expect(article.markdown == "\(articleText)\n\n\(articleText)")
    }

    @Test("WebKit takes the open Reader view's article body")
    func usesOpenReaderView() async throws {
        let webView = try await load("""
        <div role="article"><p>Something else entirely, a card that is not the story at all and should be ignored by the extractor when Reader is on.</p></div>
        <main><p>\(articleText)</p><p>\(articleText)</p></main>
        """)
        ReaderModeController.shared.toggleReader(in: webView)
        for _ in 0..<40 {
            if try await webView.evaluateJavaScript("!!window.__kylmoraReaderActive", in: nil, contentWorld: .defaultClient) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let article = try #require(await ArticleMarkdownScript.extract(in: webView))
        #expect(article.markdown == "\(articleText)\n\n\(articleText)")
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
