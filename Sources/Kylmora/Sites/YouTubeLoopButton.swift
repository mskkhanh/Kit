/// Kit's buttons in the YouTube watch page action row.
enum YouTubeLoopButton {
    static let messageName = "kylmoraYouTubeLoopRange"
    static let source = #"""
    (() => {
        if (!['youtube.com', 'www.youtube.com', 'm.youtube.com'].includes(location.hostname)) return;
        if (document.getElementById('kylmora-youtube-loop-style')) return;

        const style = document.createElement('style');
        style.id = 'kylmora-youtube-loop-style';
        style.textContent = `
            :is(#kylmora-youtube-loop, #kylmora-youtube-note, #kylmora-youtube-mp3) {
                appearance: none;
                box-sizing: border-box;
                display: inline-grid;
                place-items: center;
                flex: none;
                width: 40px;
                height: 40px;
                padding: 0;
                margin-inline-end: 8px;
                border: 0;
                border-radius: 50%;
                background: var(--yt-spec-10-percent-layer, rgba(0, 0, 0, .05));
                color: var(--yt-spec-text-primary, #0f0f0f);
                cursor: pointer;
            }
            html[dark] :is(#kylmora-youtube-loop, #kylmora-youtube-note, #kylmora-youtube-mp3) {
                background: var(--yt-spec-10-percent-layer, rgba(255, 255, 255, .1));
                color: var(--yt-spec-text-primary, #f1f1f1);
            }
            :is(#kylmora-youtube-loop, #kylmora-youtube-note, #kylmora-youtube-mp3):hover { background: rgba(0, 0, 0, .1); }
            html[dark] :is(#kylmora-youtube-loop, #kylmora-youtube-note, #kylmora-youtube-mp3):hover { background: rgba(255, 255, 255, .2); }
            :is(#kylmora-youtube-loop, #kylmora-youtube-note, #kylmora-youtube-mp3) svg { width: 24px; height: 24px; }
            #kylmora-youtube-loop .loop-check { display: none; }
            #kylmora-youtube-loop:is([aria-pressed="true"], [data-range-active]) .loop-check {
                display: inline;
            }
            :is(#kylmora-youtube-loop, #kylmora-youtube-note, #kylmora-youtube-mp3):focus-visible { outline: 2px solid currentColor; outline-offset: 2px; }
            :is(#kylmora-youtube-loop, #kylmora-youtube-note, #kylmora-youtube-mp3):disabled {
                opacity: 0.55;
                cursor: default;
            }
            #kylmora-youtube-loop-range {
                box-sizing: border-box;
                position: fixed;
                z-index: 10000;
                width: min(252px, calc(100vw - 16px));
                padding: 14px;
                margin: 0;
                border-radius: 14px;
                border: 1px solid #ddd;
                color: #0f0f0f;
                background: #fff;
                box-shadow: 0 8px 24px rgba(0, 0, 0, .24);
                font: 13px/1.4 Roboto, Arial, sans-serif;
                color-scheme: light;
            }
            html[dark] #kylmora-youtube-loop-range {
                border-color: #444;
                color: #f1f1f1;
                background: #212121;
                color-scheme: dark;
            }
            #kylmora-youtube-loop-range [hidden] { display: none; }
            #kylmora-youtube-loop-range .loop-fields,
            #kylmora-youtube-loop-range .loop-actions { display: flex; gap: 8px; margin-top: 10px; }
            #kylmora-youtube-loop-range label { flex: 1; min-width: 0; }
            #kylmora-youtube-loop-range input {
                box-sizing: border-box;
                display: block;
                width: 100%;
                margin-top: 4px;
                border: 1px solid color-mix(in srgb, currentColor 25%, transparent);
                border-radius: 7px;
                background: transparent;
                color: inherit;
                padding: 6px 8px;
                font: inherit;
            }
            #kylmora-youtube-loop-range button {
                border: 0;
                border-radius: 16px;
                padding: 6px 10px;
                background: color-mix(in srgb, currentColor 12%, transparent);
                color: inherit;
                font: inherit;
                cursor: pointer;
            }
            #kylmora-youtube-loop-range button:disabled { opacity: .5; cursor: default; }
            #kylmora-youtube-loop-range .loop-error { margin-top: 8px; }
        `;
        (document.head || document.documentElement).append(style);

        const button = document.createElement('button');
        button.id = 'kylmora-youtube-loop';
        button.type = 'button';
        button.setAttribute('aria-label', 'Loop entire video');
        button.setAttribute('aria-description', 'Press Down Arrow to set a start and end time.');
        button.setAttribute('aria-expanded', 'false');
        button.innerHTML = `
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"
                 stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false">
                <path d="M3 10V9a3 3 0 0 1 3-3h14m-4-4 4 4-4 4M21 14v1a3 3 0 0 1-3 3H4m4-4-4 4 4 4"/>
                <path class="loop-check" d="m9 12 2 2 4-4"/>
            </svg>`;

        const mp3Bridge = window.webkit?.messageHandlers?.kylmoraYouTubeMP3;
        const mp3Button = document.createElement('button');
        mp3Button.id = 'kylmora-youtube-mp3';
        mp3Button.type = 'button';
        mp3Button.title = 'Download MP3';
        mp3Button.setAttribute('aria-label', mp3Button.title);
        mp3Button.innerHTML = `
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"
                 stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false">
                <path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"/>
            </svg>`;
        mp3Button.addEventListener('click', async event => {
            if (!event.isTrusted || !mp3Bridge || mp3Button.disabled || !mp3Button.isConnected) return;
            const id = watchVideoID();
            if (!isVideoID(id)) return;
            mp3Button.disabled = true;
            try {
                await mp3Bridge.postMessage(id);
            } catch (error) {
                window.alert(error.message || 'Could not start the MP3 download.');
            } finally {
                mp3Button.disabled = false;
            }
        });

        const noteBridge = window.webkit?.messageHandlers?.kylmoraYouTubeNote;
        const noteButton = document.createElement('button');
        noteButton.id = 'kylmora-youtube-note';
        noteButton.type = 'button';
        noteButton.title = 'Add to Note';
        noteButton.setAttribute('aria-label', noteButton.title);
        noteButton.innerHTML = `
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"
                 stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false">
                <circle cx="12" cy="12" r="9"/><path d="M12 8v8m-4-4h8"/>
            </svg>`;
        noteButton.addEventListener('click', event => {
            const id = watchVideoID();
            if (!event.isTrusted || !noteBridge || !noteButton.isConnected || !isVideoID(id)) return;
            noteBridge.postMessage(id).catch(error => window.alert(error.message));
        });

        const editor = document.createElement('form');
        editor.id = 'kylmora-youtube-loop-range';
        editor.hidden = true;
        editor.setAttribute('aria-label', 'Loop a segment');
        button.setAttribute('aria-controls', editor.id);
        editor.innerHTML = `
            <strong>Loop a segment</strong>
            <div class="loop-fields">
                <label>Start <input name="start" type="text" placeholder="0:00" autocomplete="off"></label>
                <label>End <input name="end" type="text" autocomplete="off"></label>
            </div>
            <div class="loop-error" role="status" hidden></div>
            <div class="loop-actions">
                <button type="submit">Loop range</button>
                <button type="button" data-clear-range hidden>Clear range</button>
            </div>`;
        const startField = editor.elements.namedItem('start');
        const endField = editor.elements.namedItem('end');
        const applyRange = editor.querySelector('[type="submit"]');
        const clearRange = editor.querySelector('[data-clear-range]');
        const rangeError = editor.querySelector('.loop-error');
        let videoID;
        let player;
        let video;
        let adActive = false;
        let requestedLoop = false;
        let range = null;
        let savedRange = null;
        let restoreVersion = 0;
        let scheduled = false;
        let closeTimer;

        function updateButton() {
            const looping = adActive ? requestedLoop : video?.loop === true;
            button.setAttribute('aria-pressed', String(looping));
            button.disabled = !video || adActive || video.duration === Infinity;
            button.toggleAttribute('data-range-active', range !== null);
            clearRange.hidden = savedRange === null;
            const hasDuration = Number.isFinite(video?.duration) && video.duration > 0;
            applyRange.disabled = button.disabled || !hasDuration;
            if (!isAd()) endField.placeholder = hasDuration ? formatTime(video.duration) : '';
            if (button.disabled && !editor.hidden) closeEditor();
        }

        const playerObserver = new MutationObserver(scheduleUpdate);
        const loopObserver = new MutationObserver(() => {
            // The player context menu also changes the media's loop attribute.
            if (!isAd()) {
                if (video?.loop) {
                    ++restoreVersion;
                    range = null;
                }
                else requestedLoop = false;
            }
            updateButton();
        });

        function isAd() {
            return adActive || player?.matches('.ad-showing, .ad-interrupting');
        }

        function enforceRange(event) {
            if (!range || !video || isAd() || !Number.isFinite(video.duration)) return;
            const displayedID = player?.closest('ytd-watch-flexy, ytd-watch-grid')?.getAttribute('video-id');
            if (displayedID && displayedID !== videoID) return;
            const end = Math.min(range.end ?? video.duration, video.duration);
            if (range.start >= end) return;
            if (event?.type === 'ended') {
                event.stopImmediatePropagation();
                video.currentTime = range.start;
                video.play().catch(() => {});
            } else if (video.currentTime < range.start || video.currentTime >= end) {
                video.currentTime = range.start;
            }
        }

        function updateDuration() {
            updateButton();
            enforceRange();
        }

        function sendRange(operation, videoID, segment) {
            const message = {operation, videoID};
            if (segment) {
                message.start = segment.start;
                if (segment.end !== null) message.end = segment.end;
            }
            return window.webkit?.messageHandlers?.kylmoraYouTubeLoopRange?.postMessage(message);
        }

        function activateRange(segment) {
            range = segment;
            requestedLoop = false;
            if (video && !isAd()) video.loop = false;
        }

        function restoreRange(id) {
            const version = ++restoreVersion;
            if (!id) return;
            sendRange('load', id)?.then(segment => {
                if (!segment || version !== restoreVersion) return;
                savedRange = {start: segment.start, end: segment.end ?? null};
                startField.value = formatTime(savedRange.start);
                endField.value = savedRange.end === null ? '' : formatTime(savedRange.end);
                activateRange(savedRange);
                updateDuration();
            }).catch(() => {});
        }

        function watchVideoID() {
            return location.pathname === '/watch' ? new URLSearchParams(location.search).get('v') : null;
        }

        function isVideoID(id) {
            return typeof id === 'string' && /^[A-Za-z0-9_-]{11}$/.test(id);
        }

        function update() {
            const id = watchVideoID();
            if (id !== videoID) {
                if (requestedLoop && video) video.loop = false;
                requestedLoop = false;
                range = null;
                savedRange = null;
                editor.reset();
                endField.placeholder = '';
                closeEditor();
                videoID = id;
                restoreRange(id);
            }

            const nextPlayer = id ? document.getElementById('movie_player') : null;
            if (player !== nextPlayer) {
                playerObserver.disconnect();
                player = nextPlayer;
                if (player) playerObserver.observe(player, {attributes: true, attributeFilter: ['class']});
            }
            const nextVideo = player?.querySelector('video.html5-main-video, video') ?? null;
            const replaced = video !== nextVideo;
            if (replaced) {
                video?.removeEventListener('durationchange', updateDuration);
                video?.removeEventListener('timeupdate', enforceRange);
                video?.removeEventListener('ended', enforceRange, true);
                loopObserver.disconnect();
                video = nextVideo;
                if (video) {
                    loopObserver.observe(video, {attributes: true, attributeFilter: ['loop']});
                    video.addEventListener('durationchange', updateDuration);
                    video.addEventListener('timeupdate', enforceRange);
                    video.addEventListener('ended', enforceRange, true);
                }
            }
            const showingAd = player?.matches('.ad-showing, .ad-interrupting') === true;
            if (video && requestedLoop && (replaced || adActive !== showingAd)) video.loop = !showingAd;
            const resumed = adActive && !showingAd;
            adActive = showingAd;
            if ((replaced || resumed) && range) {
                activateRange(range);
                enforceRange();
            }

            const metadata = document.querySelector('ytd-watch-metadata, ytd-video-primary-info-renderer, ytm-watch-metadata');
            const like = metadata?.querySelector('segmented-like-dislike-button-view-model, ytd-segmented-like-dislike-button-renderer');
            const rail = metadata?.querySelector('#top-level-buttons-computed, #top-level-buttons')
                || like?.parentElement || metadata?.querySelector('#actions')
                || document.querySelector('ytd-watch-flexy #below');
            if (!video || !rail) {
                closeEditor();
                button.remove();
                mp3Button.remove();
                noteButton.remove();
                return;
            }
            if (button.parentElement !== rail) rail.prepend(button);
            // Leads the row, left of the loop button.
            if (noteBridge && isVideoID(id)) {
                if (button.previousElementSibling !== noteButton) button.before(noteButton);
            } else {
                noteButton.remove();
            }
            if (mp3Bridge && isVideoID(id)) {
                if (button.nextElementSibling !== mp3Button) button.after(mp3Button);
            } else {
                mp3Button.remove();
            }
            updateButton();
        }

        function scheduleUpdate() {
            if (scheduled) return;
            scheduled = true;
            queueMicrotask(() => {
                scheduled = false;
                update();
            });
        }

        function parseTime(value) {
            const text = value.trim();
            if (/^\d+$/.test(text)) return Number(text) * 60;
            if (!/^\d+(?::[0-5]?\d){1,2}$/.test(text)) return NaN;
            return text.split(':').reduce((seconds, part) => seconds * 60 + Number(part), 0);
        }

        function formatTime(duration) {
            const total = Math.floor(duration);
            const hours = Math.floor(total / 3600);
            const minutes = Math.floor(total / 60) % 60;
            const seconds = String(total % 60).padStart(2, '0');
            return hours ? hours + ':' + String(minutes).padStart(2, '0') + ':' + seconds : minutes + ':' + seconds;
        }

        function positionEditor() {
            if (editor.hidden) return;
            const box = button.getBoundingClientRect();
            if (!box.height || box.bottom < 0 || box.top > innerHeight) {
                closeEditor();
                return;
            }
            editor.style.left = Math.max(8, Math.min(box.left, innerWidth - editor.offsetWidth - 8)) + 'px';
            const below = box.bottom + 6;
            const above = box.top - editor.offsetHeight - 6;
            editor.style.top = Math.max(8, below + editor.offsetHeight <= innerHeight - 8 ? below : above) + 'px';
        }

        function openEditor() {
            if (button.disabled) return;
            clearTimeout(closeTimer);
            if (!editor.isConnected) document.body.append(editor);
            editor.hidden = false;
            button.setAttribute('aria-expanded', 'true');
            positionEditor();
        }

        function closeEditor(restoreFocus = false) {
            clearTimeout(closeTimer);
            editor.hidden = true;
            rangeError.hidden = true;
            button.setAttribute('aria-expanded', 'false');
            if (restoreFocus) button.focus({preventScroll: true});
        }

        function scheduleClose() {
            clearTimeout(closeTimer);
            closeTimer = setTimeout(() => {
                if (!button.matches(':hover') && !editor.matches(':hover') &&
                    !editor.contains(document.activeElement)) closeEditor();
            }, 180);
        }

        button.addEventListener('pointerenter', openEditor);
        button.addEventListener('pointerleave', scheduleClose);
        editor.addEventListener('pointerenter', () => clearTimeout(closeTimer));
        editor.addEventListener('pointerleave', scheduleClose);
        editor.addEventListener('focusout', scheduleClose);
        button.addEventListener('keydown', event => {
            if (event.key === 'ArrowDown') {
                event.preventDefault();
                event.stopPropagation();
                openEditor();
                if (!editor.hidden) startField.focus({preventScroll: true});
            } else if (event.key === 'Escape' && !editor.hidden) {
                event.stopPropagation();
                closeEditor();
            }
        });
        editor.addEventListener('keydown', event => {
            event.stopPropagation();
            if (event.key === 'Escape') closeEditor(true);
        });
        document.addEventListener('pointerdown', event => {
            if (!editor.hidden && !editor.contains(event.target) && !button.contains(event.target)) closeEditor();
        }, true);
        window.addEventListener('scroll', positionEditor, true);
        window.addEventListener('resize', positionEditor);

        editor.addEventListener('submit', event => {
            event.preventDefault();
            update();
            if (applyRange.disabled) return;
            const start = startField.value.trim() ? parseTime(startField.value) : 0;
            const end = endField.value.trim() ? parseTime(endField.value) : null;
            const stop = end ?? video.duration;
            if (!Number.isFinite(start) || !Number.isFinite(stop) || start >= stop || stop > video.duration) {
                rangeError.textContent = 'Enter times within the video, with End after Start.';
                rangeError.hidden = false;
                positionEditor();
                return;
            }
            ++restoreVersion;
            savedRange = {start, end};
            activateRange(savedRange);
            sendRange('save', videoID, savedRange)?.catch(() => {});
            video.currentTime = start;
            updateButton();
            closeEditor(true);
        });
        clearRange.addEventListener('click', () => {
            ++restoreVersion;
            savedRange = null;
            range = null;
            sendRange('clear', videoID)?.catch(() => {});
            editor.reset();
            updateButton();
            closeEditor(true);
        });
        button.addEventListener('click', () => {
            update();
            if (button.disabled || !video) return;
            ++restoreVersion;
            range = null;
            requestedLoop = !video.loop;
            video.loop = requestedLoop;
            updateButton();
            closeEditor();
        });
        new MutationObserver(scheduleUpdate).observe(document.body, {childList: true, subtree: true});
        document.addEventListener('yt-navigate-finish', scheduleUpdate);
        window.addEventListener('popstate', scheduleUpdate);
        update();
    })();
    """#
}
