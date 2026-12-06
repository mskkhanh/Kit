/// Recolors solid surfaces and neutral gradients without filtering the rendered page.
enum SmartDarkMode {
    static let styleElementID = "kylmora-boost-dark-mode"

    static let css = """
    @layer kylmora-dark-mode {
        html:not([data-kylmora-reader]) {
            background-color: #000 !important;
            color-scheme: dark !important;
        }
        html:not([data-kylmora-reader]) [data-kylmora-dark-surface] {
            background-color: #000 !important;
        }
        html:not([data-kylmora-reader]) [data-kylmora-dark-surface="gradient"] {
            background-image: none !important;
        }
        html:not([data-kylmora-reader]) [data-kylmora-dark-text="light"] {
            color: #e5e7eb !important;
        }
        html:not([data-kylmora-reader]) [data-kylmora-dark-text="link"] {
            color: #93c5fd !important;
        }
    }
    """

    static let script = #"""
    function installSmartDarkMode(style) {
        const root = document.documentElement;
        const surface = 'data-kylmora-dark-surface';
        const text = 'data-kylmora-dark-text';
        const reader = 'data-kylmora-reader';
        const excluded = 'head,script,style,link,template,svg,picture,img,video,audio,canvas,iframe,object,embed';
        const listeners = new AbortController();
        const pending = new Set();
        let branches = [];
        const stack = [];
        let timer = null;

        function color(value) {
            const rgb = value.match(/^rgba?\(\s*([\d.]+)[, ]+([\d.]+)[, ]+([\d.]+)(?:[, /]+([\d.]+))?\s*\)$/);
            if (rgb) return [+rgb[1], +rgb[2], +rgb[3], rgb[4] === undefined ? 1 : +rgb[4]];
            const srgb = value.match(/^color\(srgb\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)(?:\s*\/\s*([\d.]+))?\s*\)$/);
            return srgb ? [255 * srgb[1], 255 * srgb[2], 255 * srgb[3], srgb[4] === undefined ? 1 : +srgb[4]] : null;
        }

        function lightness([r, g, b]) {
            return 0.2126 * r + 0.7152 * g + 0.0722 * b;
        }

        function isNeutralLightGradient(image) {
            const prefix = 'linear-gradient(';
            if (!image.startsWith(prefix) || !image.endsWith(')')) return false;

            // Read explicit opaque color stops from the computed value. Other
            // functions indicate a layered background or an unrecognized color.
            const colors = [];
            const stops = image.slice(prefix.length, -1).replace(/rgba?\([^()]+\)|color\(srgb [^()]+\)/g, value => {
                colors.push(color(value));
                return '@';
            });
            if (/[()]/.test(stops)) return false;
            const parts = stops.split(',');
            const firstStop = parts[0].includes('@') ? 0 : 1;
            return colors.length >= 2 && colors.length === parts.length - firstStop
                && parts.slice(firstStop).every(stop => stop.trim().startsWith('@'))
                && colors.every(channels => {
                    if (!channels) return false;
                    const [r, g, b, alpha] = channels;
                    return alpha === 1 && Math.min(r, g, b) >= 155 && Math.max(r, g, b) - Math.min(r, g, b) <= 20;
                });
        }

        function background(element, original, inherited) {
            if (original.backgroundImage !== 'none') {
                const flatten = original.backgroundClip !== 'text'
                    && element.style.getPropertyPriority('background-image') !== 'important'
                    && isNeutralLightGradient(original.backgroundImage);
                return flatten ? { level: 0, kind: 'gradient' } : { level: null, kind: null };
            }
            const channels = color(original.backgroundColor);
            if (!channels || channels[3] === 0) return { level: inherited, kind: null };
            const [r, g, b, alpha] = channels;
            const level = lightness(channels);
            const neutral = Math.max(r, g, b) - Math.min(r, g, b) <= 32;
            const black = (element === root || (alpha >= 0.9 && neutral && level > 0))
                && element.style.getPropertyPriority('background-color') !== 'important';
            const backdrop = alpha >= 0.9 ? level
                : inherited === null ? null : alpha * level + (1 - alpha) * inherited;
            return { level: black ? 0 : backdrop, kind: black ? 'solid' : null };
        }

