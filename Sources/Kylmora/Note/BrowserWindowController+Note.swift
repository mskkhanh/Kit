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
            let saver = NoteArticleSaver()
            do {
                // The original goes to disk first, so a slow or failed
                // translation never loses the article.
                try saver.save(article: article, url: url)
            } catch {
                showNoteToast("Couldn't save", symbol: "exclamationmark.triangle")
                return
            }
            guard NoteTranslator.current() != .off, BilingualMarkdown(article.markdown).isEnglish else {
                showNoteToast("Saved to Note", symbol: ToolbarLayout.addToNoteSymbol)
                return
            }
            // Apple's on-device model takes about a minute for a long article,
            // so say so: the English file is already there in the meantime.
            let translator = NoteTranslator.current()
            let usesClaude = translator == .claudePlan
                || (translator.claudeModel != nil && ClaudeAPIKeyStore.key() != nil)
            showNoteToast(usesClaude ? "Saved, translating with Claude…"
                : "Saved, translating with Apple (about a minute)…", symbol: ToolbarLayout.addToNoteSymbol)
            let (bilingual, outcome) = await NoteArticleTranslation.translate(article, in: window)
            switch outcome {
            case .notNeeded:
                showNoteToast("Saved to Note", symbol: ToolbarLayout.addToNoteSymbol)
            case .translated(let by, let note):
                do {
                    try saver.save(article: bilingual, url: url)
                    let detail = note.map { " (\($0))" } ?? ""
                    showNoteToast("Saved with Vietnamese by \(by)\(detail)", symbol: ToolbarLayout.addToNoteSymbol)
                } catch {
                    showNoteToast("Couldn't save the translation", symbol: "exclamationmark.triangle")
                }
            case .failed(let reason):
                showNoteToast("Saved in English. Translation failed: \(reason)", symbol: "exclamationmark.triangle")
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
                var titleIfMissing = title
                if articles.existingFile(for: url) == nil, let webView, webView.url == url,
                   let pageTitle = try await ArticleMarkdownScript.title(in: webView), webView.url == url {
                    titleIfMissing = pageTitle
                }
                try NoteQuoteSaver().save(quote, url: url, articles: articles, titleIfMissing: titleIfMissing)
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
