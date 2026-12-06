/// Stops media owned by dismissed Facebook Reels viewers.
enum FacebookReelsPlayback {
    static let source = #"""
    (() => {
        const host = location.hostname;
        if (host !== 'facebook.com' && !host.endsWith('.facebook.com')) return;

        const playing = new Map();
        const isReelsPage = () => /^\/reels?(\/|$)/.test(location.pathname);
        const mutations = new MutationObserver(records => checkPlayers(records.some(record => record.type === 'attributes')));
        const layout = new IntersectionObserver(() => checkPlayers(true));

        function watchViewer(viewer) {
            if (!viewer) return;
            mutations.observe(viewer, {attributes: true, attributeFilter: ['hidden', 'open', 'aria-hidden', 'style', 'class']});
            layout.observe(viewer);
        }

        function watchDocument() {
            mutations.observe(document.documentElement, {childList: true, subtree: true});
        }

        function forget(media) {
            const owner = playing.get(media);
            playing.delete(media);
            if (owner.visibleVideo) layout.unobserve(media);
            if (!playing.size) {
                mutations.disconnect();
                layout.disconnect();
            } else if (owner.viewer && ![...playing.values()].some(player => player.viewer === owner.viewer)) {
                layout.unobserve(owner.viewer);
                mutations.disconnect();
                watchDocument();
                for (const player of playing.values()) watchViewer(player.viewer);
            }
        }

        function isDismissed(viewer, media, checkLayout) {
            if (!viewer.contains(media) || viewer.closest('[hidden], [aria-hidden="true"]')) return true;
            if (viewer instanceof HTMLDialogElement && !viewer.open) return true;
            if (!checkLayout) return false;
            const style = getComputedStyle(viewer);
            return style.display === 'none' || style.visibility === 'hidden' ||
                (style.display !== 'contents' && !viewer.getClientRects().length);
        }

        function checkPlayers(checkLayout = false) {
            const reelsPage = isReelsPage();
            for (const [media, owner] of playing) {
                const playerHidden = checkLayout && owner.visibleVideo && !media.getClientRects().length;
                if (!media.isConnected || (owner.reelsPage && !reelsPage) || playerHidden ||
                    (owner.viewer && isDismissed(owner.viewer, media, checkLayout))) {
                    forget(media);
                    if (!media.paused) media.pause();
                } else if (media.paused || media.ended) {
                    forget(media);
                }
            }
        }

        document.addEventListener('play', event => {
            const media = event.target;
            if (!(media instanceof HTMLMediaElement)) return;
            const viewer = media.closest('dialog, [role="dialog"]');
            const reelsPage = isReelsPage();
            if (!viewer && !reelsPage) return;

            if (!playing.size) watchDocument();
            const visibleVideo = media instanceof HTMLVideoElement && media.getClientRects().length > 0;
            playing.set(media, {viewer, reelsPage, visibleVideo});
            watchViewer(viewer);
            if (visibleVideo) layout.observe(media);
        }, true);
        document.addEventListener('pause', () => checkPlayers(), true);
        document.addEventListener('ended', () => checkPlayers(), true);
        window.addEventListener('popstate', () => checkPlayers());
        window.navigation?.addEventListener('currententrychange', () => checkPlayers());
    })();
    """#
}
