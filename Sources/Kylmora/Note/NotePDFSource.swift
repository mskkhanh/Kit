import WebKit

enum NotePDFSource {
    static func isPDFMIMEType(_ mimeType: String?) -> Bool {
        mimeType?.lowercased() == "application/pdf" || mimeType?.lowercased() == "application/x-pdf"
    }

    static func accepts(_ url: URL, mimeType: String?) -> Bool {
        guard url.isFileURL || ArticleMarkdownScript.isWebPage(url) else { return false }
        switch mimeType?.lowercased() {
        case nil, "", "application/octet-stream": return url.pathExtension.lowercased() == "pdf"
        default: return isPDFMIMEType(mimeType)
        }
    }

    @MainActor
    static func data(from url: URL, in webView: WKWebView) async throws -> Data {
        if url.isFileURL {
            return try await Task.detached(priority: .userInitiated) {
                try Data(contentsOf: url)
            }.value
        }

        let store = webView.configuration.websiteDataStore.httpCookieStore
        let cookies = await store.allCookies()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 60
        configuration.httpCookieStorage?.setCookies(cookies, for: url, mainDocumentURL: url)
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    static func article(from data: Data, sourceURL: URL, password: String?) async throws -> NoteArticle? {
        try await Task.detached(priority: .userInitiated) {
            try PDFMarkdown.article(from: data, sourceURL: sourceURL, password: password)
        }.value
    }

    static func exceedsTranslationLimit(_ markdown: String) -> Bool {
        let limit = 15_000
        var count = 0
        markdown.enumerateSubstrings(in: markdown.startIndex..<markdown.endIndex,
                                     options: [.byWords, .substringNotRequired]) { _, _, _, stop in
            count += 1
            stop = count > limit
        }
        return count > limit
    }
}
