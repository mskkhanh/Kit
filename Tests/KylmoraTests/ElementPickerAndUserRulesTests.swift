import AppKit
import Foundation
import Testing
import WebKit
@testable import Kylmora

@Suite("User Rules and Element Picker")
struct ElementPickerAndUserRulesTests {
    @Test("Custom user rules convert properly to WebKit hiding rules")
    func userRulesConvert() {
        let converter = AdblockRuleConverter()
        let rulesText = """
        ! My custom rules
        example.com##.sponsored-banner
        nytimes.com##div#newsletter-popup
        ##.global-annoyance
        ||bad-tracker.example.com^
        @@||whitelisted.example.com^
        """
        let output = converter.convert(rulesText)
        #expect(output.rules.count == 5)

        // Hiding rules
        let hidingRules = output.rules.filter { $0.actionType == "css-display-none" }
        #expect(hidingRules.count == 3)
        #expect(hidingRules.contains { $0.selector == ".sponsored-banner" && $0.ifDomain == ["*example.com"] })
        #expect(hidingRules.contains { $0.selector == "div#newsletter-popup" && $0.ifDomain == ["*nytimes.com"] })
        #expect(hidingRules.contains { $0.selector == ".global-annoyance" && $0.ifDomain == nil })

        // Network rules
        let networkRules = output.rules.filter { $0.actionType == "block" }
        #expect(networkRules.count == 1)

        // Exception rules
        let exceptionRules = output.rules.filter { $0.actionType == "ignore-previous-rules" }
        #expect(exceptionRules.count == 1)
    }

