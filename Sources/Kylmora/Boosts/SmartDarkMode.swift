/// Recolors solid surfaces and neutral gradients without filtering the rendered page.
enum SmartDarkMode {
    static let styleElementID = "kylmora-boost-dark-mode"
    static let pendingAttribute = "data-kylmora-dark-pending"

    static let css = """
    @layer kylmora-dark-mode {
        html:not([data-kylmora-reader]) {
            background-color: #000 !important;
            color-scheme: dark !important;
        }
        html:not([data-kylmora-reader]) [data-kylmora-dark-surface] {
            background-color: #000 !important;
        }
        html:not([data-kylmora-reader]) [data-kylmora-dark-surface^="tint"] {
            background-color: var(--kylmora-dark-tint, #111) !important;
        }
        html:not([data-kylmora-reader])[data-kylmora-dark-surface$="gradient"],
        html:not([data-kylmora-reader]) [data-kylmora-dark-surface$="gradient"] {
            background-image: none !important;
        }
        /* Fades and background boxes drawn by ::before or ::after. */
        :not([data-kylmora-reader], [data-kylmora-reader] *)[data-kylmora-dark-before="fade"]::before,
        :not([data-kylmora-reader], [data-kylmora-reader] *)[data-kylmora-dark-after="fade"]::after,
        :not([data-kylmora-reader], [data-kylmora-reader] *)[data-kylmora-dark-before="gradient"]::before,
        :not([data-kylmora-reader], [data-kylmora-reader] *)[data-kylmora-dark-after="gradient"]::after {
            background-image: none !important;
        }
        :not([data-kylmora-reader], [data-kylmora-reader] *)[data-kylmora-dark-before="solid"]::before,
        :not([data-kylmora-reader], [data-kylmora-reader] *)[data-kylmora-dark-after="solid"]::after,
        :not([data-kylmora-reader], [data-kylmora-reader] *)[data-kylmora-dark-before="gradient"]::before,
        :not([data-kylmora-reader], [data-kylmora-reader] *)[data-kylmora-dark-after="gradient"]::after {
            background-color: #000 !important;
        }
        /* Until the first pass has read the page, keep the body from flashing white. */
        html:not([data-kylmora-reader]):not([data-kylmora-dark-ready]) body {
            background-color: #000 !important;
        }
        html:not([data-kylmora-reader]) [data-kylmora-dark-text="light"] {
            color: #e5e7eb !important;
        }
        html:not([data-kylmora-reader]) [data-kylmora-dark-text="link"] {
            color: #93c5fd !important;
        }
    }
    """

    /// Stays on while the main sheet is switched off to read the page's own
    /// colors, so a site's `transition: all` neither reports a half-faded color
    /// nor fades recolored surfaces in from white.
    static let samplingCSS = """
    @layer kylmora-dark-sampling {
        [data-kylmora-dark-surface], [data-kylmora-dark-text],
        [data-kylmora-dark-before]::before, [data-kylmora-dark-after]::after {
            transition: none !important;
        }
    }
    """

