import Foundation
import Testing
import WebKit
@testable import Kylmora

@Suite("YouTube MP3")
@MainActor
struct YouTubeMP3Tests {
    @Test("The source is the current video, without playlist or tracking parameters")
    func canonicalSource() {
        let id = "aqz-KE-bpKQ"
        let canonical = "https://www.youtube.com/watch?v=\(id)"
        #expect(YouTubeMP3Transfer.watchURL(
            from: URL(string: "https://m.youtube.com/watch?list=some-list&v=\(id)&t=10#g"),
            videoID: id
        )?.absoluteString == canonical)

        for url in [
            "http://www.youtube.com/watch?v=\(id)",
            "https://www.youtube.com.example.org/watch?v=\(id)",
            "https://www.youtube.com:444/watch?v=\(id)",
            "https://www.youtube.com/embed/\(id)",
            "https://www.youtube.com/watch?v=first&v=\(id)"
        ] {
            #expect(YouTubeMP3Transfer.watchURL(from: URL(string: url), videoID: id) == nil)
        }
        #expect(YouTubeMP3Transfer.watchURL(from: URL(string: canonical), videoID: "BaW_jenozKc") == nil)
    }

    @Test("The MP3 button follows the watch action row and ignores page-script clicks")
    func followsWatchPage() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let replies = DownloadMessages()
        config.userContentController.addScriptMessageHandler(
            replies, contentWorld: .defaultClient, name: YouTubeMP3Transfer.messageName
        )
        config.userContentController.addUserScript(WKUserScript(
            source: YouTubeLoopButton.source, injectionTime: .atDocumentEnd,
            forMainFrameOnly: true, in: .defaultClient
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html>
            <html dark>
            <div id="movie_player"><video class="html5-main-video"></video></div>
            <ytd-watch-metadata><div id="top-level-buttons">
                <button id="like">Like</button>
            </div></ytd-watch-metadata>
            """)
        let ready = "!!document.getElementById('kylmora-youtube-mp3')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
        let checks = try await view.callAsyncJavaScript("""
            const next = () => new Promise(resolve => setTimeout(resolve, 20));
            const button = document.getElementById('kylmora-youtube-mp3');
            const loop = document.getElementById('kylmora-youtube-loop');
            const placed = loop.nextElementSibling === button && button.nextElementSibling.id === 'like';
            const styled = button.title === 'Download MP3' &&
                getComputedStyle(button).backgroundColor === getComputedStyle(loop).backgroundColor;
            button.click();
            history.replaceState(null, '', '/');
            document.dispatchEvent(new Event('yt-navigate-finish'));
            await next();
            const removed = !button.isConnected;
            history.replaceState(null, '', '/watch?v=BaW_jenozKc');
            document.dispatchEvent(new Event('yt-navigate-finish'));
            await next();
            return {placed, styled, removed, restored: loop.nextElementSibling === button};
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Bool]
        #expect(checks == ["placed": true, "styled": true, "removed": true, "restored": true])
        #expect(replies.received == 0)
    }

    private final class DownloadMessages: NSObject, WKScriptMessageHandlerWithReply {
        var received = 0

        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
        ) async -> (Any?, String?) {
            received += 1
            return (nil, nil)
        }
    }
}
