import WebKit

/// Puts an article Note wrote into Substack's editor: the title in its field and the body as
/// a paste, so the editor keeps headings, links and lists. Each picture is then pasted as a
/// file over the words that mark its place, and the editor uploads it as one the user pasted.
/// Publishing is left to the user.
///
/// Only an empty editor is filled, and only once per tab.
@MainActor
final class ArticleFiller {
    struct Picture: Equatable, Decodable {
        /// The words in the text that stand where the picture goes.
        let mark: String
        let path: String
    }

    struct Article: Equatable {
        let title: String
        let html: String
        let text: String
        var pictures: [Picture] = []
    }

    enum Outcome: Equatable {
        /// How many pictures did not get in. Their marks are still in the text.
        case filled(missing: Int)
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
    /// For the editor to take one picture, which it may upload first.
    private let picturePatience: Duration
    private let report: (Outcome) -> Void
    private var task: Task<Void, Never>?
    private var isDone = false

    init(
        article: Article, page: URL, patience: Duration = .seconds(30), picturePatience: Duration = .seconds(30),
        report: @escaping (Outcome) -> Void
    ) {
        self.article = article
        self.page = page
        self.patience = patience
        self.picturePatience = picturePatience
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
                    let outcome = answer == .filled(missing: 0) ? await self.addPictures(to: webView) : answer
                    if !Task.isCancelled { self.report(outcome ?? .failed) }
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
        return switch answer as? String {
        case "filled": .filled(missing: 0)
        case "occupied": .occupied
        case "failed": .failed
        default: nil
        }
    }

    private func addPictures(to webView: WKWebView) async -> Outcome {
        var missing = 0
        for picture in article.pictures {
            // The user may have gone to another page meanwhile.
            guard !Task.isCancelled, Self.isEditor(webView.url, of: page),
                  let (type, data) = await Self.contents(of: picture) else {
                missing += 1
                continue
            }
            let arguments: [String: Any] = [
                "mark": picture.mark, "data": data, "type": type,
                "name": URL(filePath: picture.path).lastPathComponent,
                "patience": Double(picturePatience.components.seconds) * 1000,
            ]
            let added = try? await webView.callAsyncJavaScript(
                Self.pictureScript, arguments: arguments, contentWorld: .defaultClient
            ) as? Bool
            if added != true { missing += 1 }
        }
        return .filled(missing: missing)
    }

    /// The kinds of pictures a web page takes, read away from the main thread.
    nonisolated private static func contents(of picture: Picture) async -> (type: String, data: String)? {
        let file = URL(filePath: picture.path)
        let types = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"]
        guard let type = types[file.pathExtension.lowercased()],
              (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let data = try? Data(contentsOf: file) else { return nil }
        return (type, data.base64EncodedString())
    }

    /// Selects the mark and pastes the picture over it. A mark that stays means it was not taken.
    private static let pictureScript = """
    const body = [...document.querySelectorAll('.ProseMirror[contenteditable="true"]')]
        .find(el => el.getClientRects().length > 0);
    if (!body) return false;
    const find = () => {
        const words = document.createTreeWalker(body, NodeFilter.SHOW_TEXT);
        while (words.nextNode()) {
            const at = words.currentNode.data.indexOf(mark);
            if (at >= 0) return [words.currentNode, at];
        }
        return null;
    };
    const place = find();
    if (!place) return false;
    const pictures = () => body.querySelectorAll('img').length;
    const before = pictures();
    body.focus();
    const range = document.createRange();
    range.setStart(place[0], place[1]);
    range.setEnd(place[0], place[1] + mark.length);
    const selection = getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    // The editor hears about the selection a moment later.
    await new Promise(done => setTimeout(done, 100));
    if (selection.toString() !== mark) return false;

    const bytes = Uint8Array.from(atob(data), char => char.charCodeAt(0));
    const files = new DataTransfer();
    files.items.add(new File([bytes], name, { type }));
    body.dispatchEvent(new ClipboardEvent('paste', { clipboardData: files, bubbles: true, cancelable: true }));
    const end = Date.now() + patience;
    while (pictures() <= before && Date.now() < end) await new Promise(done => setTimeout(done, 100));
    if (pictures() <= before) return false;
    // Some editors put the picture beside the selection: then the mark goes on its own.
    const left = find();
    if (left) {
        range.setStart(left[0], left[1]);
        range.setEnd(left[0], left[1] + mark.length);
        selection.removeAllRanges();
        selection.addRange(range);
        await new Promise(done => setTimeout(done, 100));
        document.execCommand('delete');
    }
    return true;
    """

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
