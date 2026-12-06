import WebKit

enum NoteQuoteRoute: Equatable {
    case quote(String)
    case hide

    static func action(for selection: String?, isShowingPage: Bool, isEditingNativeText: Bool) -> Self {
        guard isShowingPage, !isEditingNativeText,
              let quote = selection?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty
        else { return .hide }
        return .quote(quote)
    }
}

struct NoteQuoteSelection {
    let text: String
    private let rect: CGRect?

    @MainActor
    static func read(in webView: WKWebView) async -> Self? {
        let script = """
        (() => {
            const selection = window.getSelection();
            const text = selection?.toString().trim() ?? '';
            if (!text || !selection.rangeCount) return { text };
            const { x, y, width, height } = selection.getRangeAt(0).getBoundingClientRect();
            const viewport = window.visualViewport;
            const scale = viewport?.scale ?? 1;
            return { text, x: (x - (viewport?.offsetLeft ?? 0)) * scale,
                y: (y - (viewport?.offsetTop ?? 0)) * scale, width: width * scale, height: height * scale };
        })();
        """
        guard let result = try? await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient),
              let values = result as? [String: Any], let text = values["text"] as? String else { return nil }
        let rect: CGRect?
        if let x = values["x"] as? Double, let y = values["y"] as? Double,
           let width = values["width"] as? Double, let height = values["height"] as? Double,
           x.isFinite, y.isFinite, width.isFinite, height.isFinite, width > 0, height > 0 {
            rect = CGRect(x: x, y: y, width: width, height: height)
        } else {
            rect = nil
        }
        return Self(text: text, rect: rect)
    }

    @MainActor
    func anchor(in webView: WKWebView) -> CGRect {
        let bounds = webView.bounds
        if let rect {
            let zoom = webView.pageZoom
            let y = webView.isFlipped ? bounds.minY + rect.minY * zoom : bounds.maxY - rect.maxY * zoom
            let anchor = CGRect(x: bounds.minX + rect.minX * zoom, y: y,
                                width: rect.width * zoom, height: rect.height * zoom).intersection(bounds)
            if !anchor.isEmpty { return anchor }
        }
        let top = webView.isFlipped ? bounds.minY : bounds.maxY - 1
        return CGRect(x: bounds.midX - 0.5, y: top, width: 1, height: 1)
    }
}