    @Test("User rules text persists in Settings and rounds-trip")
    @MainActor
    func userRulesSettingsPersistence() {
        let defaults = UserDefaults(suiteName: "kylmora.tests.userrules.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)

        #expect(settings.userRulesText.isEmpty)
        #expect(settings.autoRejectCookieBanners == true)
        #expect(settings.customFilterLists.isEmpty)

        settings.userRulesText = "example.com##.ad\n||tracker.com^"
        settings.autoRejectCookieBanners = false

        let customList = CustomFilterList(
            name: "Test List",
            url: URL(string: "https://example.com/filters.txt")!,
            isEnabled: true
        )
        settings.customFilterLists = [customList]

        let reloaded = Settings(defaults: defaults)
        #expect(reloaded.userRulesText == "example.com##.ad\n||tracker.com^")
        #expect(reloaded.autoRejectCookieBanners == false)
        #expect(reloaded.customFilterLists.count == 1)
        #expect(reloaded.customFilterLists[0].name == "Test List")
        #expect(reloaded.customFilterLists[0].url == URL(string: "https://example.com/filters.txt")!)
        #expect(reloaded.customFilterLists[0].isEnabled == true)
    }

    @Test("ContentBlocker addUserRule appends rule and formats with newline")
    @MainActor
    func contentBlockerAddUserRule() {
        let defaults = UserDefaults(suiteName: "kylmora.tests.addrule.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        let blocker = ContentBlocker(settings: settings)

        blocker.addUserRule("example.com##.first-banner")
        #expect(settings.userRulesText.contains("example.com##.first-banner\n"))

        blocker.addUserRule("example.com##.second-banner")
        #expect(settings.userRulesText.contains("example.com##.first-banner\nexample.com##.second-banner\n"))
    }

    @Test("Element picker script produces non-empty isolated injection payload")
    func elementPickerScriptPayload() {
        let script = ElementPickerScript.script
        #expect(!script.isEmpty)
        #expect(script.contains("kylmora-element-picker-root"))
        #expect(script.contains("attachShadow"))
        #expect(script.contains("createRule"))
    }

    @Test("Drag the picker off a covered element, then select and hide that element")
    @MainActor
    func dragPicker() async throws {
        let (view, blocker, _) = makePickerPage()
        let url = URL(string: "https://picker.test/article")!
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: """
            <!doctype html><button id="covered" style="position:fixed;bottom:48px;left:48%">Video suggestions</button>
            """)
        try await waitFor(view, expression: "!!document.querySelector('#covered')")

        let position = try await view.callAsyncJavaScript("""
            \(ElementPickerScript.script)
            const shadow = document.getElementById('kylmora-element-picker-root').shadowRoot;
            const header = shadow.querySelector('.hud-header');
            const rect = () => shadow.querySelector('.hud-bar').getBoundingClientRect();
            header.setPointerCapture = () => {};
            const oldTop = rect().top;
            const button = document.getElementById('covered');
            const target = button.getBoundingClientRect();
            const wasCovered = document.elementFromPoint(target.x + 4, target.y + 4) !== button;
            const pointer = (type, x, y) => header.dispatchEvent(
              new PointerEvent(type, { pointerId: 1, button: 0, clientX: x, clientY: y }));
            pointer('pointerdown', rect().left + 10, oldTop + 10);
            pointer('pointermove', 40, 35);
            pointer('lostpointercapture', 40, 35);
            shadow.querySelector('.pick-surface').dispatchEvent(new MouseEvent('click', {
              bubbles: true, composed: true, clientX: target.x + 4, clientY: target.y + 4
            }));
            const value = shadow.getElementById('kylmora-selector-input').value;
            shadow.getElementById('kylmora-create-btn').click();
            return [Math.round(rect().left), Math.round(rect().top), wasCovered, value];
            """, arguments: [:], in: nil, contentWorld: .defaultClient) as? [Any]
        #expect(position?[0] as? Int == 30)
        #expect(position?[1] as? Int == 25)
        #expect(position?[2] as? Bool == true)
        #expect(position?[3] as? String == "#covered")
        try await waitFor(view, expression: "getComputedStyle(document.querySelector('#covered')).display === 'none'")
        #expect(blocker.hiddenElementRules(for: url).map(\.selector) == ["#covered"])
    }

    @Test("H saves a clicked element or iframe while hovering and editing leave the picker open",
          arguments: [false, true])
    @MainActor
    func blockWithH(frame: Bool) async throws {
        let (view, blocker, settings) = makePickerPage()
        let url = URL(string: "https://picker.test/article")!
        let target = frame
            ? #"<iframe id="target" sandbox srcdoc="<button>Ad</button>"></iframe>"#
            : #"<button id="target">Suggestions</button>"#
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<!doctype html>\(target)<p>Article</p>")
        try await waitFor(view, expression: "!!document.getElementById('target')")

        let checks = try await view.callAsyncJavaScript("""
            \(ElementPickerScript.script)
            const host = document.getElementById('kylmora-element-picker-root');
            const shadow = host.shadowRoot;
            const picker = shadow.querySelector('.hud-bar');
            const surface = shadow.querySelector('.pick-surface');
            const input = shadow.getElementById('kylmora-selector-input');
            const block = shadow.getElementById('kylmora-create-btn');
            const target = document.getElementById('target');
            const rect = target.getBoundingClientRect();
            const x = rect.left + 8, y = rect.top + 8;
            const safeHit = document.elementFromPoint(x, y) === host
                && document.elementsFromPoint(x, y).includes(target);
            const mouse = type => surface.dispatchEvent(new MouseEvent(type, {
                bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y
            }));
            const key = (target, options = {}) => target.dispatchEvent(new KeyboardEvent('keydown', {
                key: 'h', bubbles: true, cancelable: true, composed: true, ...options
            }));
            mouse('mousemove');
            const hoverOnly = input.value === '#target' && key(target) && !block.disabled;
            mouse('click');
            const pickerFocused = shadow.activeElement === picker;
            input.focus();
            const typingAllowed = key(input) && !block.disabled;
            picker.focus();
            const modifierAllowed = key(picker, {metaKey: true}) && !block.disabled;
            const consumed = !key(picker);
            return [safeHit, hoverOnly, pickerFocused, typingAllowed, modifierAllowed, consumed];
            """, arguments: [:], in: nil, contentWorld: .defaultClient) as? [Bool]
        #expect(checks == [true, true, true, true, true, true])
        try await waitFor(view, expression: """
            !document.getElementById('kylmora-element-picker-root') &&
              getComputedStyle(document.getElementById('target')).display === 'none'
            """)
        #expect(blocker.hiddenElementRules(for: url).map(\.selector) == ["#target"])
        #expect(settings.userRulesText.contains("picker.test###target"))
    }

    @Test("A saved rule can be unhidden live from the site's list while other rules stay saved")
    @MainActor
    func unhideFromList() async throws {
        let (view, blocker, settings) = makePickerPage()
        let url = URL(string: "https://picker.test/article")!
        settings.userRulesText = """
            ! Keep this comment
            picker.test##.video-suggestions
            picker.test##.chat-pane
            other.test##.navigation
            ##.shared-banner
            """
        blocker.compileUserRules()
        let rule = try #require(blocker.hiddenElementRules(for: url).first)
        #expect(blocker.description(for: rule) == "Video Suggestions")
        blocker.addHiddenElement(rule, description: "Related videos")
        #expect(blocker.description(for: rule) == "Related videos")
        let article = """
            <!doctype html><main class="video-suggestions">Suggestions</main><aside class="chat-pane">Chat</aside>
            """
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: article)
        try await waitFor(view, expression: "getComputedStyle(document.querySelector('.video-suggestions')).display === 'none'")
        _ = try await view.evaluateJavaScript("window.__loadedBeforeUnhide = true")

        let list = HiddenElementsViewController(url: url, blocker: blocker) {}
        let table = try #require(UITestSupport.descendants(of: list.view).compactMap { $0 as? NSTableView }.first)
        #expect(table.numberOfRows == 2)
        let cell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let remove = try #require(UITestSupport.descendants(of: cell).compactMap { $0 as? NSButton }.first)
        #expect(remove.alphaValue == 0)
        #expect(remove.accessibilityLabel() == "Unhide Related videos")
        cell.mouseEntered(with: NSEvent())
        #expect(remove.alphaValue == 1)
        cell.mouseExited(with: NSEvent())
        #expect(remove.alphaValue == 0)
        cell.mouseEntered(with: NSEvent())
        remove.performClick(nil)

        try await waitFor(view, expression: """
            window.__loadedBeforeUnhide === true
              && getComputedStyle(document.querySelector('.video-suggestions')).display !== 'none'
              && getComputedStyle(document.querySelector('.chat-pane')).display === 'none'
            """)
        #expect(table.numberOfRows == 1)
        #expect(blocker.hiddenElementRules(for: url).map(\.selector) == [".chat-pane"])
        #expect(settings.userRulesText.contains("other.test##.navigation"))
        #expect(settings.userRulesText.contains("##.shared-banner"))
        #expect(settings.userRulesText.hasPrefix("! Keep this comment"))
        #expect(settings.hiddenElementDescriptions[rule.line] == nil)
        view.loadSimulatedRequest(URLRequest(url: url.appending(path: "again")), responseHTML: article)
        try await waitFor(view, expression: """
            location.pathname.endsWith('/again')
              && getComputedStyle(document.querySelector('.video-suggestions')).display !== 'none'
              && getComputedStyle(document.querySelector('.chat-pane')).display === 'none'
            """)
    }

