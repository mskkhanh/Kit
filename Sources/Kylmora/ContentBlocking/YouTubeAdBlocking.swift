/// Targets YouTube's ad renderers and player metadata without blocking its video CDN.
enum YouTubeAdBlocking {
    static let hosts = ["youtube.com", "www.youtube.com", "m.youtube.com"]

    private static let feedAdRenderers = """
        :is(ytd-ad-slot-renderer, ytd-display-ad-renderer, ytd-in-feed-ad-layout-renderer,
            ytd-promoted-video-renderer, ytd-promoted-sparkles-web-renderer, ytm-ad-slot-renderer,
            ytm-promoted-sparkles-web-renderer)
        """

    static let cosmeticRule = AdblockRuleConverter.Rule(
        urlFilter: ".*",
        ifDomain: hosts,
        actionType: "css-display-none",
        selector: """
            #masthead-ad, #player-ads, #watch7-sidebar-ads,
            ytd-action-companion-ad-renderer, ytd-companion-slot-renderer,
            ytd-promoted-sparkles-text-search-renderer, \(feedAdRenderers),
            :is(ytd-rich-item-renderer, ytm-rich-item-renderer):has(
                > \(feedAdRenderers), > #content > \(feedAdRenderers)
            ),
            #movie_player :is(.ytp-ad-image-overlay, .ytp-ad-text-overlay)
            """
    )

    static let blockingScript = """
    (function () {
        if (![\(hosts.map { "'\($0)'" }.joined(separator: ", "))].includes(location.hostname)) return;

        const adFields = ['playerAds', 'adPlacements', 'adSlots'];
        function stripPlayerAds(player) {
            if (!player || typeof player !== 'object' ||
                !(player.playabilityStatus || player.videoDetails || player.streamingData)) return;
            for (const field of adFields) {
                if (Object.hasOwn(player, field)) Reflect.deleteProperty(player, field);
            }
        }
        function cleanResponse(response) {
            stripPlayerAds(response);
            stripPlayerAds(response?.playerResponse);
            if (location.pathname === '/') cleanFeed(response);
            return response;
        }

        const feedAdFields = ['adSlotRenderer', 'displayAdRenderer', 'inFeedAdLayoutRenderer',
            'promotedVideoRenderer', 'promotedSparklesWebRenderer'];
        function isFeedAd(item) {
            const content = item?.richItemRenderer?.content;
            return feedAdFields.some(field => item && (Object.hasOwn(item, field) ||
                (content && Object.hasOwn(content, field))));
        }
        function cleanFeed(response) {
            // Remove ad entries before YouTube allocates grid cells or groups them into rows.
            const tabs = response?.contents?.twoColumnBrowseResultsRenderer?.tabs;
            if (Array.isArray(tabs)) {
                for (const tab of tabs) {
                    const grid = tab?.tabRenderer?.content?.richGridRenderer;
                    if (Array.isArray(grid?.contents)) grid.contents = grid.contents.filter(item => !isFeedAd(item));
                }
            }
            for (const commands of [response?.onResponseReceivedActions, response?.onResponseReceivedEndpoints,
                                    response?.onResponseReceivedCommands]) {
                if (!Array.isArray(commands)) continue;
                for (const command of commands) {
                    const batch = command?.appendContinuationItemsAction ?? command?.reloadContinuationItemsCommand;
                    if (Array.isArray(batch?.continuationItems)) {
                        batch.continuationItems = batch.continuationItems.filter(item => !isFeedAd(item));
                    }
                }
            }
            return response;
        }

        function interceptInitialData(key, clean) {
            const original = Object.getOwnPropertyDescriptor(window, key);
            if (original && (!original.configurable || !original.writable)) return;
            let initial = clean(original?.value);
            Object.defineProperty(window, key, {
                configurable: true,
                enumerable: original?.enumerable ?? true,
                get: () => initial,
                set: value => { initial = clean(value); }
            });
        }
        interceptInitialData('ytInitialPlayerResponse', cleanResponse);
        interceptInitialData('ytInitialData', response => location.pathname === '/' ? cleanFeed(response) : response);

        const parse = JSON.parse;
        JSON.parse = function (...args) {
            return cleanResponse(Reflect.apply(parse, this, args));
        };
        const responseJSON = Response.prototype.json;
        Response.prototype.json = function (...args) {
            const result = Reflect.apply(responseJSON, this, args);
            const url = this.url;
            if (!url || !url.startsWith(location.origin + '/')) return result;
            const path = new URL(url).pathname;
            if (!['/youtubei/v1/player', '/youtubei/v1/get_watch', '/youtubei/v1/browse'].includes(path)) return result;
            return result.then(cleanResponse);
        };

        // Some ads arrive after the player is initialized. Only operate on
        // the ad-marked player and let playback advance past the seek target.
        let player;
        let clicked;
        let sought;
        function skipActiveAd() {
            if (!player?.matches('.ad-showing, .ad-interrupting')) {
                clicked = undefined;
                sought = undefined;
                return;
            }
            const button = player.querySelector(
                '.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button-container button'
            );
            if (button && !button.disabled && button.getAttribute('aria-disabled') !== 'true' &&
                button.getClientRects().length && getComputedStyle(button).visibility === 'visible') {
                if (button !== clicked) {
                    clicked = button;
                    button.click();
                }
                return;
            }
            const video = player.querySelector('video.html5-main-video') ?? player.querySelector('video');
            if (!video || video.paused || !Number.isFinite(video.duration)) return;
            const end = video.duration - 0.12;
            if (end <= video.currentTime + 0.2) return;
            if (sought?.video === video && sought.source === video.currentSrc && sought.end === end) return;
            try {
                video.currentTime = end;
                sought = {video, source: video.currentSrc, end};
            } catch {}
        }

        const changes = new MutationObserver(skipActiveAd);
        function findPlayer() {
            if (player?.isConnected) return;
            const next = document.getElementById('movie_player');
            if (!next) return;
            player = next;
            changes.disconnect();
            changes.observe(player, {
                subtree: true, childList: true, attributes: true,
                attributeFilter: ['class', 'disabled', 'aria-disabled']
            });
            skipActiveAd();
        }
        new MutationObserver(findPlayer).observe(document, {childList: true, subtree: true});
        document.addEventListener('loadedmetadata', skipActiveAd, true);
        document.addEventListener('playing', skipActiveAd, true);
        findPlayer();
    })();
    """
}
