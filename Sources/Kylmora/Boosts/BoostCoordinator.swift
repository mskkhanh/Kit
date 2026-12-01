import AppKit
import Foundation
import WebKit

/// Coordinates per-site Boosts (custom CSS, JavaScript, and Universal Dark Mode)
/// inside WebKit web views.
@MainActor
final class BoostCoordinator {
    static let shared = BoostCoordinator()

    static let marker = "/* kylmora.boost */"
    static let styleElementID = "kylmora-boost-style"
    static let darkModeElementID = "kylmora-boost-dark-mode"

    private let store: BoostStore
    private let controllers = NSHashTable<WKUserContentController>.weakObjects()

    init(store: BoostStore = .shared) {
        self.store = store
        store.onChange = { [weak self] in
            self?.boostsChanged()
        }
    }

    /// Smart universal dark mode stylesheet with media preservation.
    static let darkModeCSS = """
    html {
        filter: invert(90%) hue-rotate(180deg) !important;
        min-height: 100vh !important;
        background-color: #fff !important;
    }
    img, video, canvas, svg, picture, [style*="background-image"] {
        filter: invert(100%) hue-rotate(180deg) !important;
    }
    img img, video video {
        filter: none !important;
    }
    """

    /// Shared by the initial injection and live updates. Recheck after the
    /// site's styles load and when it changes its theme or the system theme.
    private static let darkModeSource = """
    function setBoostDarkMode(enabled) {
        const id = "\(darkModeElementID)";
        const root = document.documentElement;
        if (!root) return;
        let style = document.getElementById(id);
        if (!enabled) {
            style?.kylmoraDarkMode?.stop();
            style?.remove();
            return;
        }
        if (style?.kylmoraDarkMode) {
            style.kylmoraDarkMode.refresh();
            return;
        }

        const scheme = matchMedia('(prefers-color-scheme: dark)');
        const listeners = new AbortController();
        const points = [[0.1, 0.3], [0.9, 0.3], [0.5, 0.5], [0.1, 0.8], [0.9, 0.8]];
        const themeAttributes = {
            attributes: true,
            attributeFilter: ['class', 'style', 'data-theme', 'data-color-mode', 'data-color-scheme', 'data-bs-theme']
        };
        style = document.createElement('style');
        style.id = id;
        style.textContent = `\(darkModeCSS)`;
        // The legacy Google homepage sometimes supplies an opaque wordmark.
        // Use Google's transparent version while the fallback dark CSS is on.
        if (location.hostname === 'www.google.com' || location.hostname === 'google.com') {
            style.textContent += `
                img#hplogo[src*="googlelogo_color_white_background_272x92dp.png"] {
                    content: url("/images/branding/googlelogo/2x/googlelogo_color_272x92dp.png");
                }
            `;
        }
        (document.head || root).appendChild(style);

        function isDarkAt(x, y) {
            for (const element of document.elementsFromPoint(x * innerWidth, y * innerHeight)) {
                const background = getComputedStyle(element).backgroundColor;
                if (!background.startsWith('rgb')) continue;
                const channels = background.slice(background.indexOf('(') + 1, -1).split(',').map(Number);
                const [red, green, blue, alpha = 1] = channels;
                if (channels.length < 3 || alpha < 0.9) continue;
                return 0.2126 * red + 0.7152 * green + 0.0722 * blue < 96;
            }
            // A page can also opt into WebKit's dark canvas via color-scheme.
            const colors = getComputedStyle(root).colorScheme.split(' ');
            return colors.includes('dark') && (scheme.matches || !colors.includes('light'));
        }

        function refresh() {
            if (!style.isConnected) return;
            if (document.body) observer.observe(document.body, themeAttributes);
            // Measure the site's unmodified colors and settle the filter in the
            // same turn so later checks never sample our own background.
            style.disabled = true;
            const nativeDark = points.filter(([x, y]) => isDarkAt(x, y)).length >= 3;
            style.disabled = nativeDark;
        }

        const observer = new MutationObserver(refresh);
        style.kylmoraDarkMode = {
            refresh,
            stop() {
                observer.disconnect();
                listeners.abort();
            }
        };
        observer.observe(root, themeAttributes);
        const options = { signal: listeners.signal };
        scheme.addEventListener('change', refresh, options);
        window.addEventListener('load', refresh, { ...options, once: true });
        window.addEventListener('pageshow', refresh, options);
        refresh();
    }
    """