    static let script = #"""
    function installSmartDarkMode(style) {
        const root = document.documentElement;
        const sampler = document.createElement('style');
        sampler.id = style.id + '-sampling';
        sampler.textContent = `\#(samplingCSS)`;
        style.after(sampler);
        const ready = 'data-kylmora-dark-ready';
        const pendingAttribute = '\#(pendingAttribute)';
        const tintProperty = '--kylmora-dark-tint';
        const surface = 'data-kylmora-dark-surface';
        const before = 'data-kylmora-dark-before';
        const after = 'data-kylmora-dark-after';
        const text = 'data-kylmora-dark-text';
        const reader = 'data-kylmora-reader';
        const excluded = 'head,script,style,link,template,svg,picture,img,video,audio,canvas,iframe,object,embed';
        const listeners = new AbortController();
        const pending = new Set();
        let branches = [];
        const stack = [];
        let frame = null;
        let timer = null;
        let settled = false;
        let shownAt = -Infinity;

        function srgb(linear) {
            const v = linear <= 0.0031308 ? 12.92 * linear : 1.055 * Math.pow(linear, 1 / 2.4) - 0.055;
            return 255 * Math.min(1, Math.max(0, v));
        }

        // Tailwind and newer design systems compute to oklch() or oklab().
        function oklab(value) {
            const match = value.match(/^okl(ab|ch)\(\s*([\d.]+)(%?)\s+([-\d.]+)%?\s+([-\d.]+)(?:deg)?(?:\s*\/\s*([\d.]+)(%?))?\s*\)$/);
            if (!match) return null;
            const lightness = match[3] ? match[2] / 100 : +match[2];
            let a = +match[4], b = +match[5];
            if (match[1] === 'ch') {
                const hue = b * Math.PI / 180;
                [a, b] = [a * Math.cos(hue), a * Math.sin(hue)];
            }
            const l = (lightness + 0.3963377774 * a + 0.2158037573 * b) ** 3;
            const m = (lightness - 0.1055613458 * a - 0.0638541728 * b) ** 3;
            const s = (lightness - 0.0894841775 * a - 1.2914855480 * b) ** 3;
            const alpha = match[6] === undefined ? 1 : match[7] ? match[6] / 100 : +match[6];
            return [
                srgb(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                srgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                srgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
                alpha
            ];
        }

        function color(value) {
            if (value.startsWith('okl')) return oklab(value);
            const rgb = value.match(/^rgba?\(\s*([\d.]+)[, ]+([\d.]+)[, ]+([\d.]+)(?:[, /]+([\d.]+))?\s*\)$/);
            if (rgb) return [+rgb[1], +rgb[2], +rgb[3], rgb[4] === undefined ? 1 : +rgb[4]];
            const rgbSpace = value.match(/^color\((?:srgb|display-p3)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)(?:\s*\/\s*([\d.]+))?\s*\)$/);
            return rgbSpace ? [255 * rgbSpace[1], 255 * rgbSpace[2], 255 * rgbSpace[3], rgbSpace[4] === undefined ? 1 : +rgbSpace[4]] : null;
        }

        function lightness([r, g, b]) {
            return 0.2126 * r + 0.7152 * g + 0.0722 * b;
        }

        function isNeutral([r, g, b], tolerance = 20) {
            return Math.max(r, g, b) - Math.min(r, g, b) <= tolerance;
        }

        function isDarkGray(channels) {
            const levelOnBlack = lightness(channels) * channels[3];
            return isNeutral(channels) && levelOnBlack >= 1 && levelOnBlack < 155;
        }

        // Hover and press highlights are see-through boxes laid over the content.
        // Painting one solid black would hide what is under the pointer.
        function isHighlight(box, channels) {
            return channels[3] < 0.9 && (box.position === 'absolute' || box.position === 'fixed')
                && !(parseInt(box.zIndex) < 0);
        }

        function darkTint([r, g, b]) {
            const low = Math.min(r, g, b);
            return 'rgb(' + [r, g, b].map(channel => Math.round(24 + 0.6 * (channel - low))).join(', ') + ')';
        }

        // Read the color stops of one gradient without touching layered backgrounds.
        function gradientColors(image) {
            image = image.replace(/^(?:none,\s*)+|(?:,\s*none)+$/g, '');
            const prefix = image.match(/^(?:-webkit-)?(?:linear|radial)-gradient\(/)?.[0];
            if (!prefix || !image.endsWith(')')) return null;

            // Read explicit color stops from the computed value. Other
            // functions indicate a layered background or an unrecognized color.
            const colors = [];
            const stops = image.slice(prefix.length, -1).replace(/rgba?\([^()]+\)|color\((?:srgb|display-p3) [^()]+\)|okl(?:ab|ch)\([^()]+\)/g, value => {
                colors.push(color(value));
                return '@';
            });
            if (/[()]/.test(stops)) return null;
            const parts = stops.split(',');
            const firstStop = parts[0].includes('@') ? 0 : 1;
            const plain = colors.length >= 2 && colors.length === parts.length - firstStop
                && parts.slice(firstStop).every(stop => stop.trim().startsWith('@'))
                && colors.every(channels => channels);
            return plain ? colors : null;
        }

        function gradient(image) {
            const colors = gradientColors(image);
            if (!colors) return null;
            if (isNeutralGradient(colors)) {
                return { level: 0, kind: 'gradient' };
            }
            if (!colors.every(channels => channels[3] === 1 && lightness(channels) > 190)) return null;
            // A pale tinted wash becomes a flat dark tint of its average color.
            const average = [0, 1, 2].map(index => colors.reduce((sum, channels) => sum + channels[index], 0) / colors.length);
            return { level: 30, kind: 'tint-gradient', tint: darkTint(average) };
        }

        function background(element, original, inherited) {
            if (original.backgroundClip === 'text') return { level: inherited, kind: null };
            if (original.backgroundImage !== 'none') {
                const flat = element.style.getPropertyPriority('background-image') !== 'important'
                    && element.style.getPropertyPriority('background-color') !== 'important'
                    && gradient(original.backgroundImage);
                return flat || { level: null, kind: null };
            }
            const channels = color(original.backgroundColor);
            if (!channels || channels[3] === 0) return { level: inherited, kind: null };
            if (!element.firstElementChild && !element.textContent.trim() && isHighlight(original, channels)) {
                return { level: inherited, kind: null };
            }
            const alpha = channels[3];
            const level = lightness(channels);
            const neutral = isNeutral(channels, 32);
            const replaceable = element.style.getPropertyPriority('background-color') !== 'important';
            const black = replaceable && (element === root || (alpha >= 0.9 && neutral && level > 0)
                || isDarkGray(channels));
            if (!black && replaceable && neutral && alpha >= 0.5 && level > 150) {
                // Frosted white bars and menus keep their translucency over black.
                return { level: (1 - alpha) * (inherited ?? 0), kind: 'tint', tint: 'rgba(0, 0, 0, ' + alpha + ')' };
            }
            if (!black && replaceable && alpha >= 0.9 && level > 190) {
                // Pale tinted panels (cream notes, light blue chips) keep their
                // hue as a dark tint, so their dark text can turn light.
                return { level: 30, kind: 'tint', tint: darkTint(channels) };
            }
            const backdrop = alpha >= 0.9 ? level
                : inherited === null ? null : alpha * level + (1 - alpha) * inherited;
            return { level: black ? 0 : backdrop, kind: black ? 'solid' : null };
        }

        function isNeutralLight([r, g, b]) {
            return Math.min(r, g, b) >= 155 && isNeutral([r, g, b]);
        }

        function isNeutralGradient(colors) {
            return colors.every(channels => channels[3] === 1 && isNeutral(channels))
                || (colors.some(isDarkGray) && colors.every(channels => channels[3] === 0
                    || (isNeutral(channels) && lightness(channels) * channels[3] < 155)));
        }

        // Some pages lay a grayscale SVG noise filter over the entire viewport.
        function isGrainOverlay(element, box) {
            if (element !== root || box.position !== 'fixed' || box.inset !== '0px'
                || box.pointerEvents !== 'none' || box.content !== '""') return false;
            const svg = box.backgroundImage.match(/^url\("data:image\/svg\+xml[;,]((?:[^"\\]|\\.)*)"\)$/i)?.[1];
            return !!svg && svg.includes('feTurbulence')
                && /feColorMatrix [^>]*type=['"]saturate['"][^>]*values=['"]0['"]/.test(svg);
        }

        // How to darken a ::before or ::after box, or null.
        function pseudo(element, which) {
            const box = getComputedStyle(element, which);
            if (box.content === 'none' || box.display === 'none' || box.backgroundClip === 'text') return null;
            if (box.backgroundImage !== 'none') {
                if (isGrainOverlay(element, box)) return 'fade';
                const colors = gradientColors(box.backgroundImage);
                if (!colors) return null;
                const neutral = isNeutralGradient(colors);
                if (colors.some(channels => channels[3] < 1)
                    && (neutral || colors.every(channels => channels[3] === 0 || isNeutralLight(channels)))) return 'fade';
                return neutral ? 'gradient' : null;
            }
            const channels = color(box.backgroundColor);
            return channels && !isHighlight(box, channels) && (isDarkGray(channels) || (channels[3] >= 0.9 && isNeutralLight(channels)))
                && parseFloat(box.width) >= 8 && parseFloat(box.height) >= 8 ? 'solid' : null;
        }

        function hasText(element) {
            if (element.matches('input,textarea,select')) return true;
            for (let child = element.firstChild; child; child = child.nextSibling) {
                if (child.nodeType === Node.TEXT_NODE && child.data.trim()) return true;
                // Icons and menu labels drawn in inline SVG with currentColor.
                if (child.localName === 'svg') return true;
            }
            return false;
        }

        function flush() {
            if (!style.isConnected || root.hasAttribute(reader)) {
                pending.clear();
                branches.length = 0;
                stack.length = 0;
                style.removeAttribute(pendingAttribute);
                return;
            }
            if (!branches.length && !stack.length) {
                branches = Array.from(pending).filter(start => {
                    // Check ancestors of each dirty node once. Comparing it
                    // with every queued sibling makes large feeds quadratic.
                    for (let parent = start.parentElement; parent; parent = parent.parentElement) {
                        if (pending.has(parent)) return false;
                    }
                    return start.isConnected;
                });
                pending.clear();
            }
            const updates = [];
            // Restore the sheet before writing annotations or yielding.
            style.disabled = true;
            try {
                // Turning the sheet off restyles the whole page, which can take
                // longer than a frame on a heavy page. Count the budget from
                // here, or each pass would color only one element.
                getComputedStyle(root).color;
                const deadline = performance.now() + (urgent() ? 50 : 12);
                let visited = 0;
                while (branches.length || stack.length) {
                    if (visited++ >= 64 && performance.now() >= deadline) break;
                    if (!stack.length) {
                        const start = branches.pop();
                        if (!start.isConnected || start.closest(excluded)) continue;
                        const ancestors = [];
                        for (let parent = start.parentElement; parent; parent = parent.parentElement) ancestors.push(parent);
                        let level = 0;
                        for (let index = ancestors.length - 1; index >= 0; --index) {
                            const ancestor = ancestors[index];
                            level = background(ancestor, getComputedStyle(ancestor), level).level;
                        }
                        stack.push([start, level, false]);
                    }

                    const [element, inherited, visitSiblings] = stack.pop();
                    if (!element.isConnected) continue;
                    if (visitSiblings && element.nextElementSibling) {
                        stack.push([element.nextElementSibling, inherited, true]);
                    }
                    if (element.matches(excluded)) continue;
                    const original = getComputedStyle(element);
                    if (original.display === 'none') continue;
                    const paint = background(element, original, inherited);
                    let foreground = null;
                    if (paint.level !== null && paint.level < 100 && hasText(element)) {
                        const current = color(original.color);
                        // Dimmed dark text (rgba(0, 0, 0, .6)) is as unreadable on black.
                        if (current && current[3] >= 0.3 && lightness(current) < 132) {
                            foreground = element.closest('a[href]') ? 'link' : 'light';
                        }
                    }
                    const tint = paint.tint || '';
                    const beforeKind = pseudo(element, '::before');
                    const afterKind = pseudo(element, '::after');
                    if (element.getAttribute(surface) !== paint.kind || element.getAttribute(text) !== foreground
                        || element.style.getPropertyValue(tintProperty) !== tint
                        || element.getAttribute(before) !== beforeKind || element.getAttribute(after) !== afterKind) {
                        updates.push([element, paint.kind, foreground, tint, beforeKind, afterKind]);
                    }
                    if (element.firstElementChild) stack.push([element.firstElementChild, paint.level, true]);
                }
            } finally {
                style.disabled = false;
            }
            const mark = (element, name, value) => {
                if (value) element.setAttribute(name, value);
                else element.removeAttribute(name);
            };
            for (const [element, kind, foreground, tint, beforeKind, afterKind] of updates) {
                mark(element, before, beforeKind);
                mark(element, after, afterKind);
                if (tint) element.style.setProperty(tintProperty, tint);
                else if (element.style.getPropertyValue(tintProperty)) element.style.removeProperty(tintProperty);
                if (kind) element.setAttribute(surface, kind);
                else element.removeAttribute(surface);
                if (foreground) element.setAttribute(text, foreground);
                else element.removeAttribute(text);
            }
            if (pending.size || branches.length || stack.length) {
                scheduleFlush();
            } else {
                style.removeAttribute(pendingAttribute);
                if (!settled && document.readyState !== 'loading') {
                    settled = true;
                    root.setAttribute(ready, '');
                }
            }
        }

        // While loading or just shown, color each chunk before it is painted.
        function urgent() {
            return !settled || shownAt > performance.now() - 1000;
        }

        function cancelFlush() {
            if (frame !== null) cancelAnimationFrame(frame);
            if (timer !== null) clearTimeout(timer);
            frame = timer = null;
        }

        function flushNow() {
            cancelFlush();
            flush();
        }

        function scheduleFlush() {
            if (frame !== null || timer !== null) return;
            if (document.visibilityState === 'visible') frame = requestAnimationFrame(flushNow);
            // Detached tabs may never receive a frame callback.
            timer = setTimeout(flushNow, urgent() ? 0 : 24);
        }

        function enqueue(element) {
            if (!element || element.closest(excluded) || root.hasAttribute(reader)) return;
            pending.add(element);
            if (!style.hasAttribute(pendingAttribute)) style.setAttribute(pendingAttribute, '');
            scheduleFlush();
        }

        const refresh = () => enqueue(root);
        const observer = new MutationObserver(records => {
            if (!style.isConnected) return;
            for (const record of records) {
                const target = record.target.nodeType === Node.ELEMENT_NODE ? record.target : record.target.parentElement;
                if (!target || target === style || target === sampler) continue;
                if (target.closest('head,style,link')) {
                    refresh();
                } else if (record.type === 'childList') {
                    if (record.removedNodes.length && (stack.length || branches.length)) enqueue(target);
                    for (const node of record.removedNodes) {
                        if (node.localName === 'style' || node.localName === 'link') refresh();
                    }
                    for (const node of record.addedNodes) {
                        if (node === style || node === sampler) continue;
                        if (node.localName === 'style') refresh();
                        else if (node.nodeType === Node.ELEMENT_NODE) enqueue(node);
                        else if (node.nodeType === Node.TEXT_NODE) enqueue(target);
                    }
                } else {
                    enqueue(target);
                }
            }
            // Mutation callbacks run before the next paint.
            if (urgent() && pending.size) flushNow();
        });
        observer.observe(root, {
            subtree: true, childList: true, characterData: true,
            attributes: true, attributeFilter: ['class', 'style', 'hidden', 'open', 'media', 'rel', 'disabled', 'data-theme', 'data-color-mode', 'data-color-scheme', 'data-bs-theme', reader]
        });

        const options = { signal: listeners.signal };
        matchMedia('(prefers-color-scheme: dark)').addEventListener('change', refresh, options);
        document.addEventListener('load', event => {
            if (!(event.target instanceof HTMLLinkElement) || !event.target.sheet) return;
            refresh();
            // A stylesheet can change the next paint, including after the HTML load.
            flushNow();
        }, { ...options, capture: true });
        window.addEventListener('pageshow', refresh, options);
        document.addEventListener('readystatechange', () => {
            if (settled) return;
            enqueue(root);
            flushNow();
        }, options);
        // Hidden tabs run timers about once a second, so a tab loaded in the
        // background may still be mid-pass when it is shown.
        document.addEventListener('visibilitychange', () => {
            if (document.visibilityState !== 'visible') return;
            shownAt = performance.now();
            if (pending.size || branches.length || stack.length) flushNow();
        }, options);
        style.kylmoraDarkMode = {
            refresh,
            stop() {
                observer.disconnect();
                listeners.abort();
                cancelFlush();
                pending.clear();
                branches.length = 0;
                stack.length = 0;
                sampler.remove();
                root.querySelectorAll([surface, text, before, after].map(name => '[' + name + ']').join(',')).forEach(element => {
                    element.removeAttribute(surface);
                    element.removeAttribute(text);
                    element.removeAttribute(before);
                    element.removeAttribute(after);
                    element.style.removeProperty(tintProperty);
                });
                root.removeAttribute(surface);
                root.removeAttribute(text);
                root.removeAttribute(before);
                root.removeAttribute(after);
                root.removeAttribute(ready);
            }
        };
        refresh();
    }
    """#
}
