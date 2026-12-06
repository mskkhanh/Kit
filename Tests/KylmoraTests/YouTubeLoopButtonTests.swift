import Foundation
import Testing
import WebKit
@testable import Kylmora

@Suite("YouTube Loop button")
@MainActor
struct YouTubeLoopButtonTests {
    @Test("Loop is beside the action buttons and controls only the current video")
    func loopState() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        SitePolicy().attach(config.userContentController)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=first"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html>
            <html dark>
            <div id="movie_player"><video class="html5-main-video"></video></div>
            <ytd-watch-metadata><div id="actions"><div id="top-level-buttons-computed">
                <button id="like">Like</button><button>Share</button>
            </div></div></ytd-watch-metadata>
            """)
        let ready = "!!document.getElementById('kylmora-youtube-loop')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
        let checks = try await view.callAsyncJavaScript("""
            const next = () => new Promise(resolve => setTimeout(resolve, 10));
            const button = document.getElementById('kylmora-youtube-loop');
            const rail = document.getElementById('top-level-buttons-computed');
            const player = document.getElementById('movie_player');
            const initial = player.querySelector('video');
            const value = () => button.getAttribute('aria-pressed');
            const placed = button.nextElementSibling.id === 'like';
            const background = getComputedStyle(button).backgroundColor;
            const icon = button.querySelector('.loop-check');
            const normalStyle = background === 'rgba(255, 255, 255, 0.1)' &&
                getComputedStyle(button).color === 'rgb(241, 241, 241)' && getComputedStyle(icon).display === 'none';
            button.click();
            const enabled = initial.loop && value() === 'true';
            const activeStyle = getComputedStyle(button).backgroundColor === background &&
                getComputedStyle(icon).display !== 'none';
            initial.loop = false;
            await next();
            const reflectsMenu = value() === 'false';
            button.click();
            player.classList.add('ad-showing');
            await next();
            const suspendsForAd = button.disabled && !initial.loop;
            player.classList.remove('ad-showing');
            await next();
            const resumesAfterAd = !button.disabled && initial.loop;
            const replacement = initial.cloneNode(false);
            replacement.loop = false;
            initial.replaceWith(replacement);
            await next();
            const survivesReplacement = replacement.loop && value() === 'true';
            history.replaceState(null, '', '/watch?v=second');
            document.dispatchEvent(new Event('yt-navigate-finish'));
            await next();
            const secondStartsOff = !replacement.loop && value() === 'false';
            button.click();
            button.click();
            const togglesOff = !replacement.loop && value() === 'false';
            history.replaceState(null, '', '/');
            document.dispatchEvent(new Event('yt-navigate-finish'));
            await next();
            return {placed, enabled, normalStyle, activeStyle, reflectsMenu, suspendsForAd, resumesAfterAd, survivesReplacement,
                secondStartsOff, togglesOff, removed: !button.isConnected && rail.firstElementChild.id === 'like'};
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Bool]
        #expect(checks == [
            "placed": true, "enabled": true, "normalStyle": true, "activeStyle": true,
            "reflectsMenu": true, "suspendsForAd": true, "resumesAfterAd": true,
            "survivesReplacement": true, "secondStartsOff": true, "togglesOff": true, "removed": true
        ])
    }

    @Test("Hover sets a validated time range and the main button still toggles the entire video")
    func loopRange() async throws {
        let policy = SitePolicy()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        policy.attach(configuration.userContentController)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=segment"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html>
            <div id="movie_player"><video class="html5-main-video"></video></div>
            <ytd-watch-metadata><div id="top-level-buttons"><button>Like</button></div></ytd-watch-metadata>
            """)
        let ready = "!!document.getElementById('kylmora-youtube-loop')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let checks = try await view.callAsyncJavaScript("""
            const next = () => new Promise(resolve => setTimeout(resolve, 10));
            const button = document.getElementById('kylmora-youtube-loop');
            const player = document.getElementById('movie_player');
            const video = player.querySelector('video');
            let duration = 180.75;
            Object.defineProperty(video, 'duration', {get: () => duration});
            Object.defineProperty(video, 'currentTime', {value: 0, writable: true});
            video.dispatchEvent(new Event('durationchange'));
            button.dispatchEvent(new PointerEvent('pointerenter'));
            const form = document.getElementById('kylmora-youtube-loop-range');
            const hover = !form.hidden;
            const showsDuration = form.elements.end.placeholder === '3:00';
            form.elements.start.value = '1';
            form.elements.end.value = '0:50';
            form.requestSubmit();
            const rejectsInvalid = !form.querySelector('.loop-error').hidden && video.currentTime === 0;
            form.elements.end.value = '1:30';
            form.requestSubmit();
            const segment = form.hidden && video.currentTime === 60 && !video.loop && button.hasAttribute('data-range-active');
            video.currentTime = 90.1;
            video.dispatchEvent(new Event('timeupdate'));
            const wraps = video.currentTime === 60;
            player.classList.add('ad-showing');
            await next();
            video.currentTime = 0;
            video.dispatchEvent(new Event('timeupdate'));
            const adUnaffected = video.currentTime === 0;
            player.classList.remove('ad-showing');
            await next();
            const resumes = video.currentTime === 60;
            button.click();
            const full = video.loop && button.getAttribute('aria-pressed') === 'true' && !button.hasAttribute('data-range-active');
            button.click();
            const off = !video.loop && button.getAttribute('aria-pressed') === 'false';
            button.dispatchEvent(new KeyboardEvent('keydown', {key:'ArrowDown'}));
            const viaKeyboard = document.activeElement === form.elements.start;
            form.elements.start.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape', bubbles:true}));
            const escapes = form.hidden;
            button.dispatchEvent(new PointerEvent('pointerenter'));
            form.elements.end.value = '';
            form.requestSubmit();
            const blankEndWorks = form.hidden && button.hasAttribute('data-range-active') && video.currentTime === 60;
            video.currentTime = 180.2;
            video.dispatchEvent(new Event('timeupdate'));
            const usesFullDuration = video.currentTime === 180.2;
            video.currentTime = duration;
            video.dispatchEvent(new Event('timeupdate'));
            const wrapsAtDuration = video.currentTime === 60;
            duration = 3723;
            video.dispatchEvent(new Event('durationchange'));
            const supportsHours = form.elements.end.placeholder === '1:02:03';
            return {hover, showsDuration, rejectsInvalid, segment, wraps, adUnaffected, resumes, full, off, viaKeyboard,
                escapes, blankEndWorks, usesFullDuration, wrapsAtDuration, supportsHours};
            """, arguments: [:], in: nil, contentWorld: .defaultClient) as? [String: Bool]
        #expect(checks == [
            "hover": true, "showsDuration": true, "rejectsInvalid": true, "segment": true, "wraps": true, "adUnaffected": true,
            "resumes": true, "full": true, "off": true, "viaKeyboard": true, "escapes": true, "blankEndWorks": true,
            "usesFullDuration": true, "wrapsAtDuration": true, "supportsHours": true
        ])
    }

    @Test("Each video restores its own segment in a new WebKit session and can forget it")
    func restoresSavedRanges() async throws {
        let suite = "kit.youtube-loop-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let ranges = YouTubeLoopRanges(defaults: defaults)
        let first = try await loadVideo("first", defaults: defaults)
        try await saveRange(in: first, start: "0:30", end: "1:30")
        try await waitFor { ranges.segment(for: "first") != nil }
        #expect(ranges.segment(for: "first") == .init(start: 30, end: 90))

        let second = try await loadVideo("second", defaults: defaults)
        try await saveRange(in: second, start: "0:12", end: "")
        try await waitFor { ranges.segment(for: "second") != nil }
        #expect(ranges.segment(for: "second") == .init(start: 12, end: nil))

        let reopened = try await loadVideo("first", defaults: defaults)
        try await waitFor { (try? await self.evaluate("button.hasAttribute('data-range-active')", in: reopened) as? Bool) == true }
        let restored = try await evaluate("""
            button.dispatchEvent(new PointerEvent('pointerenter'));
            const form = document.getElementById('kylmora-youtube-loop-range');
            const fields = [form.elements.start.value, form.elements.end.value];
            video.currentTime = 91;
            video.dispatchEvent(new Event('timeupdate'));
            return {fields, time: video.currentTime, active: button.hasAttribute('data-range-active')};
            """, in: reopened, statements: true) as? [String: Any]
        #expect(restored?["fields"] as? [String] == ["0:30", "1:30"])
        #expect(restored?["time"] as? Int == 30)
        #expect(restored?["active"] as? Bool == true)
        #expect(try await reopened.evaluateJavaScript(
            "!!window.webkit?.messageHandlers?.kylmoraYouTubeLoopRange"
        ) as? Bool == false)

        _ = try await evaluate("""
            button.click();
            history.replaceState(null, '', '/watch?v=second');
            document.dispatchEvent(new Event('yt-navigate-finish'));
            """, in: reopened, statements: true)
        try await waitFor {
            (try? await self.evaluate("document.querySelector('[name=start]').value", in: reopened) as? String) == "0:12"
        }
        let end = try await evaluate("document.querySelector('[name=end]').value", in: reopened) as? String
        #expect(end == "")
        _ = try await evaluate("document.querySelector('[data-clear-range]').click()", in: reopened, statements: true)
        try await waitFor { ranges.segment(for: "second") == nil }
        #expect(ranges.segment(for: "first") == .init(start: 30, end: 90))
        let cleared = try await loadVideo("second", defaults: defaults)
        #expect(try await evaluate("button.hasAttribute('data-range-active')", in: cleared) as? Bool == false)
    }

    @Test("Private YouTube sessions keep their edits out of the saved ranges")
    func privateLoopDoesNotChangeSavedRange() async throws {
        let suite = "kit.youtube-private-loop-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let ranges = YouTubeLoopRanges(defaults: defaults)
        ranges.set(.init(start: 30, end: 90), for: "first")
        let view = try await loadVideo("first", defaults: defaults, isPrivate: true)
        let response = try await evaluate("""
            const stored = await window.webkit.messageHandlers.kylmoraYouTubeLoopRange.postMessage({
                operation: 'load', videoID: 'first'
            });
            return stored != null;
            """, in: view, statements: true) as? Bool
        #expect(response == false)
        try await saveRange(in: view, start: "0:15", end: "0:45")
        #expect(try await evaluate("button.hasAttribute('data-range-active')", in: view) as? Bool == true)
        #expect(ranges.segment(for: "first") == .init(start: 30, end: 90))
    }

    private func loadVideo(_ id: String, defaults: UserDefaults, isPrivate: Bool = false) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isPrivate ? .nonPersistent() : .default()
        SitePolicy(youtubeLoopRanges: YouTubeLoopRanges(defaults: defaults)).attach(configuration.userContentController)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=\(id)"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html>
            <div id="movie_player"><video class="html5-main-video"></video></div>
            <ytd-watch-metadata><div id="top-level-buttons"><button>Like</button></div></ytd-watch-metadata>
            """)
        try await waitFor { (try? await view.evaluateJavaScript("!!document.querySelector('#kylmora-youtube-loop')") as? Bool) == true }
        _ = try await evaluate("""
            Object.defineProperty(video, 'duration', {value: 180.5});
            Object.defineProperty(video, 'currentTime', {value: 0, writable: true});
            video.dispatchEvent(new Event('durationchange'));
            """, in: view, statements: true)
        return view
    }

    private func saveRange(in view: WKWebView, start: String, end: String) async throws {
        let saved = try await view.callAsyncJavaScript("""
            const button = document.getElementById('kylmora-youtube-loop');
            button.dispatchEvent(new PointerEvent('pointerenter'));
            const form = document.getElementById('kylmora-youtube-loop-range');
            form.elements.start.value = start;
            form.elements.end.value = end;
            form.requestSubmit();
            return form.hidden && button.hasAttribute('data-range-active');
            """, arguments: ["start": start, "end": end], in: nil, contentWorld: .defaultClient) as? Bool
        try #require(saved == true)
    }

    private func evaluate(_ script: String, in view: WKWebView, statements: Bool = false) async throws -> Any? {
        let setup = """
            const button = document.getElementById('kylmora-youtube-loop');
            const video = document.querySelector('#movie_player video');
            """
        return try await view.callAsyncJavaScript(setup + "\n" + (statements ? script : "return " + script),
                                                  arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    private func waitFor(_ condition: () async -> Bool, at source: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<100 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        let ready = await condition()
        try #require(ready, "Timed out waiting for the loop state", sourceLocation: source)
    }
}
