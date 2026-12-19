import Foundation
import Testing
import WebKit
@testable import Kylmora

private func temporaryDirectory() -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appending(path: "kylmora-boost-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite("Per-Site Boosts and Universal Dark Mode")
@MainActor
struct BoostTests {
    @Test("Boost model encodes and decodes JSON correctly")
    func boostCodable() throws {
        let boost = Boost(
            id: UUID(),
            host: "github.com",
            isEnabled: true,
            isDarkModeEnabled: true,
            customCSS: "body { background: #000; }",
            customJS: "console.log('boosted');"
        )

        let data = try JSONEncoder().encode(boost)
        let decoded = try JSONDecoder().decode(Boost.self, from: data)

        #expect(decoded.id == boost.id)
        #expect(decoded.host == "github.com")
        #expect(decoded.isEnabled == true)
        #expect(decoded.isDarkModeEnabled == true)
        #expect(decoded.customCSS == "body { background: #000; }")
        #expect(decoded.customJS == "console.log('boosted');")
    }

    @Test("BoostStore saves and retrieves per-site boosts")
    func boostStoreCRUD() {
        let tempDir = temporaryDirectory()
        let store = BoostStore(folder: tempDir)

        #expect(store.boosts.isEmpty)
        #expect(store.boost(for: "wikipedia.org") == nil)

        // Save new boost
        var boost = Boost(host: "wikipedia.org")
        boost.customCSS = ".mw-body { font-size: 18px; }"
        store.save(boost)

        #expect(store.boosts.count == 1)
        #expect(store.boost(for: "wikipedia.org")?.customCSS == ".mw-body { font-size: 18px; }")
        #expect(store.boost(for: "WIKIPEDIA.ORG")?.customCSS == ".mw-body { font-size: 18px; }")
        #expect(store.boost(for: "en.wikipedia.org")?.customCSS == ".mw-body { font-size: 18px; }")

        // Toggle dark mode
        let isDark = store.toggleDarkMode(for: "wikipedia.org")
        #expect(isDark == true)
        #expect(store.boost(for: "wikipedia.org")?.isDarkModeEnabled == true)

        let isDarkAgain = store.toggleDarkMode(for: "wikipedia.org")
        #expect(isDarkAgain == false)
        #expect(store.boost(for: "wikipedia.org")?.isDarkModeEnabled == false)

        // Delete boost
        if let current = store.boost(for: "wikipedia.org") {
            store.remove(id: current.id)
        }
        #expect(store.boosts.isEmpty)
        #expect(store.boost(for: "wikipedia.org") == nil)
    }

    @Test("BoostCoordinator bootstrap script handles empty and populated boosts")
    func boostCoordinatorScript() {
        let emptyScript = BoostCoordinator.bootstrapSource(boosts: [])
        #expect(emptyScript.contains("/* kylmora.boost */"))

        let b1 = Boost(
            host: "news.ycombinator.com",
            isEnabled: true,
            isDarkModeEnabled: true,
            customCSS: "td { font-family: -apple-system; }",
            customJS: "document.title = 'HN';"
        )
        let populatedScript = BoostCoordinator.bootstrapSource(boosts: [b1])
        #expect(populatedScript.contains("news.ycombinator.com"))
        #expect(populatedScript.contains("kylmora-boost-dark-mode"))
        #expect(populatedScript.contains("kylmora-boost-style"))
        #expect(populatedScript.contains(BoostCoordinator.marker))
    }

    @Test("YouTube's own theme takes priority on its site and video embeds")
    func nativeYouTubeTheme() {
        for host in ["youtube.com", "www.youtube.com", "M.YOUTUBE.COM", "www.youtube-nocookie.com"] {
            #expect(BoostCoordinator.usesNativeTheme(for: host))
        }
        for host in ["example.com", "fake-youtube.com", "youtube.com.example.com"] {
            #expect(!BoostCoordinator.usesNativeTheme(for: host))
        }
        let script = BoostCoordinator.bootstrapSource(boosts: [
            Boost(host: "*", isEnabled: true, isDarkModeEnabled: true)
        ])
        #expect(script.contains("'youtube.com', 'youtube-nocookie.com'"))
    }

    @Test("Late site themes and added components settle to pure black")
    func lateNativeStylesheet() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let source = BoostCoordinator.bootstrapSource(boosts: [Boost(host: "*", isDarkModeEnabled: true)])
        configuration.userContentController.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        let url = try #require(URL(string: "https://dark-boost.test/"))
        webView.loadSimulatedRequest(URLRequest(url: url), responseHTML:
            "<!doctype html><html><body style='background:white;color:black'>Article</body></html>")
        let ready = "location.hostname === 'dark-boost.test' && document.readyState === 'complete'"
        for _ in 0..<100 {
            if (try? await webView.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await webView.evaluateJavaScript(ready) as? Bool == true)

        let values = try await webView.callAsyncJavaScript("""
            const settled = () => new Promise(resolve => setTimeout(resolve, 80));
            const read = element => getComputedStyle(element).backgroundColor;
            await settled();
            const lightBody = read(document.body);

            const theme = document.createElement('style');
            theme.textContent = 'body { background: #181818 !important; color: white !important; }';
            document.head.append(theme);
            const modal = document.createElement('section');
            modal.style.backgroundColor = 'white';
            modal.style.color = 'black';
            modal.textContent = 'Read this modal';
            document.body.append(modal);
            await settled();
            const darkBody = read(document.body);
            const lightModal = read(modal);
            const text = getComputedStyle(modal).color;

            modal.style.backgroundColor = '#e3ae35';
            await settled();
            return [lightBody, darkBody, lightModal, text, read(modal), getComputedStyle(modal).color];
            """, arguments: [:], in: nil, contentWorld: .page) as? [String]
        #expect(values == [
            "rgb(0, 0, 0)", "rgb(0, 0, 0)", "rgb(0, 0, 0)", "rgb(229, 231, 235)",
            "rgb(227, 174, 53)", "rgb(0, 0, 0)"
        ])
    }

    @Test("Dark Mode styles a large feed without comparing every pair of siblings")
    func largeDynamicFeed() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: BoostCoordinator.bootstrapSource(boosts: [], darkModeDefault: "on"),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let url = try #require(URL(string: "https://dark-boost.test/feed"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<!doctype html><main></main>")
        let ready = "!!document.querySelector('main')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready)) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)

        let checks = try await view.callAsyncJavaScript("""
            const wait = delay => new Promise(resolve => setTimeout(resolve, delay));
            await wait(100);
            const count = 1024;
            const original = Element.prototype.contains;
            let comparisons = 0;
            Element.prototype.contains = function(other) {
                if (this.matches('.card') && other instanceof Element && other.matches('.card')) comparisons += 1;
                return original.call(this, other);
            };
            const feed = document.querySelector('main');
            const cards = document.createDocumentFragment();
            for (let index = 0; index < count; index++) {
                const card = document.createElement('article');
                card.className = 'card';
                card.style.background = 'white';
                card.textContent = 'Article';
                cards.append(card);
            }
            feed.append(cards);
            const styledCount = () => feed.querySelectorAll('[data-kylmora-dark-surface="solid"]').length;
            for (let attempt = 0; attempt < 100 && styledCount() !== count; attempt++) await wait(20);
            Element.prototype.contains = original;
            return [styledCount() === count, comparisons < count * 4];
            """, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
        #expect(checks == [true, true])
    }

    @Test("Light neutral gradients turn black without changing layered art or text effects")
    func neutralGradientSurfaces() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: BoostCoordinator.bootstrapSource(boosts: [], darkModeDefault: "on"),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 440), configuration: configuration)
        let url = try #require(URL(string: "https://psycnet.apa.org/doiLanding"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html><style>
                body { background: white; }
                header { background-image: linear-gradient(white, #fbfbfb, #f7f7f7); color: black; }
                #hint { background-image: linear-gradient(transparent, white); }
                #art { background-image: linear-gradient(white, #ddd), linear-gradient(#333, #111); }
                #brand { background-image: linear-gradient(#b80014, #560126); }
                #text-clip { background-image: linear-gradient(white, #eee); background-clip: text; }
                path.cls-1 { fill: #2e2d2d; }
            </style>
            <header>
                <h1>APA PsycNet</h1>
                <div class="logo-container"><pnlogo><svg width="10" height="10"><path class="cls-1"></path></svg></pnlogo></div>
            </header>
            <div id="hint">Overlay</div><div id="art">Layers</div>
            <div id="brand">Brand</div><div id="text-clip">Text effect</div>
            """)
        let ready = "document.readyState === 'complete' && !!document.getElementById('text-clip')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
        let values = try await view.callAsyncJavaScript("""
            const style = selector => getComputedStyle(document.querySelector(selector));
            const settled = () => new Promise(resolve => setTimeout(resolve, 80));
            await settled();
            const flattened = style('header').backgroundColor === 'rgb(0, 0, 0)'
                && style('header').backgroundImage === 'none';
            const legible = style('h1').color === 'rgb(229, 231, 235)'
                && style('.logo-container path').fill === 'rgb(229, 231, 235)';
            const effects = ['#hint', '#art', '#brand', '#text-clip'].every(selector =>
                style(selector).backgroundImage.includes('linear-gradient'));
            document.querySelector('header').style.backgroundImage = 'linear-gradient(#b80014, #560126)';
            await settled();
            const updated = style('header').backgroundImage.includes('linear-gradient')
                && style('h1').color === 'rgb(0, 0, 0)';
            return [flattened, legible, effects, updated];
            """, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
        #expect(values == [true, true, true, true])
    }

    @Test("Panels with color transitions, pale tints, oklch colors and white fades turn dark")
    func missedLightSurfaces() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: BoostCoordinator.bootstrapSource(boosts: [], darkModeDefault: "on"),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 440), configuration: configuration)
        let url = try #require(URL(string: "https://panels.test/"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html><style>
                body { background: white; color: #222; }
                #fading { background: #f1f3f4; transition: all 0.6s; }
                #pill { background: oklch(0.97 0.01 260); }
                #cream { background: #fff8e1; }
                #wash { background-image: linear-gradient(270deg, #d6d2e7, #e9e4f5); }
                #brand { background: #1a73e8; color: white; }
                #frosted { background: rgba(255, 255, 255, 0.8); }
                #side::after { content: ''; display: block; height: 40px;
                    background: linear-gradient(rgba(255, 255, 255, 0), white); }
            </style>
            <div id="fading">Listen</div><button id="pill">Advanced</button>
            <div id="cream">Note</div><div id="wash">Box</div><div id="brand">Sign in</div><nav id="side">Contents</nav><div id="frosted">Menu</div>
            """)
        let ready = "location.hostname === 'panels.test' && document.readyState === 'complete'"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
        let values = try await view.callAsyncJavaScript("""
            const style = selector => getComputedStyle(document.querySelector(selector));
            const settled = () => new Promise(resolve => setTimeout(resolve, 120));
            await settled();
            // A late class change restarts the page's fade; sampling must not stop it halfway.
            document.querySelector('#fading').className = 'paused';
            await settled();
            const dark = selector => {
                const [r, g, b] = style(selector).backgroundColor.match(/[\\d.]+/g).map(Number);
                return 0.2126 * r + 0.7152 * g + 0.0722 * b < 60;
            };
            return [
                style('#fading').backgroundColor, dark('#pill'), dark('#cream'), style('#cream').color,
                dark('#wash'), style('#wash').backgroundImage, style('#brand').backgroundColor,
                getComputedStyle(document.querySelector('#side'), '::after').backgroundImage,
                style('#frosted').backgroundColor
            ];
            """, arguments: [:], in: nil, contentWorld: .page) as? [AnyHashable]
        #expect(values == [
            "rgb(0, 0, 0)", true, true, "rgb(229, 231, 235)", true, "none", "rgb(26, 115, 232)", "none", "rgba(0, 0, 0, 0.8)"
        ] as [AnyHashable])
    }

    @Test("Translucent hover highlights stay see-through over the content")
    func hoverHighlights() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: BoostCoordinator.bootstrapSource(boosts: [], darkModeDefault: "on"),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        let url = try #require(URL(string: "https://highlight.test/"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html><style>
                body { background: #18191a; color: #e4e6eb; }
                a { position: relative; display: block; width: 200px; height: 40px; }
                #overlay { position: absolute; inset: 0; background: rgba(255, 255, 255, 0.1); }
                #layer::after { content: ''; position: absolute; inset: 0; background: rgba(255, 255, 255, 0.1); }
                #card { background: rgba(255, 255, 255, 0.1); }
            </style>
            <a>Photo<div id="overlay"></div></a><a id="layer">Name</a><div id="card">Card</div>
            """)
        let ready = "location.hostname === 'highlight.test' && document.documentElement.hasAttribute('data-kylmora-dark-ready')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
        let values = try await view.callAsyncJavaScript("""
            const fill = (selector, which) => getComputedStyle(document.querySelector(selector), which).backgroundColor;
            return [fill('#overlay'), fill('#layer', '::after'), fill('#card')];
            """, arguments: [:], in: nil, contentWorld: .page) as? [String]
        #expect(values == ["rgba(255, 255, 255, 0.1)", "rgba(255, 255, 255, 0.1)", "rgb(0, 0, 0)"])
    }

    @Test("The body and a translucent gray panel are black while HTML is still parsing")
    func noLightFlashWhileLoading() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: BoostCoordinator.bootstrapSource(boosts: [], darkModeDefault: "on"),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        // Reads the body color from an inline script, while the parser is still running.
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        let url = try #require(URL(string: "https://loading.test/"))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html><style>
                body { background: white; }
                .wrap { background: rgb(240 243 251 / 5.5%); }
            </style>
            <body><div class="wrap"><p>Text</p></div>
            <script>window.early = [getComputedStyle(document.body).backgroundColor,
                getComputedStyle(document.querySelector('.wrap')).backgroundColor, document.readyState];</script>
            </body>
            """)
        let ready = "location.hostname === 'loading.test' && document.readyState === 'complete'"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let early = try await view.evaluateJavaScript("window.early") as? [String]
        #expect(early == ["rgb(0, 0, 0)", "rgb(0, 0, 0)", "loading"])
    }

}

