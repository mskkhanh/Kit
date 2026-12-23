import Foundation
import Testing
import WebKit
@testable import Kylmora

@Suite("Long posts for Substack")
@MainActor
struct ArticleFillerTests {
    private let page = URL(string: "https://abc.substack.com/publish/post")!
    private let article = ArticleFiller.Article(
        title: "Tiêu đề \"mới\" & hay",
        html: "<h2>Mục một</h2><p>Chữ <strong>đậm</strong> và <a href=\"https://example.org/a\">link</a></p><ul><li>một</li></ul>",
        text: "Mục một"
    )
    /// Takes a paste as ProseMirror does, and keeps the title as React does.
    private let editor = """
    <textarea aria-label="title" placeholder="Title"></textarea><textarea placeholder="Add a subtitle…"></textarea>
    <div class="ProseMirror" contenteditable="true"><p><br></p></div>
    <script>
    const title = document.querySelector('textarea'), body = document.querySelector('.ProseMirror');
    window.pastes = 0;
    title.addEventListener('input', () => { window.title = title.value; });
    body.addEventListener('paste', event => {
        window.pastes++;
        window.plain = event.clipboardData.getData('text/plain');
        body.innerHTML = event.clipboardData.getData('text/html');
        event.preventDefault();
    });
    </script>
    """

    private func fill(
        _ html: String, at url: URL? = nil, patience: Duration = .seconds(10), article: ArticleFiller.Article? = nil
    ) async throws
        -> (webView: WKWebView, outcomes: [ArticleFiller.Outcome]) {
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        webView.loadHTMLString(html, baseURL: url ?? page)
        for _ in 0..<500 where webView.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        var outcomes: [ArticleFiller.Outcome] = []
        let filler = ArticleFiller(article: article ?? self.article, page: page, patience: patience, picturePatience: .seconds(3)) { outcomes.append($0) }
        filler.pageLoaded(in: webView)
        for _ in 0..<750 where outcomes.isEmpty && (url == nil) { try await Task.sleep(for: .milliseconds(20)) }
        // Loading again, as after a sign-in, never writes twice.
        filler.pageLoaded(in: webView)
        try await Task.sleep(for: .milliseconds(100))
        return (webView, outcomes)
    }

    @Test("The title and the formatted body go into an empty editor once")
    func fillsTheEditor() async throws {
        let (webView, outcomes) = try await fill(editor)
        #expect(outcomes == [.filled(missing: 0)])
        #expect(try await webView.evaluateJavaScript("window.title") as? String == article.title)
        #expect(try await webView.evaluateJavaScript("body.innerHTML") as? String == article.html)
        #expect(try await webView.evaluateJavaScript("window.plain") as? String == article.text)
        #expect(try await webView.evaluateJavaScript("window.pastes") as? Int == 1)
    }

    @Test("An editor that shows up late is waited for")
    func waitsForTheEditor() async throws {
        let late = "<div id=root></div><script>setTimeout(() => { document.body.innerHTML = `<textarea placeholder='Title'></textarea>"
            + "<div class='ProseMirror' contenteditable='true'></div>`; document.querySelector('.ProseMirror').addEventListener('paste', "
            + "event => { event.target.innerHTML = event.clipboardData.getData('text/html'); }); }, 900);</script>"
        #expect(try await fill(late).outcomes == [.filled(missing: 0)])
    }

    @Test("Words already in the editor stay, and other pages are left alone")
    func leavesOtherTextAlone() async throws {
        let written = editor.replacingOccurrences(of: "<p><br></p>", with: "<p>Bản nháp</p>")
        let (webView, outcomes) = try await fill(written)
        #expect(outcomes == [.occupied])
        #expect(try await webView.evaluateJavaScript("body.textContent") as? String == "Bản nháp")
        #expect(try await webView.evaluateJavaScript("title.value") as? String == "")

        for other in ["https://substack.com/sign-in", "https://other.substack.com/publish/post", "https://abc.substack.com/publish/posts"] {
            let (webView, outcomes) = try await fill(editor, at: URL(string: other)!)
            #expect(outcomes.isEmpty, "\(other)")
            #expect(try await webView.evaluateJavaScript("window.pastes") as? Int == 0)
        }
        #expect(ArticleFiller.isEditor(URL(string: "https://abc.substack.com/publish/post/123?back=x"), of: page))
    }

    @Test("A page without an editor, or one that takes no paste, is reported")
    func reportsFailure() async throws {
        #expect(try await fill("<p>Page</p>", patience: .milliseconds(200)).outcomes == [.failed])
        let deaf = editor.replacingOccurrences(of: "body.innerHTML = ", with: "window.ignored = ")
        #expect(try await fill(deaf).outcomes == [.failed])
    }

