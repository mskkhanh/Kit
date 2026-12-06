import Testing
import AppKit
import WebKit
@testable import Kylmora

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

@Suite("Media Controls & Picture-in-Picture (F-15)")
@MainActor
struct MediaControlsTests {

    @Test("Tab tracks media playback state and fires notifications")
    func testTabMediaState() {
        let tab = Tab(url: URL(string: "https://example.com/video")!, identity: .standard)
        #expect(!tab.isPlayingMedia)
        #expect(!tab.isPlayingAudio)
        #expect(!tab.hasPlayingVideo)
        #expect(!tab.isMuted)

        let notificationFired = Box(false)
        let token = NotificationCenter.default.addObserver(
            forName: .tabMediaStateDidChange,
            object: tab,
            queue: .main
        ) { _ in
            notificationFired.value = true
        }
        defer { NotificationCenter.default.removeObserver(token) }

        tab.setMediaState(
            isPlaying: true,
            hasAudio: true,
            hasVideo: true,
            isMuted: false,
            title: "Test Song",
            artist: "Test Artist"
        )

        #expect(tab.isPlayingMedia)
        #expect(tab.isPlayingAudio)
        #expect(tab.hasPlayingVideo)
        #expect(tab.mediaTitle == "Test Song")
        #expect(tab.mediaArtist == "Test Artist")
        #expect(notificationFired.value)

        tab.toggleMute()
        #expect(tab.isMuted)

        tab.toggleMute()
        #expect(!tab.isMuted)
    }

    @Test("Tab Picture-in-Picture state updates and notifies")
    func testTabPictureInPicture() {
        let tab = Tab(url: URL(string: "https://example.com/video")!, identity: .standard)
        #expect(!tab.isInPictureInPicture)

        let notified = Box(false)
        let token = NotificationCenter.default.addObserver(
            forName: .tabMediaStateDidChange,
            object: tab,
            queue: .main
        ) { _ in
            notified.value = true
        }
        defer { NotificationCenter.default.removeObserver(token) }

        tab.setPictureInPicture(true)
        #expect(tab.isInPictureInPicture)
        #expect(notified.value)

        tab.setPictureInPicture(false)
        #expect(!tab.isInPictureInPicture)
    }



    @Test("Closing a Facebook Reel stops its media without pausing the feed", arguments: ["remove", "hide", "leave"])
    func dismissesFacebookReel(method: String) async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        SitePolicy().attach(configuration.userContentController)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let url = try #require(URL(string: "https://www.facebook.com/"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html>
            <audio id="feed" loop></audio>
            <div id="viewer" role="dialog"><video id="reel" loop></video></div>
            """)
        let ready = "!!document.getElementById('reel')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)

        _ = try await view.callAsyncJavaScript("""
            function startPlayer(media) {
                let paused = false;
                Object.defineProperty(media, 'paused', {get: () => paused});
                media.pause = () => {
                    paused = true;
                    media.dispatchEvent(new Event('pause'));
                };
                media.dispatchEvent(new Event('play'));
            }
            const viewer = document.getElementById('viewer');
            const reel = document.getElementById('reel');
            window.reelForTest = reel;
            startPlayer(document.getElementById('feed'));
            if (method === 'leave') {
                document.body.append(reel);
                history.pushState({}, '', '/reel/123');
            }
            startPlayer(reel);
            if (method === 'remove') viewer.remove();
            if (method === 'hide') viewer.style.display = 'none';
            if (method === 'leave') history.back();
            """, arguments: ["method": method], in: nil, contentWorld: .page)
        let reelPaused = "window.reelForTest.paused"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(reelPaused) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await view.evaluateJavaScript(reelPaused) as? Bool == true)
        #expect(try await view.evaluateJavaScript("document.getElementById('feed').paused") as? Bool == false)
    }

    @Test("Command catalog includes Picture in Picture and Mute commands")
    func testCommandCatalogMediaCommands() {
        let pip = CommandCatalog.all.first { $0.id == "pip-video" }
        #expect(pip != nil)
        #expect(pip?.shortcut == "⌥⌘P")

        let mute = CommandCatalog.all.first { $0.id == "toggle-mute-tab" }
        #expect(mute != nil)
    }
}
