import AppKit
import WebKit
import LocalAuthentication

/// Fills saved logins into pages and offers to save new ones, backed by Kit's
/// own password vault (see `PasswordVault`), which the user fills by importing
/// the Passwords app's export. A small script in each frame watches login
/// fields and, when the user goes into one, asks native for a login; on
/// submit it hands the typed login back to be saved.
///
/// The site a request is for is read from the frame's security origin, never
/// from the page, so a page can only ever reach the logins saved for its own
/// site -- the one boundary that makes exposing this to page JavaScript safe.
@MainActor
final class PasswordAutofill: NSObject {
    static let shared = PasswordAutofill()
    private let settings: Settings
    var vault: PasswordVault
    /// Off in tests, which must not touch the real Keychain.
    var migratesLegacyKeychain = true

    init(settings: Settings = .shared, vault: PasswordVault = .shared) {
        self.settings = settings
        self.vault = vault
        super.init()
    }
    private static let messageName = "kylmoraPasswords"
    private static let migratedKey = "passwordVaultMigratedLegacyKeychain"

    func attach(_ controller: WKUserContentController) {
        controller.addScriptMessageHandler(self, contentWorld: .page, name: Self.messageName)
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
    }

    // MARK: - Backing the script

    private var enabled: Bool { settings.passwordProvider == .keychain }

    private func logins(for host: String) -> [VaultLogin] {
        guard enabled, settings.passwordOfferAutofill, !host.isEmpty else { return [] }
        _ = try? vault.open()
        migrateLegacyItemsIfNeeded()
        return vault.logins(forPageHost: host)
    }

    /// Logins an earlier Kit wrote straight into the Keychain move into the
    /// vault once, so nothing saved before is lost.
    private func migrateLegacyItemsIfNeeded() {
        let defaults = UserDefaults.standard
        guard migratesLegacyKeychain, vault.isOpen, !defaults.bool(forKey: Self.migratedKey) else { return }
        defaults.set(true, forKey: Self.migratedKey)
        guard KeychainPasswordStore.hasLegacyItems() else { return }
        let legacy = KeychainPasswordStore.all().map {
            VaultLogin(host: $0.host, username: $0.username, password: $0.password)
        }
        _ = try? vault.importLogins(legacy)
    }

