import WebKit

extension BrowserWindowController {
    @objc func addActivePageToNote(_ sender: Any?) {
        addToNote(from: session.activeTab?.currentWebView)
    }

    func addToNote(from webView: WKWebView?) {
        guard let webView else {
            showNoteToast("No article found", symbol: "doc")
            return
        }
        let pdfURL = Tab.pdfURL(in: webView)
        guard let url = pdfURL ?? webView.url, pdfURL != nil || ArticleMarkdownScript.isWebPage(url) else {
            showNoteToast("No article found", symbol: "doc")
            return
        }
        guard let window, window.attachedSheet == nil, !isChoosingNoteFolder else { return }
        isChoosingNoteFolder = true
        Task { [weak self] in
            guard let self else { return }
            let folder = await chooseNoteFolder(in: window)
            isChoosingNoteFolder = false
            guard let folder else { return }
            let saver = NoteArticleSaver(directory: folder.url, within: NoteFolder.workspace)
            if let pdfURL {
                guard Tab.pdfURL(in: webView) == pdfURL else {
                    showNoteToast("No article found", symbol: "doc")
                    return
                }
                await saveNotePDF(from: pdfURL, in: webView, saver: saver)
                return
            }
            guard let article = await ArticleMarkdownScript.extract(in: webView), webView.url == url else {
                showNoteToast("No article found", symbol: "doc")
                return
            }
            await saveNoteArticle(article, url: url, isPDF: false, saver: saver,
                                  imageCookies: webView.configuration.websiteDataStore.httpCookieStore)
        }
    }

    /// Saves a YouTube video's captions the way an article is saved.
    func addVideoToNote(_ video: URL) {
        guard let window, window.attachedSheet == nil, !isChoosingNoteFolder else { return }
        guard !videosBeingNoted.contains(video) else {
            showNoteToast("Still working on this video…", symbol: ToolbarLayout.addToNoteSymbol)
            return
        }
        isChoosingNoteFolder = true
        Task { [weak self] in
            guard let self else { return }
            let folder = await chooseNoteFolder(in: window)
            isChoosingNoteFolder = false
            guard let folder else { return }
            videosBeingNoted.insert(video)
            defer { videosBeingNoted.remove(video) }
            showNoteToast("Getting the captions…", symbol: ToolbarLayout.addToNoteSymbol)
            do {
                let article = try await YouTubeCaptions.article(for: video)
                await saveNoteArticle(article, url: video, isPDF: false,
                                      saver: NoteArticleSaver(directory: folder.url, within: NoteFolder.workspace))
            } catch {
                showNoteToast(error.localizedDescription, symbol: "exclamationmark.triangle")
            }
        }
    }

    private func chooseNoteFolder(in window: NSWindow) async -> NoteFolder? {
        let folders = await Task.detached(priority: .userInitiated) { NoteFolder.available() }.value
        guard window === self.window, window.attachedSheet == nil else { return nil }
        return await NoteFolderPicker(folders: folders).choose(in: window)
    }

    private func saveNotePDF(from url: URL, in webView: WKWebView, saver: NoteArticleSaver) async {
        do {
            let data = try await NotePDFSource.data(from: url, in: webView)
            for attempt in 0...2 {
                let password: String?
                if attempt == 0 {
                    password = nil
                } else {
                    guard let entered = await askForPDFPassword(retry: attempt == 2) else { return }
                    password = entered
                }
                do {
                    guard let article = try await NotePDFSource.article(
                        from: data, sourceURL: url, password: password
                    ) else {
                        showNoteToast("This PDF is scanned (no text, needs OCR)", symbol: "doc")
                        return
                    }
                    await saveNoteArticle(article, url: url, isPDF: true, saver: saver)
                    return
                } catch PDFMarkdown.ReadError.locked {
                    if attempt == 2 {
                        showNoteToast("Couldn't unlock this PDF", symbol: "exclamationmark.triangle")
                    }
                }
            }
        } catch {
            showNoteToast("Couldn't read this PDF", symbol: "exclamationmark.triangle")
        }
    }