    func attach(_ controller: WKUserContentController) {
        guard !controllers.contains(controller) else { return }
        controllers.add(controller)
        updateScript(in: controller)
    }

    func updateScript(in controller: WKUserContentController) {
        let others = controller.userScripts.filter { !$0.source.hasPrefix(Self.marker) }
        controller.removeAllUserScripts()
        for script in others { controller.addUserScript(script) }

        controller.addUserScript(
            WKUserScript(
                source: Self.bootstrapSource(boosts: store.boosts),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
        )
    }

    func apply(for url: URL?, to controller: WKUserContentController) {
        attach(controller)
    }

    func apply(to webView: WKWebView) {
        guard let host = webView.url?.host?.lowercased() else { return }
        if let boost = store.boost(for: host) {
            applyLive(boost: boost, to: webView)
        }
    }

    private func boostsChanged() {
        for controller in controllers.allObjects {
            updateScript(in: controller)
        }
    }

    /// Generates script source that applies matching boosts at document start.
    static func bootstrapSource(boosts: [Boost]) -> String {
        let activeBoosts = boosts.filter(\.isEnabled)
        guard !activeBoosts.isEmpty,
              let data = try? JSONEncoder().encode(activeBoosts),
              let json = String(data: data, encoding: .utf8)
        else {
            return "\(marker)\n"
        }

        return """
        \(marker)
        (function () {
            var boosts = \(json);
            var host = (window.location.hostname || "").toLowerCase().replace(/^www\\./, '');
            if (!host) return;

            var match = null;
            for (var i = 0; i < boosts.length; i++) {
                var b = boosts[i];
                var bHost = (b.host || "").toLowerCase().replace(/^www\\./, '');
                if (bHost === host || host.endsWith('.' + bHost) || bHost === '*') {
                    match = b;
                    break;
                }
            }
            if (!match) return;

            \(darkModeSource)
            function applyStyles() {
                var head = document.head || document.documentElement;
                if (!head) return;

                setBoostDarkMode(match.isDarkModeEnabled);

                // Custom CSS
                if (match.customCSS && match.customCSS.trim()) {
                    var cssEl = document.getElementById("\(styleElementID)");
                    if (!cssEl) {
                        cssEl = document.createElement('style');
                        cssEl.id = "\(styleElementID)";
                        cssEl.textContent = match.customCSS;
                        head.appendChild(cssEl);
                    }
                }
            }

            applyStyles();
            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', applyStyles);
            }

            // Custom JS
            if (match.customJS && match.customJS.trim()) {
                function runJS() {
                    try {
                        var fn = new Function(match.customJS);
                        fn();
                    } catch (err) {
                        console.warn("Kit Boost script error:", err);
                    }
                }
                if (document.readyState === 'loading') {
                    document.addEventListener('DOMContentLoaded', runJS);
                } else {
                    runJS();
                }
            }
        })();
        """
    }

    /// Applies or updates a boost immediately in a live web view.
    func applyLive(boost: Boost, to webView: WKWebView) {
        let cssLiteral = (try? JSONSerialization.data(withJSONObject: [boost.customCSS]))
            .flatMap { String(data: $0, encoding: .utf8) }
            .map { String($0.dropFirst().dropLast()) } ?? "\"\""

        let jsLiteral = (try? JSONSerialization.data(withJSONObject: [boost.customJS]))
            .flatMap { String(data: $0, encoding: .utf8) }
            .map { String($0.dropFirst().dropLast()) } ?? "\"\""

        let jsCode = """
        (function() {
            var head = document.head || document.documentElement;
            if (!head) return;

            \(Self.darkModeSource)
            setBoostDarkMode(\(boost.isDarkModeEnabled && boost.isEnabled));

            // Custom CSS
            var cssEl = document.getElementById("\(Self.styleElementID)");
            var newCSS = \(cssLiteral);
            if (\(boost.isEnabled) && newCSS.trim()) {
                if (!cssEl) {
                    cssEl = document.createElement('style');
                    cssEl.id = "\(Self.styleElementID)";
                    head.appendChild(cssEl);
                }
                cssEl.textContent = newCSS;
            } else if (cssEl) {
                cssEl.remove();
            }

            // Custom JS
            var customJS = \(jsLiteral);
            if (\(boost.isEnabled) && customJS.trim()) {
                try {
                    var fn = new Function(customJS);
                    fn();
                } catch(e) {
                    console.warn("Kit Boost JS error:", e);
                }
            }
        })();
        """
        webView.evaluateJavaScript(jsCode) { _, _ in }
    }
}
