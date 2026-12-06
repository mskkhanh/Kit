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
    static let darkModeElementID = SmartDarkMode.styleElementID
    private static let nativeThemeDomains = ["youtube.com", "youtube-nocookie.com"]

    static func usesNativeTheme(for host: String) -> Bool {
        let host = host.lowercased()
        return nativeThemeDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private struct DarkModePolicy: Equatable {
        let defaultOption: String
        let sites: [String: String]

        init(_ state: SiteSettingsState) {
            defaultOption = state.defaultOption(for: .darkMode)
            sites = state.sites[.darkMode] ?? [:]
        }
    }

    private let store: BoostStore
    private let siteSettings: SiteSettings
    private var darkModePolicy: DarkModePolicy
    private let webViews = NSHashTable<WKWebView>.weakObjects()
    private let controllers = NSHashTable<WKUserContentController>.weakObjects()

    init(store: BoostStore = .shared, siteSettings: SiteSettings = .shared) {
        self.store = store
        self.siteSettings = siteSettings
        darkModePolicy = DarkModePolicy(siteSettings.state)
        siteSettings.addChangeObserver { [weak self] in self?.darkModeChanged() }
        store.onChange = { [weak self] in
            self?.boostsChanged()
        }
    }

    /// Shared by the initial injection and live settings changes.
    private static let darkModeSource = """
    \(SmartDarkMode.script)
    function setBoostDarkMode(enabled) {
        const id = "\(darkModeElementID)";
        const root = document.documentElement;
        if (!root) return;
        let style = document.getElementById(id);
        const host = location.hostname.toLowerCase();
        const nativeThemeDomains = [\(nativeThemeDomains.map { "'\($0)'" }.joined(separator: ", "))];
        if (!enabled || nativeThemeDomains.some(domain => host === domain || host.endsWith('.' + domain))) {
            style?.kylmoraDarkMode?.stop();
            style?.remove();
            return;
        }
        if (style?.kylmoraDarkMode) {
            style.kylmoraDarkMode.refresh();
            return;
        }
        if (style) return;

        style = document.createElement('style');
        style.id = id;
        const googleSearch = ['google.com', 'www.google.com', 'google.com.vn', 'www.google.com.vn'].includes(host)
            && ['/', '/webhp', '/search', '/imghp', '/advanced_search', '/advanced_image_search'].includes(location.pathname);
        if (googleSearch) {
            style.textContent = `\(GoogleSearchDarkMode.css)`;
            (document.head || root).appendChild(style);
            return;
        }
        let overrides = '';
        if (host === 'translate.google.com') {
            overrides = `\(GoogleTranslateDarkMode.css)`;
        } else if (host === 'genk.vn' || host.endsWith('.genk.vn')) {
            overrides = `\(SiteDarkModeOverrides.genk)`;
        } else if (host === 'psycnet.apa.org') {
            overrides = `\(SiteDarkModeOverrides.psycNet)`;
        } else if (['x.com', 'www.x.com', 'twitter.com', 'www.twitter.com'].includes(host)) {
            overrides = `\(SiteDarkModeOverrides.x)`;
        }
        style.textContent = overrides + `\(SmartDarkMode.css)`;
        (document.head || root).appendChild(style);
        installSmartDarkMode(style);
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
                source: Self.bootstrapSource(boosts: store.boosts, darkModeDefault: darkModePolicy.defaultOption,
                                             darkModeSites: darkModePolicy.sites),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
        )
    }

    func apply(for url: URL?, to controller: WKUserContentController) {
        attach(controller)
    }

    func apply(to webView: WKWebView) {
        track(webView)
        if let boost = store.boost(for: webView.url) {
            applyLive(boost: boost, to: webView)
        } else {
            applyDarkMode(to: webView)
        }
    }

    func track(_ webView: WKWebView) {
        webViews.add(webView)
    }

    func wantsDarkMode(for url: URL?) -> Bool {
        let option = siteSettings.resolve(.darkMode, for: url)
        if option != "automatic" { return option == "on" }
        let boost = store.boost(for: url)
        return boost?.isEnabled == true && boost?.isDarkModeEnabled == true
    }

    /// The site's Kit Dark Mode setting, or nil for an internal or local page.
    func websiteDarkMode(for url: URL?) -> Bool? {
        guard let url, let host = url.host(), !host.isEmpty,
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return nil }
        return wantsDarkMode(for: url)
    }

    func toggleWebsiteDarkMode(for url: URL?) {
        guard let isOn = websiteDarkMode(for: url), let host = url?.host() else { return }
        siteSettings.update { $0.set(isOn ? "off" : "on", for: host, in: .darkMode) }
    }

    private func applyDarkMode(to webView: WKWebView) {
        let enabled = wantsDarkMode(for: webView.url)
        let source = "(function() { \(Self.darkModeSource); setBoostDarkMode(\(enabled)); })();"
        webView.evaluateJavaScript(source) { _, _ in }
    }

    private func darkModeChanged() {
        let policy = DarkModePolicy(siteSettings.state)
        guard policy != darkModePolicy else { return }
        darkModePolicy = policy
        boostsChanged()
        for webView in webViews.allObjects { applyDarkMode(to: webView) }
    }

    private func boostsChanged() {
        for controller in controllers.allObjects {
            updateScript(in: controller)
        }
    }

    /// Generates script source that applies matching boosts at document start.
    static func bootstrapSource(
        boosts: [Boost],
        darkModeDefault: String = "automatic",
        darkModeSites: [String: String] = [:]
    ) -> String {
        let activeBoosts = boosts.filter(\.isEnabled).sorted { $0.host.count > $1.host.count }
        guard !activeBoosts.isEmpty || darkModeDefault == "on" || !darkModeSites.isEmpty,
              let data = try? JSONEncoder().encode(activeBoosts),
              let json = String(data: data, encoding: .utf8),
              let sites = try? JSONEncoder().encode(darkModeSites),
              let sitesJSON = String(data: sites, encoding: .utf8)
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
            var darkOption = '\(darkModeDefault == "on" ? "on" : darkModeDefault == "off" ? "off" : "automatic")';
            var longestMatch = 0;
            var darkSites = \(sitesJSON);
            for (var entry in darkSites) {
                if ((host === entry || host.endsWith('.' + entry)) && entry.length > longestMatch) {
                    darkOption = darkSites[entry];
                    longestMatch = entry.length;
                }
            }
            var darkEnabled = darkOption === 'on' || (darkOption === 'automatic' && !!match?.isDarkModeEnabled);
            if (!match && !darkEnabled) return;

            \(darkModeSource)
            function applyStyles() {
                var head = document.head || document.documentElement;
                if (!head) return;

                setBoostDarkMode(darkEnabled);

                // Custom CSS
                if (match?.customCSS && match.customCSS.trim()) {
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
            if (match?.customJS && match.customJS.trim()) {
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

        let chosen = siteSettings.resolve(.darkMode, for: webView.url)
        let dark = chosen == "automatic" ? boost.isDarkModeEnabled && boost.isEnabled : chosen == "on"
        let jsCode = """
        (function() {
            var head = document.head || document.documentElement;
            if (!head) return;

            \(Self.darkModeSource)
            setBoostDarkMode(\(dark));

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