    /// Touch ID (or the login password) before a saved password is given to a
    /// page, when the setting asks for it. A Mac that can do neither falls
    /// through so autofill still works.
    private func authorize(host: String) async -> Bool {
        guard settings.passwordUsesTouchID else { return true }
        let context = LAContext()
        context.localizedFallbackTitle = "Enter Password"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return true }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "fill your password for \(host)") { success, _ in
                continuation.resume(returning: success)
            }
        }
    }

    /// With more than one login for the site, a menu just under the field
    /// lets the user pick which; usernames are not secret, so this comes
    /// before Touch ID. `fieldRect` is in the top page's CSS pixels.
    private func choose(from logins: [VaultLogin], in webView: WKWebView?, fieldRect: NSRect?) -> VaultLogin? {
        let logins = Self.distinct(logins)
        guard logins.count > 1 else { return logins.first }
        guard let webView, let window = webView.window else { return logins.first }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let heading = NSMenuItem(title: "Fill password for", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)
        final class Picker: NSObject {
            var chosen: Int?
            @objc func pick(_ sender: NSMenuItem) { chosen = sender.tag }
        }
        let picker = Picker()
        let repeated = Dictionary(grouping: logins, by: { $0.username.lowercased() }).filter { $0.value.count > 1 }
        for (index, login) in logins.prefix(30).enumerated() {
            var name = login.username.isEmpty ? "(no username)" : login.username
            // The same account saved under two addresses: say which.
            if repeated[login.username.lowercased()] != nil { name += "  \u{2014}  \(login.host)" }
            let item = NSMenuItem(title: name, action: #selector(Picker.pick(_:)), keyEquivalent: "")
            item.target = picker
            item.tag = index
            menu.addItem(item)
        }
        let screenPoint: NSPoint
        if let fieldRect {
            // CSS pixels to view points, then down from the top of the view.
            let scale = webView.pageZoom * webView.magnification
            let bottom = fieldRect.maxY * scale + 4
            let left = fieldRect.minX * scale
            let inView = NSPoint(x: left, y: webView.isFlipped ? bottom : webView.bounds.height - bottom)
            screenPoint = window.convertPoint(toScreen: webView.convert(inView, to: nil))
        } else {
            screenPoint = NSEvent.mouseLocation
        }
        // Popped up in no view: inside the web view, WebKit would treat it as
        // its context menu and add the page's items to it.
        menu.popUp(positioning: nil, at: screenPoint, in: nil)
        guard let chosen = picker.chosen else { return nil }
        return logins[chosen]
    }

    /// One row per account: the same username and password saved for two
    /// addresses of a site shows once, the closest address kept.
    static func distinct(_ logins: [VaultLogin]) -> [VaultLogin] {
        var seen = Set<String>()
        return logins.filter { seen.insert($0.username.lowercased() + "\u{0}" + $0.password).inserted }
    }

    /// Where the field is in the top page, for a field inside a frame: the
    /// frame element that has focus in the top page, plus the field's place
    /// inside it. Read in Kit's own script world, so the page cannot move it.
    private func topPageRect(of rect: NSRect, in webView: WKWebView) async -> NSRect? {
        let script = """
        let el = document.activeElement;
        if (!el || (el.tagName !== 'IFRAME' && el.tagName !== 'FRAME')) return null;
        const r = el.getBoundingClientRect();
        const cs = getComputedStyle(el);
        return { x: r.left + el.clientLeft + parseFloat(cs.paddingLeft || 0), y: r.top + el.clientTop + parseFloat(cs.paddingTop || 0) };
        """
        guard let offset = try? await webView.callAsyncJavaScript(script, contentWorld: .defaultClient) as? [String: Any],
              let x = (offset["x"] as? NSNumber)?.doubleValue, let y = (offset["y"] as? NSNumber)?.doubleValue else { return nil }
        return rect.offsetBy(dx: x, dy: y)
    }

    private func offerToSave(host: String, username: String, password: String) {
        guard enabled, settings.passwordOfferSave, !host.isEmpty, !password.isEmpty else { return }
        let existing = vault.logins(forPageHost: host).filter { $0.host == host }
        // Nothing to do if this exact login is already stored for the site.
        if vault.logins(forPageHost: host).contains(where: { $0.username == username && $0.password == password }) { return }
        let updating = existing.contains { $0.username == username }
        let alert = NSAlert()
        alert.messageText = updating ? "Update the password for \(host)?" : "Save this password for \(host)?"
        alert.informativeText = username.isEmpty ? "Kit can fill it in for you next time." : "Username: \(username)"
        alert.addButton(withTitle: updating ? "Update" : "Save Password")
        alert.addButton(withTitle: "Not Now")
        if alert.runModal() == .alertFirstButtonReturn {
            vault.save(host: host, username: username, password: password)
        }
    }

    private static func rect(from value: Any?) -> NSRect? {
        guard let dict = value as? [String: Any],
              let x = (dict["x"] as? NSNumber)?.doubleValue, let y = (dict["y"] as? NSNumber)?.doubleValue,
              let width = (dict["width"] as? NSNumber)?.doubleValue, let height = (dict["height"] as? NSNumber)?.doubleValue
        else { return nil }
        return NSRect(x: x, y: y, width: width, height: height)
    }
}

extension PasswordAutofill: WKScriptMessageHandlerWithReply {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let action = body["action"] as? String else { return (nil, nil) }
        let origin = message.frameInfo.securityOrigin
        let host = origin.host.lowercased()
        let scheme = origin.protocol.lowercased()
        guard scheme == "https" || scheme == "http" else { return (nil, nil) }
        switch action {
        case "lookup":
            var found = logins(for: host)
            // A later step of the same sign-in keeps the account picked earlier.
            if let hint = body["username"] as? String, !hint.isEmpty {
                let same = found.filter { $0.username.caseInsensitiveCompare(hint) == .orderedSame }
                if !same.isEmpty { found = same }
            }
            guard !found.isEmpty else { return (nil, nil) }
            var fieldRect = Self.rect(from: body["rect"])
            if !message.frameInfo.isMainFrame, let rect = fieldRect, let webView = message.webView {
                fieldRect = await topPageRect(of: rect, in: webView)
            }
            guard let login = choose(from: found, in: message.webView, fieldRect: fieldRect) else { return (nil, nil) }
            let usernameOnly = (body["usernameOnly"] as? Bool) ?? false
            if usernameOnly {
                return (["username": login.username], nil)
            }
            guard await authorize(host: host) else { return (nil, nil) }
            return ([
                "username": login.username,
                "password": login.password,
                "submit": settings.passwordSubmitAutomatically
            ], nil)
        case "save":
            // Show the prompt on the next tick rather than blocking the reply
            // handler with a modal while the page is navigating away on submit.
            let username = body["username"] as? String ?? ""
            let password = body["password"] as? String ?? ""
            Task { self.offerToSave(host: host, username: username, password: password) }
            return (nil, nil)
        default:
            return (nil, nil)
        }
    }
}

