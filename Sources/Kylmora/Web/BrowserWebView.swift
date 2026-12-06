import AppKit
import WebKit

@MainActor
final class BrowserWebView: WKWebView {
    var contextMenuLink: (url: URL, time: Date)?

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        let link = contextMenuLink.flatMap { Date().timeIntervalSince($0.time) < 1 ? $0.url : nil }
        contextMenuLink = nil
        ContextMenuManager.shared.customize(menu: menu, for: self, event: event, pendingLink: link)
    }
}