    private func askForPDFPassword(retry: Bool) async -> String? {
        guard let window else { return nil }
        let alert = NSAlert()
        alert.messageText = retry ? "Wrong password" : "Unlock PDF"
        alert.addButton(withTitle: "Unlock")
        alert.addButton(withTitle: "Cancel")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        defer { field.stringValue = "" }
        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    private func saveNoteArticle(_ article: NoteArticle, url: URL, isPDF: Bool, saver: NoteArticleSaver,
                                 imageCookies: WKHTTPCookieStore? = nil) async {
        let file: URL
        do {
            // The original goes to disk before translation starts.
            file = try saver.save(article: article, url: url)
        } catch {
            showNoteToast("Couldn't save", symbol: "exclamationmark.triangle")
            return
        }
        // Images download in the background so the article is saved at once.
        // A translated copy waits for them, so its image lines point at the
        // same local files.
        var imageTask: Task<[String: String], Never>?
        if let imageCookies {
            let urls = Set(NoteImageMarkdown.remoteLines(in: article.markdown).values)
            if !urls.isEmpty {
                imageTask = Task { @MainActor in
                    let cookies = await imageCookies.allCookies()
                    let files = await NoteArticleImages(workspace: NoteFolder.workspace)
                        .download(urls, page: url, cookies: cookies)
                    let replacements = NoteImageMarkdown.replacements(in: article.markdown, files: files, beside: file)
                    guard !replacements.isEmpty,
                          (try? saver.update(file, source: url, article: {
                              NoteImageMarkdown.replacingLines(in: $0, with: replacements)
                          })) == true else { return [:] }
                    return replacements
                }
            }
        }
        if isPDF, NotePDFSource.exceedsTranslationLimit(article.markdown) {
            showNoteToast("Saved to Note (too long to translate)", symbol: ToolbarLayout.addToNoteSymbol)
            return
        }
        let translator = NoteTranslator.current()
        guard translator != .off, BilingualMarkdown(article.markdown).isEnglish else {
            showNoteToast("Saved to Note", symbol: ToolbarLayout.addToNoteSymbol)
            return
        }
        showNoteToast("Saved, translating with \(translator.service)…",
                      symbol: ToolbarLayout.addToNoteSymbol)
        let (bilingual, outcome) = await NoteTranslationLog.$article.withValue("\(article.title) (\(url.absoluteString))") {
            await NoteArticleTranslation.translate(article, translator: translator, onSwitch: { next in
                showNoteToast("Translating with \(next.service) instead…", symbol: ToolbarLayout.addToNoteSymbol)
            })
        }
        switch outcome {
        case .notNeeded:
            showNoteToast("Saved to Note", symbol: ToolbarLayout.addToNoteSymbol)
        case .translated(let by, let note):
            let imageReplacements = await imageTask?.value ?? [:]
            do {
                let original = NoteFileMarkdown.article(title: article.title, url: url, body: article.markdown)
                let expected = NoteImageMarkdown.replacingLines(in: original, with: imageReplacements)
                let translated = NoteFileMarkdown.article(title: bilingual.title, url: url, body: bilingual.markdown)
                let updated = try saver.update(file, source: url) { current in
                    guard current == expected else { return nil }
                    return NoteImageMarkdown.replacingLines(in: translated, with: imageReplacements)
                }
                guard updated else {
                    showNoteToast("Saved to Note (edited during translation)", symbol: ToolbarLayout.addToNoteSymbol)
                    return
                }
                try? NoteFileOpener().open(file)
                let detail = note.map { " (\($0))" } ?? ""
                showNoteToast("Saved with Vietnamese by \(by)\(detail)", symbol: ToolbarLayout.addToNoteSymbol)
            } catch {
                showNoteToast("Couldn't save the translation", symbol: "exclamationmark.triangle")
            }
        case .failed(let reason):
            showNoteToast("Saved in English. Translation failed: \(reason)", symbol: "exclamationmark.triangle")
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