    @Test("Only the new post page of a Substack is accepted")
    func acceptsOnlyTheEditor() throws {
        func post(_ url: String, version: Int = 1) throws -> NotePostInbox.Post? {
            let fields: [String: Any] = ["version": version, "url": url, "title": "T", "html": "<p>a</p>", "text": "a",
                                         "pictures": [["mark": "[Hình 1: a.png]", "path": "/a.png"]]]
            return NotePostInbox.article(from: try JSONSerialization.data(withJSONObject: fields))
        }
        let accepted = try #require(try post(page.absoluteString))
        #expect(accepted.article == .init(title: "T", html: "<p>a</p>", text: "a",
                                           pictures: [.init(mark: "[Hình 1: a.png]", path: "/a.png")]))
        #expect(accepted.hosts == ["substack.com"])
        #expect(try post(page.absoluteString, version: 2) == nil)
        for refused in [
            "http://abc.substack.com/publish/post", "https://substack.com/publish/post", "https://abc.substack.com/publish/home",
            "https://abc.substack.com.other.test/publish/post", "https://evilsubstack.com/publish/post",
            "https://a@abc.substack.com/publish/post", "https://abc.substack.com:8443/publish/post", "https://abc.substack.com/publish/post?x=1",
        ] {
            #expect(try post(refused) == nil, "\(refused)")
        }
    }

    /// The same kind of editor Substack uses, from the web, with a picture upload that takes a
    /// moment. KIT_LIVE_EDITOR=1 runs it.
    @Test("Tiptap keeps the formatting and gets each picture in its place",
          .enabled(if: ProcessInfo.processInfo.environment["KIT_LIVE_EDITOR"] != nil), arguments: [true, false])
    func fillsTiptap(replacesSelection: Bool) async throws {
        let place = replacesSelection
            ? "view.dispatch(view.state.tr.replaceSelectionWith(node))"
            : "view.dispatch(view.state.tr.insert(view.state.selection.$to.after(1), node))"
        let live = """
        <textarea placeholder="Title"></textarea><div id="editor"></div>
        <script type="module">
        import { Editor } from 'https://esm.sh/@tiptap/core@2';
        import StarterKit from 'https://esm.sh/@tiptap/starter-kit@2';
        import Link from 'https://esm.sh/@tiptap/extension-link@2';
        import Image from 'https://esm.sh/@tiptap/extension-image@2';
        window.editor = new Editor({
            element: document.querySelector('#editor'), extensions: [StarterKit, Link, Image],
            editorProps: { handlePaste(view, event) {
                const file = event.clipboardData.files[0];
                if (!file) return false;
                file.arrayBuffer().then(bytes => setTimeout(() => {
                    const node = view.state.schema.nodes.image.create({ src: 'https://example.org/' + file.name, alt: file.type + bytes.byteLength });
                    \(place);
                }, 300));
                return true;
            } },
        });
        </script>
        """
        let folder = FileManager.default.temporaryDirectory.appending(path: "kit-article-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, size) in [("một.png", 3), ("hai.jpg", 5)] {
            try Data(repeating: 200, count: size).write(to: folder.appending(path: name))
        }
        let marks = ["[Hình 1: một.png]", "[Hình 2: hai.jpg]", "[Hình 3: mất.png]"]
        var pictured = article
        pictured.pictures = zip(marks, ["một.png", "hai.jpg", "mất.png"]).map {
            .init(mark: $0, path: folder.appending(path: $1).path)
        }
        pictured = .init(title: article.title, html: "\(article.html)<p>\(marks[0])</p><p>Giữa</p><p>\(marks[1])</p><p>Cuối</p><p>\(marks[2])</p>",
                         text: "a", pictures: pictured.pictures)
        let (webView, outcomes) = try await fill(live, patience: .seconds(30), article: pictured)
        #expect(outcomes == [.filled(missing: 1)])
        let html = try #require(try await webView.evaluateJavaScript("editor.getHTML()") as? String)
        print("tiptap:", html)
        for part in ["<h2>Mục một</h2>", "<strong>đậm</strong>", "href=\"https://example.org/a\"", "<li><p>một</p></li>", marks[2]] {
            #expect(html.contains(part), "\(part)")
        }
        #expect(!html.contains(marks[0]) && !html.contains(marks[1]))
        let order = ["image/png3", "Giữa", "image/jpeg5", "Cuối"].map { html.range(of: $0)?.lowerBound }
        #expect(!order.contains(nil))
        #expect(order.compactMap { $0 } == order.compactMap { $0 }.sorted())
    }
}