        function hasText(element) {
            if (element.matches('input,textarea,select')) return true;
            for (let child = element.firstChild; child; child = child.nextSibling) {
                if (child.nodeType === Node.TEXT_NODE && child.data.trim()) return true;
            }
            return false;
        }

        function flush() {
            timer = null;
            if (!style.isConnected || root.hasAttribute(reader)) {
                pending.clear();
                branches.length = 0;
                stack.length = 0;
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
            const deadline = performance.now() + 8;
            // Restore the sheet before writing annotations or yielding.
            style.disabled = true;
            try {
                let visited = 0;
                while ((branches.length || stack.length) && visited < 512) {
                    if (visited++ && performance.now() >= deadline) break;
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
                        if (current && current[3] >= 0.8 && lightness(current) < 132) {
                            foreground = element.closest('a[href]') ? 'link' : 'light';
                        }
                    }
                    if (element.getAttribute(surface) !== paint.kind || element.getAttribute(text) !== foreground) {
                        updates.push([element, paint.kind, foreground]);
                    }
                    if (element.firstElementChild) stack.push([element.firstElementChild, paint.level, true]);
                }
            } finally {
                style.disabled = false;
            }
            for (const [element, kind, foreground] of updates) {
                if (kind) element.setAttribute(surface, kind);
                else element.removeAttribute(surface);
                if (foreground) element.setAttribute(text, foreground);
                else element.removeAttribute(text);
            }
            if (pending.size || branches.length || stack.length) scheduleFlush();
        }

        function scheduleFlush() {
            if (timer === null) timer = setTimeout(flush, 16);
        }

        function enqueue(element) {
            if (!element || element.closest(excluded) || root.hasAttribute(reader)) return;
            pending.add(element);
            scheduleFlush();
        }

        const refresh = () => enqueue(root);
        const observer = new MutationObserver(records => {
            if (!style.isConnected) return;
            for (const record of records) {
                const target = record.target.nodeType === Node.ELEMENT_NODE ? record.target : record.target.parentElement;
                if (!target || target === style) continue;
                if (target.closest('head,style')) {
                    refresh();
                } else if (record.type === 'childList') {
                    if (record.removedNodes.length && (stack.length || branches.length)) enqueue(target);
                    for (const node of record.addedNodes) {
                        if (node.nodeType === Node.ELEMENT_NODE) enqueue(node);
                        else if (node.nodeType === Node.TEXT_NODE) enqueue(target);
                    }
                } else {
                    enqueue(target);
                }
            }
        });
        observer.observe(root, {
            subtree: true, childList: true, characterData: true,
            attributes: true, attributeFilter: ['class', 'style', 'hidden', 'open', 'data-theme', 'data-color-mode', 'data-color-scheme', 'data-bs-theme', reader]
        });

        const options = { signal: listeners.signal };
        matchMedia('(prefers-color-scheme: dark)').addEventListener('change', refresh, options);
        document.addEventListener('load', event => {
            if (event.target instanceof HTMLLinkElement && event.target.sheet) refresh();
        }, { ...options, capture: true });
        window.addEventListener('pageshow', refresh, options);
        style.kylmoraDarkMode = {
            refresh,
            stop() {
                observer.disconnect();
                listeners.abort();
                if (timer !== null) clearTimeout(timer);
                pending.clear();
                branches.length = 0;
                stack.length = 0;
                root.querySelectorAll('[' + surface + '],[' + text + ']').forEach(element => {
                    element.removeAttribute(surface);
                    element.removeAttribute(text);
                });
                root.removeAttribute(surface);
                root.removeAttribute(text);
            }
        };
        refresh();
    }
    """#
}
