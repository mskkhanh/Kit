import WebKit

/// Puts an article Note wrote into Substack's editor: the title in its field and the body as
/// a paste, so the editor keeps headings, links and lists. Publishing is left to the user.
///
/// Only an empty editor is filled, and only once per tab.
@MainActor
final class ArticleFiller {
    struct Article: Equatable {
        let title: String
        let html: String
        let text: String
    }

    enum Outcome: String {
        case filled
        /// Something is written there already.
        case occupied
        /// The editor did not show up, or did not take the text.
        case failed
    }

    /// Substack sends a signed-out user to its sign-in page and back.
    nonisolated static func isEditor(_ url: URL?, of page: URL) -> Bool {
        guard let url else { return false }
        return url.scheme == page.scheme && url.host == page.host && url.port == page.port
            && (url.path == page.path || url.path.hasPrefix(page.path + "/"))
    }

    private let article: Article
    private let page: URL
    /// The editor builds itself after the page has loaded.
    private let patience: Duration
    private let report: (Outcome) -> Void
    private var task: Task<Void, Never>?
    private var isDone = false

    init(article: Article, page: URL, patience: Duration = .seconds(30), report: @escaping (Outcome) -> Void) {
        self.article = article
        self.page = page
        self.patience = patience
        self.report = report
    }

    func stop() {
        isDone = true
        task?.cancel()
    }

    func pageLoaded(in webView: WKWebView) {
        task?.cancel()
        guard !isDone, Self.isEditor(webView.url, of: page) else { return }
        task = Task { [weak self, weak webView] in
            let clock = ContinuousClock()
            let deadline = clock.now + (self?.patience ?? .zero)
            while !Task.isCancelled {
                guard let self, let webView, Self.isEditor(webView.url, of: self.page) else { return }
                let answer = await self.fill(webView)
                if Task.isCancelled { return }
                if answer != nil || clock.now >= deadline {
                    self.isDone = true
                    self.report(answer ?? .failed)
                    return
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    /// Nil while the editor is not there yet.
    private func fill(_ webView: WKWebView) async -> Outcome? {
        let arguments = ["title": article.title, "html": article.html, "text": article.text]
        let answer = try? await webView.callAsyncJavaScript(
            Self.script, arguments: arguments, contentWorld: .defaultClient
        )
        return (answer as? String).flatMap(Outcome.init)
    }

    private static let script = """
    const shown = el => el.getClientRects().length > 0;
    const body = [...document.querySelectorAll('.ProseMirror[contenteditable="true"]')].find(shown);
    if (!body) return null;
    const fields = [...document.querySelectorAll('textarea')].filter(shown);
    const named = el => [el.getAttribute('aria-label'), el.placeholder, el.dataset.testid]
        .some(name => /^(post[- ]?)?title$/i.test(name || ''));
    const heading = fields.find(named);
    if (!heading) return null;
    const written = el => (el.textContent || '').trim() !== '' || el.querySelector('img, hr, iframe') !== null;
    if (heading.value.trim() !== '' || written(body)) return 'occupied';

    heading.focus();
    heading.value = title;
    heading.dispatchEvent(new Event('input', { bubbles: true }));

    body.focus();
    const data = new DataTransfer();
    data.setData('text/html', html);
    data.setData('text/plain', text);
    body.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
    // The editor may draw the change a moment later.
    for (let i = 0; i < 20 && !written(body); i++) await new Promise(done => setTimeout(done, 50));
    return written(body) && heading.value === title ? 'filled' : 'failed';
    """
}
