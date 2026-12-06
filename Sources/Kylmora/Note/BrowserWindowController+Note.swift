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

    var visibleQuotePage: WKWebView? {
        guard let window, window.isKeyWindow, window.attachedSheet == nil,
              !BrowserLockManager.shared.isLocked,
              let tab = session.activeTab, tab.hasCommittedWebPage, !tab.showsStartPage,
              !tab.isWebsiteBlocked, tab.failure == nil,
              let webView = tab.currentWebView, webView.window === window,
              !webView.isHiddenOrHasHiddenAncestor, ArticleMarkdownScript.isWebPage(webView.url)
        else { return nil }
        return webView
    }

    private var isEditingNativeText: Bool {
        let responder = window?.firstResponder
        return responder is NSText || responder is NSTextField
    }

    @discardableResult
    func presentSelectedQuote(respectsNativeTextFocus: Bool) async -> Bool {
        guard let webView = visibleQuotePage, let url = webView.url,
              !respectsNativeTextFocus || !isEditingNativeText else { return false }
        let selection = await NoteQuoteSelection.read(in: webView)
        guard case let .quote(quote) = NoteQuoteRoute.action(
            for: selection?.text,
            isShowingPage: visibleQuotePage === webView && webView.url == url,
            isEditingNativeText: respectsNativeTextFocus && isEditingNativeText
        ), let selection else { return false }

        let title = webView.title ?? ""
        quotePopover?.close()
        let popover = NoteQuotePopover(quote: quote) { [weak self, weak webView] note in
            self?.saveQuote(quote, note: note, url: url, title: title, webView: webView)
        }
        quotePopover = popover
        popover.show(relativeTo: selection.anchor(in: webView), of: webView, preferredEdge: .minY)
        return true
    }

    private func saveQuote(_ text: String, note: String, url: URL, title: String, webView: WKWebView?) {
        guard let quote = NoteQuote(text: text, note: note) else { return }
        Task { [weak self] in
            guard let self else { return }
            let articles = NoteArticleSaver()
            do {
                var article = NoteArticle(title: title, markdown: "")
                if articles.existingFile(for: url) == nil, let webView, webView.url == url,
                   let extracted = try await ArticleMarkdownScript.extractReportingErrors(in: webView), webView.url == url {
                    article = extracted
                }
                try NoteQuoteSaver().save(quote, url: url, articles: articles, articleIfMissing: article)
                showNoteToast("Quote saved", symbol: ToolbarLayout.addToNoteSymbol)
            } catch {
                showNoteToast("Couldn't save quote", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func showNoteToast(_ message: String, symbol: String) {
        session.showToast?(Toast(symbolName: symbol, message: message, identity: "add-to-note"))
    }
}