private extension PasswordAutofill {
    /// Runs in the page: wires a login form's fields so a click fills the saved
    /// login, and reports the typed login on submit so it can be saved. It asks
    /// native for the credential only on focus, so a saved site prompts (and
    /// Touch ID fires) when the user goes to sign in, not on every page load.
    static let script = """
    (function() {
      const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kylmoraPasswords;
      if (!handler) return;
      let filled = false;
      let asking = false;
      let chosenUser = '';

      function setValue(el, value) {
        try {
          const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
          setter.call(el, value);
        } catch (e) { el.value = value; }
        el.dispatchEvent(new Event('input', { bubbles: true }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
      }

      function visible(el) {
        if (el.disabled || el.readOnly) return false;
        const r = el.getBoundingClientRect();
        return r.width > 0 && r.height > 0;
      }

      function textLike(el) {
        const t = (el.type || 'text').toLowerCase();
        return t === 'text' || t === 'email' || t === 'tel';
      }

      function usernameNear(pw, root) {
        const inputs = Array.prototype.slice.call((root || document).querySelectorAll('input'));
        const i = inputs.indexOf(pw);
        for (let j = i - 1; j >= 0; j--) {
          if (textLike(inputs[j]) && visible(inputs[j])) return inputs[j];
        }
        for (let j = i - 1; j >= 0; j--) {
          if (textLike(inputs[j])) return inputs[j];
        }
        return null;
      }

      // A sign-in step that asks for the account first (Google, Microsoft, Apple).
      function looksLikeUsername(el) {
        if (!textLike(el)) return false;
        const ac = (el.getAttribute('autocomplete') || '').toLowerCase();
        if (ac.indexOf('username') >= 0 || ac === 'email' || ac.indexOf('webauthn') >= 0) return true;
        if ((el.type || '').toLowerCase() === 'email') return true;
        const hint = [el.name, el.id, el.getAttribute('aria-label'), el.placeholder].join(' ');
        return /user.?name|login|e-?mail|identifier|account|\\buser\\b/i.test(hint) && !/search/i.test(hint);
      }

      function rectOf(el) {
        const r = el.getBoundingClientRect();
        return { x: r.left, y: r.top, width: r.width, height: r.height };
      }

      async function fillInto(pw, user) {
        if (filled || asking) return;
        asking = true;
        try {
          const anchor = pw || user;
          const creds = await handler.postMessage({ action: 'lookup', usernameOnly: !pw, rect: rectOf(anchor), username: chosenUser || (user && user.value) || '' });
          if (!creds) return;
          filled = true;
          if (creds.username) chosenUser = creds.username;
          const u = user || (pw ? usernameNear(pw) : null);
          if (u && creds.username && !u.value) setValue(u, creds.username);
          if (pw && creds.password) setValue(pw, creds.password);
          if (pw && creds.submit && pw.form && pw.form.requestSubmit) pw.form.requestSubmit();
        } catch (e) {
        } finally {
          asking = false;
        }
      }

      function wire() {
        const passwords = Array.prototype.filter.call(document.querySelectorAll('input[type="password"]'), function(el) {
          const ac = (el.getAttribute('autocomplete') || '').toLowerCase();
          return ac !== 'new-password';
        });
        if (passwords.length) {
          for (const pw of passwords) {
            if (pw.dataset.kylmoraWired) continue;
            pw.dataset.kylmoraWired = '1';
            filled = false;
            pw.addEventListener('focus', function() { fillInto(pw, null); });
            const user = usernameNear(pw);
            if (user && !user.dataset.kylmoraWired) {
              user.dataset.kylmoraWired = '1';
              user.addEventListener('focus', function() { fillInto(pw, user); });
            }
          }
          return;
        }
        for (const el of document.querySelectorAll('input')) {
          if (el.dataset.kylmoraWired || !looksLikeUsername(el)) continue;
          el.dataset.kylmoraWired = '1';
          el.addEventListener('focus', function() {
            // The password field may have arrived since this was wired.
            const pw = document.querySelector('input[type="password"]');
            fillInto(pw && visible(pw) ? pw : null, el);
          });
        }
      }

      document.addEventListener('submit', function(e) {
        const form = e.target;
        if (!form || !form.querySelectorAll) return;
        const pw = form.querySelector('input[type="password"]');
        if (!pw || !pw.value) return;
        const user = usernameNear(pw, form);
        const typed = user && user.value ? user.value : chosenUser;
        handler.postMessage({ action: 'save', username: typed || '', password: pw.value });
      }, true);

      wire();
      new MutationObserver(function() { wire(); }).observe(document.documentElement, { childList: true, subtree: true });
    })();
    """
}
