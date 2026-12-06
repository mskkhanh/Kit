import AppKit
import Testing
import WebKit
@testable import Kylmora

@Suite("Background playback")
@MainActor
struct BackgroundPlaybackTests {
    @Test("Audio continues after switching tabs and pauses when its tab closes")
    func audioContinuesUntilTabCloses() async throws {
        let session = TestSession.make().0
        let controller = BrowserWindowController(session: session)
        let window = try #require(controller.window)
        defer { window.orderOut(nil) }

        let playing = try #require(session.activeTab)
        let webView = playing.webView()
        window.orderFront(nil)
        webView.loadHTMLString("""
            <audio id="player" loop></audio>
            <script>
            const bytes = new Uint8Array(32044);
            const wav = new DataView(bytes.buffer);
            bytes.set(new TextEncoder().encode('RIFF'), 0);
            wav.setUint32(4, 32036, true);
            bytes.set(new TextEncoder().encode('WAVEfmt '), 8);
            wav.setUint32(16, 16, true);
            wav.setUint16(20, 1, true);
            wav.setUint16(22, 1, true);
            wav.setUint32(24, 8000, true);
            wav.setUint32(28, 8000, true);
            wav.setUint16(32, 1, true);
            wav.setUint16(34, 8, true);
            bytes.set(new TextEncoder().encode('data'), 36);
            wav.setUint32(40, 32000, true);
            bytes.fill(128, 44);
            player.src = 'data:audio/wav;base64,' + btoa(String.fromCharCode(...bytes));
            </script>
            """, baseURL: nil)
        for _ in 0..<40 {
            if (try? await webView.evaluateJavaScript("document.querySelector('#player')?.readyState ?? 0") as? Int) ?? 0 >= 2 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        _ = try await webView.callAsyncJavaScript("await player.play(); return !player.paused",
                                                  arguments: [:], in: nil, contentWorld: .page)
        let otherTab = session.newTab(url: URL(string: "about:blank")!)
        #expect(session.activeTab === otherTab)
        let before = try await webView.evaluateJavaScript("player.currentTime") as? Double ?? 0
        var advanced = false
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(100))
            let current = try await webView.evaluateJavaScript("player.currentTime") as? Double ?? 0
            if current != before {
                advanced = true
                break
            }
        }
        let paused = try await webView.evaluateJavaScript("player.paused") as? Bool
        #expect(paused == false)
        #expect(advanced)

        #expect(session.closeTab(playing))
        for _ in 0..<40 {
            if (try? await webView.evaluateJavaScript("player.paused") as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(try await webView.evaluateJavaScript("player.paused") as? Bool == true)
    }

    @Test("Idle and memory-pressure sweeps preserve a tab playing media")
    func playingTabStaysLoaded() {
        let session = TestSession.make().0
        let playing = session.activeTab!
        _ = playing.webView()
        playing.setMediaState(isPlaying: true, hasAudio: true, hasVideo: false, isMuted: false, title: "", artist: "")
        _ = session.newTab()
        let chosen = TabSuspension.candidates(among: session.allTabs, protecting: session.visibleTabIDs,
                                             idleThreshold: 0, trigger: .memoryCritical)
        #expect(!chosen.contains { $0 === playing })
    }
}
