import Foundation
import Testing
import WebKit
@testable import Kylmora

@Suite("YouTube ad blocking")
@MainActor
struct YouTubeAdBlockingTests {
    @Test("Shield removes sponsored cards and video ads without tripping YouTube's ad blocker checks",
          arguments: [true, false])
    func shield(enabled: Bool) async throws {
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=fixture"))
        let view = try await makeView(at: url, enabled: enabled)
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html><head><script>
            var ytInitialPlayerResponse = { videoDetails: {videoId: 'fixture'}, adPlacements: [{}], adSlots: [{}] };
            window.later = JSON.parse('{"playerResponse":{"streamingData":{"formats":[]},"playerAds":[{}]}}');
            window.bait = JSON.parse('{"adPlacements":true,"playerAds":true,"playerResponse":{"adPlacements":true,"playerAds":true}}');
            window.unrelated = JSON.parse('{"adSlots":[{}],"title":"Keep this"}');
            window.skips = 0;
            </script></head>
            <div id="movie_player" class="ad-showing"><video></video>
                <button class="ytp-ad-skip-button-modern" onclick="window.skips++">Skip ad</button>
                <div class="ytp-chrome-bottom">Pause and seek</div>
            </div>
            <aside id="secondary">
                <ytd-action-companion-ad-renderer style="display:block">
                    Sponsored
                </ytd-action-companion-ad-renderer>
                <ytd-playlist-panel-renderer style="display:block">Playlist</ytd-playlist-panel-renderer>
                <ytd-live-chat-frame style="display:block">Chat replay</ytd-live-chat-frame>
            </aside>
            <div id="player-ads"></div>
            <div class="ytd-two-column-browse-results-renderer">
                <ytd-rich-grid-renderer><div id="masthead-ad" class="ytd-rich-grid-renderer"></div></ytd-rich-grid-renderer>
            </div>
            """)
        let ready = "document.readyState === 'complete' && !!document.querySelector('ytd-live-chat-frame')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
        let checks = try await view.callAsyncJavaScript("""
            const later = new Response('{"videoDetails":{"videoId":"next"},"adSlots":[{}]}');
            Object.defineProperty(later, 'url', {value: location.origin + '/youtubei/v1/player?prettyPrint=false'});
            const parsed = await later.json();
            const hidden = selector => getComputedStyle(document.querySelector(selector)).display === 'none';
            return {
                initial: !('adPlacements' in ytInitialPlayerResponse) && !('adSlots' in ytInitialPlayerResponse),
                // YouTube enforces when JSON.parse, its bait elements or a
                // scripted Skip click show an ad blocker at work.
                untouched: 'playerAds' in window.later.playerResponse && window.bait.adPlacements === true
                    && window.bait.playerResponse.playerAds === true
                    && !hidden('#player-ads') && !hidden('#masthead-ad') && window.skips === 0,
                fetch: !('adSlots' in parsed),
                adHidden: hidden('ytd-action-companion-ad-renderer'),
                remaining: window.unrelated.adSlots.length === 1 && ytInitialPlayerResponse.videoDetails.videoId === 'fixture'
                    && parsed.videoDetails.videoId === 'next' && !hidden('.ytp-chrome-bottom')
                    && !hidden('ytd-playlist-panel-renderer') && !hidden('ytd-live-chat-frame')
            };
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Bool]
        #expect(checks == [
            "initial": enabled, "untouched": true, "fetch": enabled, "adHidden": enabled,
            "remaining": true
        ])
    }

    @Test("The home feed closes ad gaps and preserves videos, Mixes and continuation items",
          arguments: [true, false])
    func homeFeed(enabled: Bool) async throws {
        let url = try #require(URL(string: "https://www.youtube.com/"))
        let view = try await makeView(at: url, enabled: enabled)
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html><head>
            <style>
                #grid {display: flex; flex-wrap: wrap; width: 300px}
                ytd-rich-item-renderer {flex: 0 0 100px; height: 80px}
            </style>
            <script>
                window.feedItems = [
                    {richItemRenderer: {content: {adSlotRenderer: {}}}},
                    {richItemRenderer: {content: {videoRenderer: {videoId: 'video'}}}},
                    {richItemRenderer: {content: {lockupViewModel: {contentId: 'mix'}}}},
                    {continuationItemRenderer: {}},
                ];
                var ytInitialData = {contents: {twoColumnBrowseResultsRenderer: {tabs: [
                    {tabRenderer: {content: {richGridRenderer: {contents: window.feedItems}}}}
                ]}}};
            </script></head>
            <div id="grid">
                <ytd-rich-item-renderer id="ad"><div id="content"><ytd-ad-slot-renderer></ytd-ad-slot-renderer></div></ytd-rich-item-renderer>
                <ytd-rich-item-renderer id="video"><ytd-rich-grid-media>Video</ytd-rich-grid-media></ytd-rich-item-renderer>
                <ytd-rich-item-renderer id="mix"><yt-lockup-view-model>Mix</yt-lockup-view-model></ytd-rich-item-renderer>
            </div>
            """)
        let ready = "document.readyState === 'complete' && !!document.getElementById('grid')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
        let checks = try await view.callAsyncJavaScript("""
            const grid = document.getElementById('grid');
            grid.insertAdjacentHTML('beforeend', `
                <ytd-rich-item-renderer id="late-ad"><ytd-in-feed-ad-layout-renderer></ytd-in-feed-ad-layout-renderer></ytd-rich-item-renderer>
                <ytd-rich-item-renderer id="next">More video</ytd-rich-item-renderer>
            `);
            const cell = id => document.getElementById(id).getBoundingClientRect();
            const home = ytInitialData.contents.twoColumnBrowseResultsRenderer.tabs[0].tabRenderer.content.richGridRenderer.contents;
            const action = {appendContinuationItemsAction: {continuationItems: window.feedItems}};
            const response = new Response(JSON.stringify({onResponseReceivedActions: [action]}));
            Object.defineProperty(response, 'url', {value: location.origin + '/youtubei/v1/browse?prettyPrint=false'});
            const next = (await response.json()).onResponseReceivedActions[0].appendContinuationItemsAction.continuationItems;
            return {
                noFirstSlot: cell('ad').width === 0,
                noLateSlot: cell('late-ad').width === 0,
                filled: ['video', 'mix', 'next'].every((id, index) =>
                    cell(id).top === cell('video').top && cell(id).left === grid.getBoundingClientRect().left + index * 100),
                initialPruned: home.length === 3,
                continuationPruned: next.length === 3,
                preserved: [home, next].every(items => items.slice(-3)[0].richItemRenderer.content.videoRenderer.videoId === 'video'
                    && items.slice(-3)[1].richItemRenderer.content.lockupViewModel.contentId === 'mix'
                    && !!items.at(-1).continuationItemRenderer)
            };
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Bool]
        #expect(checks == [
            "noFirstSlot": enabled, "noLateSlot": enabled, "filled": enabled,
            "initialPruned": enabled, "continuationPruned": enabled, "preserved": true
        ])
    }

    @Test("Player requests ask for the ad-free variant and step on when YouTube enforces",
          arguments: [true, false])
    func enforcement(enabled: Bool) async throws {
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=fixture"))
        let view = try await makeView(at: url, enabled: enabled)
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html><div id="movie_player"></div>
            <script>
            window.loads = [];
            document.getElementById('movie_player').loadVideoById = (id, start) => window.loads.push(id);
            </script>
            """)
        let ready = "document.readyState === 'complete' && !!window.loads"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let checks = try await view.callAsyncJavaScript("""
            const request = () => JSON.parse(JSON.stringify({context: {client: {clientName: 'WEB'}},
                playbackContext: {contentPlaybackContext: {}}, attestationRequest: {}}));
            const first = request();
            const enforced = new Response(JSON.stringify({videoDetails: {videoId: 'fixture'}, playabilityStatus: {status: 'UNPLAYABLE',
                errorScreen: {url: 'https://support.google.com/youtube/answer/3037019'}}}));
            Object.defineProperty(enforced, 'url', {value: location.origin + '/youtubei/v1/player?prettyPrint=false'});
            await enforced.json();
            await new Promise(resolve => setTimeout(resolve, 300));
            const second = request();
            return {
                channel: first.context.client.clientScreen === 'CHANNEL',
                reloaded: window.loads.length === 1 && window.loads[0] === 'fixture',
                nextVariant: second.params === 'oAEBogYBLg' && !second.context.client.clientScreen
            };
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Bool]
        #expect(checks == ["channel": enabled, "reloaded": enabled, "nextVariant": enabled])
    }

    private func makeView(at url: URL, enabled: Bool) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        if enabled {
            let data = try JSONSerialization.data(withJSONObject: ContentBlocker.siteAdRules.map(\.json))
            let rules = try await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "kit-youtube-ad-test-\(UUID())",
                encodedContentRuleList: String(decoding: data, as: UTF8.self)
            )
            config.userContentController.add(try #require(rules))
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
        let settings = SiteSettings(file: file)
        if !enabled { settings.update { $0.set("off", for: "youtube.com", in: .contentBlockers) } }
        defer { try? FileManager.default.removeItem(at: file) }
        SitePolicy(settings: settings).apply(for: url, to: config.userContentController)
        return WKWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 420), configuration: config)
    }
}
