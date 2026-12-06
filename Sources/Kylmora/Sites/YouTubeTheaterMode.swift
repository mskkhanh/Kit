/// Extends YouTube's own Theater mode to the window viewport without reparenting its player.
enum YouTubeTheaterMode {
    static let messageName = "kylmoraYouTubeTheater"
    static let source = #"""
    (() => {
        if (!['youtube.com', 'www.youtube.com', 'm.youtube.com'].includes(location.hostname)) return;
        if (document.getElementById('kylmora-youtube-theater-style')) return;

        const style = document.createElement('style');
        style.id = 'kylmora-youtube-theater-style';
        style.textContent = `
            html[data-kit-theater],
            html[data-kit-theater] body {
                background: #000 !important;
                overflow: hidden !important;
                overscroll-behavior: none;
            }
            html[data-kit-theater] [data-kit-theater-ancestor] {
                transform: none !important;
                filter: none !important;
                backdrop-filter: none !important;
                contain: none !important;
                content-visibility: visible !important;
                will-change: auto !important;
            }
            html[data-kit-theater] [data-kit-theater-ancestor] > :not([data-kit-theater-ancestor], [data-kit-theater-player]) {
                display: none !important;
            }
            html[data-kit-theater] [data-kit-theater-player] {
                position: fixed !important;
                inset: 0 !important;
                width: 100vw !important;
                height: 100dvh !important;
                max-width: none !important;
                max-height: none !important;
                z-index: 2147483647 !important;
                background: #000 !important;
                border-radius: 0 !important;
                overflow: hidden !important;
            }
            html[data-kit-theater] [data-kit-theater-player] .html5-video-container {
                position: absolute !important;
                inset: 0 !important;
                width: 100% !important;
                height: 100% !important;
            }
            html[data-kit-theater] [data-kit-theater-player] video.html5-main-video {
                position: absolute !important;
                inset: 0 !important;
                width: 100% !important;
                height: 100% !important;
                object-fit: contain !important;
                transform: none !important;
            }
            html[data-kit-theater] [data-kit-theater-player] :is(.ytp-cards-teaser, .ytp-watermark, .ytp-chrome-top) {
                display: none !important;
            }
        `;
        (document.head || document.documentElement).append(style);

        let watch;
        let candidate;
        let activePlayer;
        let ancestors = [];
        let queued = false;
        const modeObserver = new MutationObserver(schedule);
        const playerObserver = new MutationObserver(schedule);

        function schedule() {
            if (queued) return;
            queued = true;
            queueMicrotask(() => {
                queued = false;
                update();
            });
        }

        function update() {
            const nextWatch = location.pathname === '/watch'
                ? document.querySelector('ytd-watch-flexy:not([hidden]), ytd-watch-grid:not([hidden])')
                : null;
            if (nextWatch !== watch) {
                watch = nextWatch;
                modeObserver.disconnect();
                if (watch) modeObserver.observe(watch, {attributes: true, attributeFilter: ['theater', 'fullscreen', 'hidden']});
            }
            const player = watch?.querySelector('#movie_player');
            if (candidate !== player) {
                candidate = player;
                playerObserver.disconnect();
                if (player) playerObserver.observe(player, {attributes: true, attributeFilter: ['class']});
            }
            const enabled = !!player && watch.hasAttribute('theater') &&
                !document.fullscreenElement && !document.webkitFullscreenElement && !player.classList.contains('ytp-fullscreen');
            const nextPlayer = enabled ? player : null;
            const path = [];
            for (let node = nextPlayer?.parentElement; node && node !== document.documentElement; node = node.parentElement) {
                path.push(node);
            }
            if (activePlayer === nextPlayer && path.length === ancestors.length &&
                path.every((node, index) => node === ancestors[index])) return;

            const wasEnabled = !!activePlayer;
            activePlayer?.removeAttribute('data-kit-theater-player');
            for (const node of ancestors) node.removeAttribute('data-kit-theater-ancestor');
            activePlayer = nextPlayer;
            ancestors = path;
            for (const node of ancestors) node.setAttribute('data-kit-theater-ancestor', '');
            activePlayer?.setAttribute('data-kit-theater-player', '');
            document.documentElement.toggleAttribute('data-kit-theater', enabled);
            if (enabled !== wasEnabled) {
                window.webkit?.messageHandlers?.kylmoraYouTubeTheater?.postMessage(enabled).catch(() => {});
            }
            requestAnimationFrame(() => window.dispatchEvent(new Event('resize')));
        }

        new MutationObserver(schedule).observe(document.body, {childList: true, subtree: true});
        document.addEventListener('yt-navigate-finish', schedule);
        document.addEventListener('fullscreenchange', schedule);
        document.addEventListener('webkitfullscreenchange', schedule);
        window.addEventListener('popstate', schedule);
        document.addEventListener('keydown', event => {
            if (!activePlayer || event.key !== 'Escape' || event.defaultPrevented) return;
            const control = activePlayer.querySelector('.ytp-size-button');
            if (!control) return;
            event.preventDefault();
            control.click();
        });
        update();
    })();
    """#
}
