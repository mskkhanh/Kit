import Foundation

/// A user rule that hides an element on one domain and can be removed live.
struct HiddenElementRule: Equatable, Hashable {
    let host: String
    let selector: String

    var line: String { "\(host)##\(selector)" }

    init?(line: String) {
        guard let delimiter = line.range(of: "##") else { return nil }
        let host = line[..<delimiter.lowerBound].trimmingCharacters(in: .whitespaces)
        let selector = line[delimiter.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty,
              host.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                  || (97...122).contains($0) || $0 == 45 || $0 == 46 }),
              !host.hasPrefix("."), !host.hasSuffix("."), !host.contains(".."),
              !selector.unicodeScalars.contains(where: CharacterSet.newlines.contains),
              AdblockRuleConverter.hidingRule(domains: host, selector: selector) != nil
        else { return nil }
        self.host = host.lowercased()
        self.selector = selector
    }

    func matches(host pageHost: String) -> Bool {
        pageHost == host || pageHost.hasSuffix("." + host)
    }

    /// Gives rules saved by older Kit builds a label from their CSS selector.
    var fallbackDescription: String {
        let token = selector.matches(of: /[#.]([\w-]+)/).last?.output.1
            ?? selector.matches(of: /[A-Za-z][\w-]*/).last?.output
        let words = token?.split(whereSeparator: { $0 == "-" || $0 == "_" }) ?? []
        return words.isEmpty ? selector : words.joined(separator: " ").capitalized
    }

    /// One stylesheet per main document. Replacing it also removes the old
    /// declarations, including from pages restored through the back-forward cache.
    static let documentScript = #"""
    (() => {
      const bridge = window.webkit.messageHandlers.elementPicker;
      if (location.protocol !== 'http:' && location.protocol !== 'https:') return;
      let sheet;
      let revision = 0;
      window.__kitSetHiddenElements = (selectors, nextRevision) => {
        if (nextRevision < revision) return;
        revision = nextRevision;
        const rules = [];
        for (const selector of selectors) {
          try {
            document.querySelector(selector);
            rules.push(selector + ' { display: none !important; }');
          } catch (_) {
            // A rule imported from a text file can contain unsupported CSS.
          }
        }
        if (!rules.length) {
          if (sheet) document.adoptedStyleSheets = document.adoptedStyleSheets.filter(item => item !== sheet);
          sheet = null;
          return;
        }
        sheet ??= new CSSStyleSheet();
        sheet.replaceSync(rules.join('\n'));
        if (!document.adoptedStyleSheets.includes(sheet)) {
          document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
        }
      };

      function refresh() {
        bridge.postMessage({ action: 'loadRules' }).then(result => {
          window.__kitSetHiddenElements(result.selectors, result.revision);
        }).catch(() => {});
      }
      refresh();
      window.addEventListener('pageshow', event => { if (event.persisted) refresh(); });
    })();
    """#
}
