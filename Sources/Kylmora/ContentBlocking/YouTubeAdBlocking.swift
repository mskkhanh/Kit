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
        // No #player-ads or #masthead-ad: YouTube plants hidden elements with
        // those ids and treats a display:none on them as an ad blocker.
        selector: """
            #watch7-sidebar-ads, ytd-action-companion-ad-renderer, ytd-companion-slot-renderer,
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
            recoverFromEnforcement(player);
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

        // JSON.parse stays untouched: YouTube parses a made-up player response
        // with adPlacements and playerAds and enforces if the result differs.
        const responseJSON = Response.prototype.json;
        Response.prototype.json = function (...args) {
            const result = Reflect.apply(responseJSON, this, args);
            const url = this.url;
            if (!url || !url.startsWith(location.origin + '/')) return result;
            const path = new URL(url).pathname;
            if (!['/youtubei/v1/player', '/youtubei/v1/get_watch', '/youtubei/v1/browse'].includes(path)) return result;
            return result.then(cleanResponse);
        };

        // YouTube now refuses playback ("Ad blockers violate YouTube's Terms of
        // Service") when a page strips the ads it was served. Ask the player
        // endpoint for the ad-free variants that channel pages and embeds get,
        // and move to the next variant if YouTube still enforces.
        const embedded = location.pathname.startsWith('/embed/');
        const variants = embedded ? ['channel', 'eafg'] : ['channel', 'oaeb', 'eafg'];
        let variant = 0;
        let sent = -1;
        const stringify = JSON.stringify;
        function isPremium() {
            return document.getElementById('masthead')?.getAttribute('logo-type') === 'YOUTUBE_PREMIUM_LOGO';
        }
        function tagPlayerRequest(body) {
            if (!body || typeof body !== 'object' || !body.playbackContext?.contentPlaybackContext ||
                !(body.attestationRequest || body.serializedThirdPartyEmbedConfig) ||
                variant >= variants.length || isPremium()) return;
            const client = body.context?.client;
            switch (variants[variant]) {
            case 'channel':
                if (client && ['WEB', 'WEB_EMBEDDED_PLAYER'].includes(client.clientName)) client.clientScreen = 'CHANNEL';
                break;
            case 'oaeb': body.params = 'oAEBogYBLg'; break;
            case 'eafg': body.params = 'eAFgAQ'; break;
            }
            sent = variant;
        }
        JSON.stringify = new Proxy(stringify, {
            apply(target, self, args) {
                try { tagPlayerRequest(args[0]); } catch {}
                return Reflect.apply(target, self, args);
            }
        });

        function isEnforced(response) {
            const status = response?.playabilityStatus;
            if (status?.status !== 'UNPLAYABLE' || !status.errorScreen ||
                status.errorScreen.playerErrorMessageRenderer?.playerCaptchaViewModel) return false;
            return Reflect.apply(stringify, JSON, [status.errorScreen]).includes('support.google.com/youtube/answer/3037019');
        }
        let reloading;
        function recoverFromEnforcement(response) {
            if (reloading || variant >= variants.length || !isEnforced(response)) return;
            if (sent === variant) variant++;
            if (variant >= variants.length) return;
            const query = new URLSearchParams(location.search);
            const videoId = response.videoDetails?.videoId ?? query.get('v') ??
                (embedded ? location.pathname.split('/')[2] : undefined);
            if (!videoId) return;
            const start = response.playerConfig?.playbackStartConfig?.startSeconds ?? (parseInt(query.get('t'), 10) || 0);
            let attempts = 0;
            reloading = setInterval(() => {
                const moviePlayer = document.getElementById('movie_player');
                if (!moviePlayer?.loadVideoById && ++attempts < 100) return;
                clearInterval(reloading);
                reloading = undefined;
                moviePlayer?.loadVideoById?.(videoId, start);
            }, 100);
        }
        document.addEventListener('yt-navigate-start', () => {
            if (variant >= variants.length) { variant = 0; sent = -1; }
        });

        // Ads that still reach the player play out. Clicking Skip from script
        // (an untrusted click) or seeking an ad to its end makes the player
        // fire onAbnormalityDetected, and the page then stops the video and
        // shows "Ad blockers violate YouTube's Terms of Service".
    })();
    """
}