@Suite("Dark Mode per website")
@MainActor
struct WebsiteDarkModeTests {
    @Test("Google Search dark mode makes legacy and current search surfaces pure black",
          arguments: ["https://www.google.com/", "https://www.google.com/search?q=cute"])
    func googleSearchBlack(address: String) async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: BoostCoordinator.bootstrapSource(boosts: [], darkModeSites: ["google.com": "on"]),
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let url = try #require(URL(string: address))
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html><html style="background: white">
            <body style="background: #202124">
            <div id="gb" style="background: #202124">Google</div>
            <img id="hplogo" src="data:,/seasonal-holidays-2026-6753651837111024.2-law.gif">
            <img id="other-logo" src="data:,another-doodle.gif">
            <div id="searchform" class="cOl4Id" style="background: white">
              <form action="/search" class="RNNXgb">
                <div class="SDkEP" style="background: white">
                  <input name="q" style="background: #303134; color: black">
                  <textarea name="q" style="border-bottom: 8px solid #303134"></textarea>
                </div>
              </form>
            </div>
            <main id="search" style="background: white">
              <a href="/example"><h3>Result</h3></a>
              <aside class="lE72Gc" style="background: white">Related</aside>
              <div class="KP7LCb" style="background: white">Search tools</div>
            </main>
            <footer id="footer" style="background: #171717">Privacy</footer>
            </body></html>
            """)
        let ready = "document.readyState === 'complete' && !!document.getElementById('searchform')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
        let values = try await view.callAsyncJavaScript("""
            document.querySelector('form').insertAdjacentHTML('beforeend', `
                <div class="aajZCb" style="background: white"><ul role="listbox">
                    <li role="option" aria-selected="true" style="background: white">
                        <span class="wM6W7d" style="color:black">Suggestion</span>
                    </li></ul></div>
                <div id="gac_scont" style="background: white"><table class="gac_m" style="background: white">
                    <tr><td class="gac_a" style="background: white"><b style="color: black">Legacy suggestion</b></td></tr>
                </table></div>`);
            const computed = selector => getComputedStyle(document.querySelector(selector));
            const surfaces = ['html', 'body', '#gb', '#searchform', '.RNNXgb', '.SDkEP', 'input[name=q]',
                '.aajZCb', '[role=listbox]', '[role=option]', '#gac_scont', '.gac_m', '.gac_a',
                '#search', '.lE72Gc', '.KP7LCb', '#footer'];
            return {
                black: surfaces.every(selector => computed(selector).backgroundColor === 'rgb(0, 0, 0)'),
                searchStrip: computed('textarea[name=q]').borderBottomColor === 'rgb(0, 0, 0)'
                    && computed('textarea[name=q]').borderBottomWidth === '8px',
                doodleMargin: computed('#hplogo').clipPath.startsWith('inset(')
                    && computed('#other-logo').clipPath === 'none',
                text: ['input[name=q]', '.wM6W7d', '.gac_m b'].every(
                    selector => computed(selector).color === 'rgb(232, 234, 237)'),
                noInversion: computed('html').filter === 'none'
            };
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Bool]
        #expect(values == ["black": true, "text": true, "noInversion": true,
                           "searchStrip": true, "doodleMargin": true])
    }

    @Test("Google Translate removes the strip fades and keeps both panes readable",
          arguments: ["on", "off"])
    func googleTranslateContrast(option: String) async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // Simulate focus without giving this offscreen web view keyboard focus.
        let script = BoostCoordinator.bootstrapSource(
            boosts: [], darkModeDefault: "on", darkModeSites: ["translate.google.com": option]
        ).replacingOccurrences(of: ":focus-within", with: "[data-test-focus]")
        configuration.userContentController.addUserScript(WKUserScript(
            source: script,
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 640), configuration: configuration)
        let address = try #require(URL(string: "https://translate.google.com/?sl=vi&tl=en"))
        view.loadSimulatedRequest(URLRequest(url: address), responseHTML: """
            <!doctype html><style>
                body, #gb, .ccvoYb, .ySES5 { background: white; }
                .rm1UF, .ySES5 { border: 1px solid white; }
                .QcsUad { background: #f0f4f9; }
                .U0xwnf::after, .X4DQ0::after {
                    content: ""; background: linear-gradient(to right, transparent, white);
                }
                .GyPTPe, .GyPTPe span { background: transparent; color: #0842a0; }
                .GyPTPe { background: #d3e3fd; border: 1px solid #d3e3fd; }
                textarea, .FqSPb, .ryNqvb, .TcXXXb { color: black; }
            </style>
            <header id="gb"><button><svg><path fill="black"></path></svg></button></header>
            <main class="ccvoYb">
                <nav class="U0xwnf"><button class="GyPTPe"><span jsname="V67aGc">Text</span></button></nav>
                <div class="EO28P">
                    <div class="X4DQ0"><button role="tab" aria-selected="true"><span jsname="V67aGc">Vietnamese</span></button></div>
                    <div class="X4DQ0"><button role="tab" aria-selected="true"><span jsname="V67aGc">English</span></button></div>
                </div>
                <div class="rm1UF"><textarea jsname="BJE2fc">Xin chào</textarea></div>
                <div class="QcsUad"><div class="FqSPb">Translation</div><span class="ryNqvb">Hello</span></div>
                <nav class="VlPnLc">
                    <a class="mqNsCe" href="#">
                        <div class="ySES5"><svg class="TYVfy"><path fill="black"></path></svg></div>
                        <span class="TcXXXb">History</span>
                    </a>
                </nav>
            </main>
            """)
        let ready = "document.readyState === 'complete' && !!document.querySelector('.QcsUad')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
        let values = try await view.evaluateJavaScript("""
            (() => {
                const style = selector => getComputedStyle(document.querySelector(selector));
                const black = 'rgb(0, 0, 0)', text = 'rgb(232, 234, 237)', muted = 'rgb(189, 193, 198)';
                const accent = 'rgb(138, 180, 248)', border = 'rgb(48, 50, 54)';
                const borders = style('.rm1UF').borderColor === border && style('.QcsUad').boxShadow.includes(border);
                document.querySelector('.rm1UF').setAttribute('data-test-focus', '');
                return {
                    black: ['body', '#gb', '.rm1UF', '.QcsUad', 'textarea', '.ySES5'].every(
                        selector => style(selector).backgroundColor === black),
                    borders,
                    focusedBorder: style('.rm1UF').borderColor === 'rgb(73, 82, 96)',
                    fadesRemoved: [...document.querySelectorAll('.U0xwnf,.X4DQ0')].every(
                        strip => getComputedStyle(strip, '::after').backgroundImage === 'none'),
                    text: ['textarea', '.ryNqvb'].every(selector => style(selector).color === text)
                        && ['.FqSPb', '.TcXXXb'].every(selector => style(selector).color === muted),
                    icons: ['#gb path', '.TYVfy path'].every(selector => style(selector).fill === muted),
                    active: ['.GyPTPe span', '.EO28P [role="tab"] span'].every(selector => style(selector).color === accent)
                        && style('.GyPTPe').borderColor === accent
                };
            })();
            """) as? [String: Bool]
        let enabled = option == "on"
        #expect(values == ["black": enabled, "borders": enabled, "focusedBorder": enabled, "fadesRemoved": enabled,
                           "text": enabled, "icons": enabled, "active": enabled])
    }

    @Test("GenK keeps its dark header and fixed menu when Universal Dark Mode is on")
    func genkDarkHeader() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let source = BoostCoordinator.bootstrapSource(
            boosts: [], darkModeDefault: "on", darkModeSites: ["m.genk.vn": "off"]
        )
        configuration.userContentController.addUserScript(WKUserScript(
            source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 880, height: 640), configuration: configuration)
        let html = """
            <!doctype html><style>
                body { background: #fff; min-height: 2000px; margin: 0; }
                .ghw-top-header, .ghw-bottom-header, nav { background: #222; color: white; }
                nav { position: fixed; top: 0; width: 100%; }
                main a, h1.kbwc-title { color: #111; }
                main a { transition: all 0.3s; }
            </style>
            <header class="genk-header-wrapper">
              <div class="ghw-top-header">GenK</div>
              <div class="ghw-bottom-header">
                <div class="ghw-bottom-header-top"><svg id="logo"><rect fill="black" width="16" height="16"></rect></svg></div>
                <nav class="ghw-nav-header header-fixed">Mobile</nav>
              </div>
            </header>
            <main style="background: #fafafa">
                <h2><a class="gknews_title" href="/featured.chn">Featured news</a></h2>
                <h4 class="knswli-title"><a href="/latest.chn">Latest news</a></h4>
                <h1 class="kbwc-title">Article title</h1>
                <img id="photo"><p>Article text</p><span id="badge" style="background:#000;color:white">Badge</span>
            </main>
            """
        for (host, dark) in [("genk.vn", true), ("m.genk.vn", false), ("genk.vn.example", true)] {
            let url = try #require(URL(string: "https://\(host)/"))
            view.loadSimulatedRequest(URLRequest(url: url), responseHTML: html)
            let ready = "location.hostname === '\(host)' && document.readyState === 'complete'"
            for _ in 0..<100 {
                if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
            let values = try await view.callAsyncJavaScript("""
                await new Promise(resolve => setTimeout(resolve, 80));
                const computed = selector => getComputedStyle(document.querySelector(selector));
                return ['body', '.ghw-top-header', 'nav', 'main', '#badge'].map(s => computed(s).backgroundColor)
                    .concat(['html', 'nav', '#logo', '#photo'].map(s => computed(s).filter),
                            computed('#logo rect').fill);
                """, arguments: [:], in: nil, contentWorld: .page) as? [String]
            let black = "rgb(0, 0, 0)"
            let backgrounds = dark ? Array(repeating: black, count: 5)
                : ["rgb(255, 255, 255)", "rgb(34, 34, 34)", "rgb(34, 34, 34)", "rgb(250, 250, 250)", black]
            #expect(values == backgrounds + ["none", "none", "none", "none", black])
            let headlineRules = try await view.evaluateJavaScript("""
                [...document.querySelectorAll('main h1, main a[href]')].map(element => {
                    element.removeAttribute('data-kylmora-dark-text');
                    element.parentElement.removeAttribute('data-kylmora-dark-text');
                    // Recolored text does not transition; skip the site's fade back.
                    getComputedStyle(element).color;
                    element.getAnimations().forEach(animation => animation.finish());
                    const style = getComputedStyle(element);
                    return element.matches('a') ? [style.color, style.transitionProperty] : [style.color];
                })
                """) as? [[String]]
            #expect(headlineRules == (host == "genk.vn"
                ? [["rgb(147, 197, 253)", "none"], ["rgb(147, 197, 253)", "none"], ["rgb(229, 231, 235)"]]
                : [["rgb(17, 17, 17)", "all"], ["rgb(17, 17, 17)", "all"], ["rgb(17, 17, 17)"]]))
            let anchored = try await view.evaluateJavaScript("""
                window.scrollTo(0, 250);
                getComputedStyle(document.querySelector('nav')).position === 'fixed' &&
                    document.querySelector('nav').getBoundingClientRect().top === 0;
                """) as? Bool
            #expect(anchored == true)
        }
    }

    @Test("X keeps the sidebar Post button dark on hover",
          arguments: ["on", "off"])
    func xPostButtonContrast(option: String) async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // Use the hover declarations in an offscreen web view with no system pointer.
        let script = BoostCoordinator.bootstrapSource(boosts: [], darkModeSites: ["x.com": option])
            .replacingOccurrences(of: ":hover", with: "[data-test-hover]")
        configuration.userContentController.addUserScript(WKUserScript(
            source: script,
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 440), configuration: configuration)
        view.loadSimulatedRequest(URLRequest(url: URL(string: "https://x.com/home")!), responseHTML: """
            <!doctype html><style>
                body { background: white; }
                header a { background: #efefef; display: block; }
                header a[data-test-hover] { background: #d6d9db; }
                header a span { color: #171717; }
            </style>
            <header role="banner">
                <a href="/compose/post" data-testid="SideNav_NewTweet_Button"><div><span>Post</span></div></a>
                <a href="/i/premium" style="background-color:#1d9bf0">Subscribe</a>
            </header>
            """)
        let ready = "document.readyState === 'complete' && !!document.querySelector('[data-testid]')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
        let colors = try await view.callAsyncJavaScript("""
            const button = document.querySelector('[data-testid="SideNav_NewTweet_Button"]');
            const background = () => getComputedStyle(button).backgroundColor;
            const ordinary = background();
            button.setAttribute('data-test-hover', '');
            return [ordinary, background(), getComputedStyle(button.querySelector('span')).color,
                getComputedStyle(document.querySelector('a[href="/i/premium"]')).backgroundColor];
            """, arguments: [:], in: nil, contentWorld: .page) as? [String]
        #expect(colors == (option == "on"
            ? ["rgb(0, 0, 0)", "rgb(25, 27, 30)", "rgb(229, 231, 235)", "rgb(29, 155, 240)"]
            : ["rgb(239, 239, 239)", "rgb(214, 217, 219)", "rgb(23, 23, 23)", "rgb(29, 155, 240)"]))
    }

    @Test("Saved website choices are applied on navigation and preserve native dark pages")
    func websiteDarkModeOnNavigation() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let script = BoostCoordinator.bootstrapSource(boosts: [], darkModeSites: [
            "example.test": "on", "photos.example.test": "off"
        ])
        config.userContentController.addUserScript(WKUserScript(
            source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), configuration: config)

        for (host, background, dark) in [
            ("example.test", "#ffffff", true),
            ("photos.example.test", "#ffffff", false),
            ("native.example.test", "#181818", true)
        ] {
            let url = try #require(URL(string: "https://\(host)/"))
            view.loadSimulatedRequest(URLRequest(url: url), responseHTML:
                "<!doctype html><body style='background:\(background);min-height:100vh;margin:0'>Test</body>")
            let ready = "location.hostname === '\(host)' && document.readyState === 'complete'"
            for _ in 0..<100 {
                if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(try await view.evaluateJavaScript(ready) as? Bool == true)
            let background = try await view.callAsyncJavaScript("""
                await new Promise(resolve => setTimeout(resolve, 80));
                return getComputedStyle(document.body).backgroundColor;
                """, arguments: [:], in: nil, contentWorld: .page) as? String
            #expect(background == (dark ? "rgb(0, 0, 0)" : "rgb(255, 255, 255)"))
        }
    }

    @Test("Websites shows the Dark Mode selection when leaving the Page Zoom category")
    func websiteSettingsRefreshesChoice() throws {
        let controller = WebsitesSettingsViewController()
        let pane = controller.view
        let controls = UITestSupport.descendants(of: pane).compactMap { $0 as? SettingsChoiceControl }
        let control = try #require(controls.first)
        let expected = SiteSettingCategory.darkMode.option(
            SiteSettings.shared.state.defaultOption(for: .darkMode)
        )?.title
        controller.show(.darkMode)
        #expect(control.accessibilityValue() as? String == expected)
    }

    @Test("On and Off are saved independently across a new settings instance")
    func persistentWebsiteChoices() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("site-settings.json")
        let settings = SiteSettings(file: file)
        settings.update {
            $0.set("on", for: "https://www.example.com/page", in: .darkMode)
            $0.set("off", for: "images.example.com", in: .darkMode)
        }
        let reopened = SiteSettings(file: file)
        #expect(reopened.resolve(.darkMode, for: URL(string: "https://www.example.com/other")) == "on")
        #expect(reopened.resolve(.darkMode, for: URL(string: "https://images.example.com/")) == "off")
        #expect(reopened.resolve(.darkMode, for: URL(string: "https://other.example")) == "automatic")
        let boosts = BoostStore(folder: folder)
        boosts.save(Boost(host: "*", isDarkModeEnabled: true))
        let coordinator = BoostCoordinator(store: boosts, siteSettings: reopened)
        #expect(coordinator.wantsDarkMode(for: URL(string: "https://www.example.com/other")))
        #expect(!coordinator.wantsDarkMode(for: URL(string: "https://images.example.com/")))
        #expect(coordinator.wantsDarkMode(for: URL(string: "https://other.example")))
    }
}
