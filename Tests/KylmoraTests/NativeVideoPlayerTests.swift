import Testing
import Foundation
import AppKit
import WebKit
@testable import Kylmora

@Suite("Native HTML5 Video Player (Vinegar-Style) (F-28)")
@MainActor
struct NativeVideoPlayerTests {

    @Test("The site's player is the default")
    func categoryConfiguration() {
        let category = SiteSettingCategory.nativeVideoPlayer
        #expect(category.title == "Native Video Player")
        #expect(category.symbolName == "play.rectangle.fill")
        #expect(category.builtInDefault == "off")
        #expect(category.options.count == 2)
        #expect(category.option("on")?.title == "Native HTML5 Controls")
        #expect(category.option("off")?.title == "Site Default Player")
    }

    @Test("SiteSettingsState resolves per-domain overrides and defaults")
    func domainOverrides() {
        var state = SiteSettingsState()
        let ytURL = URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")!
        let vimeoURL = URL(string: "https://vimeo.com/123456")!

        #expect(state.resolve(.nativeVideoPlayer, for: ytURL) == "off")
        #expect(state.resolve(.nativeVideoPlayer, for: vimeoURL) == "off")

        state.set("on", for: "vimeo.com", in: .nativeVideoPlayer)
        #expect(state.resolve(.nativeVideoPlayer, for: vimeoURL) == "on")
        #expect(state.resolve(.nativeVideoPlayer, for: ytURL) == "off")
    }

    @Test("SiteSettings policy dictionary includes nativeVideoPlayer flag")
    func policyDictionary() {
        let file = FileManager.default.temporaryDirectory.appending(path: "kit-video-policy-\(UUID().uuidString).json")
        let settings = SiteSettings(file: file)
        let ytURL = URL(string: "https://youtube.com/watch?v=abc")!
        let policy = settings.policy(for: ytURL)

        #expect(policy["nativeVideoPlayer"] == "off")
        #expect(!settings.usesNativeVideoPlayer(for: ytURL))
    }

    @Test("Navigation applies video policy before installing the player overrides")
    func navigationAppliesPlayerPolicy() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kit-video-policy-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let settings = SiteSettings(file: file)
        settings.update {
            $0.setDefault("on", for: .nativeVideoPlayer)
            $0.set("off", for: "x.com", in: .nativeVideoPlayer)
            $0.set("off", for: "youtube.com", in: .nativeVideoPlayer)
        }
        let policy = SitePolicy(settings: settings)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let controller = configuration.userContentController
        policy.attach(controller)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 440), configuration: configuration)

        for (host, expectedControls, expectedBackgroundPlayback) in [
            ("video.example", true, true), ("x.com", false, false), ("www.youtube.com", false, true)
        ] {
            let url = try #require(URL(string: "https://\(host)/watch"))
            policy.apply(for: url, to: controller)
            view.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<!doctype html><video></video>")
            let ready = "location.hostname === '\(host)' && document.readyState === 'complete'"
            for _ in 0..<100 {
                if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
            let state = try await view.evaluateJavaScript("""
                [document.querySelector('video').controls,
                 Object.prototype.hasOwnProperty.call(document, 'visibilityState')]
                """) as? [Bool]
            #expect(state == [expectedControls, expectedBackgroundPlayback], "\(host)")
        }
    }

    @Test("SiteBehaviourScripts includes nativeVideoPlayer with visibility and controls enforcement")
    func scriptContent() {
        let script = SiteBehaviourScripts.nativeVideoPlayer
        #expect(script.contains("nativeVideoPlayer"))
        #expect(script.contains("visibilityState"))
        #expect(script.contains("visibilitychange"))
        #expect(script.contains("controls = true"))
        #expect(script.contains("disablePictureInPicture = false"))
        #expect(!script.contains("ytp-skip-ad-button"))

        #expect(SiteBehaviourScripts.documentStart.contains(SiteBehaviourScripts.nativeVideoPlayer))
    }

    @Test("YouTube keeps its own player controls")
    func youTubeKeepsItsControls() {
        // Hiding the player's chrome was how the pause button, the scrubber
        // and fullscreen went missing: the native controls promised in their
        // place never stood in for them.
        let script = SiteBehaviourScripts.nativeVideoPlayer
        #expect(!script.contains("ytp-chrome-bottom"))
        #expect(!script.contains("ytp-chrome-top"))
        #expect(!script.contains("ytp-pause-overlay"))
        #expect(!script.contains("ytp-contextmenu"))

    }

    @Test("A blur is only swallowed when it is the window's own")
    func blurIsNotSwallowedForEveryField() {
        // `blur` does not bubble but does capture, so a capturing listener on
        // the window sees every field's blur too. Swallowing those took away
        // the event a search box uses to close its suggestions.
        #expect(SiteBehaviourScripts.nativeVideoPlayer.contains("e.target !== window"))
    }

    @Test("CommandCatalog registers toggle-native-video command")
    func commandPalette() {
        let command = CommandCatalog.all.first { $0.id == "toggle-native-video" }
        #expect(command != nil)
        #expect(command?.title == "Toggle Native HTML5 Video Player")
        #expect(command?.keywords.contains("vinegar") == true)
    }
}
