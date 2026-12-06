import WebKit

extension BrowserWindowController {
    func addToNote(from webView: WKWebView?) {
        guard let webView, let url = webView.url, ArticleMarkdownScript.isWebPage(url) else {
            showNoteToast("No article found", symbol: "doc")
            return
        }
        Task { [weak self] in
            guard let self else { return }
            guard let article = await ArticleMarkdownScript.extract(in: webView), webView.url == url else {
                showNoteToast("No article found", symbol: "doc")
                return
            }
            do {
                try NoteArticleSaver().save(article: article, url: url)
                showNoteToast("Saved to Note", symbol: ToolbarLayout.addToNoteSymbol)
            } catch {
                showNoteToast("Couldn't save", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func showNoteToast(_ message: String, symbol: String) {
        session.showToast?(Toast(symbolName: symbol, message: message, identity: "add-to-note"))
    }
}