    @MainActor
    private func makePickerPage() -> (WKWebView, ContentBlocker, Settings) {
        let defaults = UserDefaults(suiteName: "kit.tests.picker.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        let blocker = ContentBlocker(settings: settings)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        ElementPickerCoordinator(blocker: blocker).attach(configuration.userContentController)
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 480), configuration: configuration)
        blocker.track(view)
        return (view, blocker, settings)
    }

    @MainActor
    private func waitFor(_ view: WKWebView, expression: String) async throws {
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(expression)) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await view.evaluateJavaScript(expression) as? Bool == true)
    }

    @Test("Cookie consent auto-reject script contains major CMP handlers")
    @MainActor
    func cookieConsentScriptCoverage() {
        let script = CookieConsentAutoReject.source
        #expect(!script.isEmpty)
        #expect(script.contains("onetrust"))
        #expect(script.contains("CybotCookiebot"))
        #expect(script.contains("didomi"))
        #expect(script.contains("truste"))
        #expect(script.contains("usercentrics"))
        #expect(script.contains("unfreezeScroll"))
    }

    @Test("Per-site content blocking toggle respects whitelisting")
    @MainActor
    func perSiteContentBlockingToggle() {
        let file = FileManager.default.temporaryDirectory.appending(path: "kylmora-site-rules-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let sites = SiteSettings(file: file)

        let url = URL(string: "https://news.example.com/article")!
        let host = SiteSettings.normalise("news.example.com")

        // Built-in default is "on"
        #expect(sites.blocksContent(for: url) == true)

        // Turn off (whitelist this site)
        sites.update { $0.set("off", for: host, in: .contentBlockers) }
        #expect(sites.blocksContent(for: url) == false)

        // Turn on again
        sites.update { $0.set("on", for: host, in: .contentBlockers) }
        #expect(sites.blocksContent(for: url) == true)
    }

    @Test("ContentBlocker change notifications reach every subscriber")
    @MainActor
    func changeObserversAreMulticast() {
        let defaults = UserDefaults(suiteName: "kylmora.tests.multicast.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        let blocker = ContentBlocker(settings: settings)

        var first = 0
        var second = 0
        var legacy = 0
        let token1 = blocker.addChangeObserver { first += 1 }
        let token2 = blocker.addChangeObserver { second += 1 }
        blocker.onChange = { legacy += 1 }

        // Every subscriber sees the same events (compiles announce fetching,
        // readiness and the final refresh, so the count is not exactly one).
        blocker.preferencesChanged()
        #expect(first > 0)
        #expect(first == second)
        #expect(second == legacy)

        // Removing one observer leaves the others firing.
        blocker.removeChangeObserver(token1)
        blocker.preferencesChanged()
        let frozen = first
        #expect(second > frozen)
        #expect(second == legacy)
        #expect(first == frozen)

        // Replacing the legacy slot does not disturb added observers.
        blocker.onChange = { legacy += 1000 }
        blocker.preferencesChanged()
        #expect(first == frozen)
        #expect(second > frozen)
        #expect(legacy >= 1000)
        _ = token2
    }
}
