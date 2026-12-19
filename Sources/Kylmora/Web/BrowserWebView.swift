import AppKit
import WebKit

@MainActor
final class BrowserWebView: WKWebView {
    var contextMenuTarget: (link: URL?, image: URL?, time: Date)?

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        let target = contextMenuTarget.flatMap { Date().timeIntervalSince($0.time) < 1 ? $0 : nil }
        contextMenuTarget = nil
        ContextMenuManager.shared.customize(
            menu: menu, for: self, event: event, pendingLink: target?.link, pendingImage: target?.image
        )
    }
}
