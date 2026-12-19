import AppKit

/// The browser window owns focus and pointer dispatch for its toolbar.
///
/// WebKit moves first responder to its web view whenever a page focuses an
/// element -- an autofocused search box on a new-tab page does it the moment
/// the page appears. If the command bar is open at that moment the keystrokes
/// meant for the bar land in the page instead, with the bar still showing its
/// placeholder. The window controller installs a policy that refuses such a
/// move while the bar is open; everything else passes through unchanged.
@MainActor
final class BrowserWindow: NSWindow {
    /// Answers whether `responder` may take first responder now. Nil allows
    /// everything, which is `NSWindow`'s own behaviour.
    var focusPolicy: ((NSResponder?) -> Bool)?
    var onPointerDown: ((NSPoint) -> Void)?
    weak var tabStrip: TabStripView?
    private weak var pressedTab: TabStripCell?
    private weak var pressedTabButton: IconButton?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .rightMouseDown, .otherMouseDown:
            onPointerDown?(event.locationInWindow)
        case .mouseMoved, .mouseEntered, .mouseExited, .cursorUpdate, .scrollWheel:
            super.sendEvent(event)
            let cursor = updateTabHover(at: event.locationInWindow)
            if isKeyWindow { cursor?.set() }
            return
        case .leftMouseDown:
            onPointerDown?(event.locationInWindow)
            pressedTab = nil
            pressedTabButton = nil
            if let tab = toolbarTab(at: event.locationInWindow) {
                if let button = tab.toolbarButton(at: event.locationInWindow) {
                    pressedTabButton = button
                    return
                }
                if tab.isActive {
                    if tab.beginAddressEditing(at: event.locationInWindow) { return }
                    break
                }
                pressedTab = tab
                tab.mouseDown(with: event)
                return
            }
            if event.clickCount == 2, !styleMask.contains(.fullScreen),
               let toolbar = (contentView as? ContentContainerView)?.topBar,
               let hit = contentHit(at: event.locationInWindow), toolbar.isBackgroundHit(hit) {
                performZoom(nil)
                return
            }
        case .leftMouseDragged, .leftMouseUp:
            if let button = pressedTabButton {
                if event.type == .leftMouseUp {
                    pressedTabButton = nil
                    if toolbarTab(at: event.locationInWindow)?.toolbarButton(at: event.locationInWindow) === button {
                        button.performClick(nil)
                    }
                }
                return
            }
            if let tab = pressedTab {
                if event.type == .leftMouseUp { pressedTab = nil }
                guard !BrowserLockManager.shared.isLocked, attachedSheet == nil,
                      tab.window === self, !tab.isHiddenOrHasHiddenAncestor else { return }
                if event.type == .leftMouseUp {
                    tab.mouseUp(with: event)
                } else {
                    tab.mouseDragged(with: event)
                }
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    /// The title bar and scroll view can consume events destined for a
    /// child view. Resolve hover at the window using the same geometry as a click.
    @discardableResult
    func updateTabHover(at location: NSPoint) -> NSCursor? {
        let tab = toolbarTab(at: location)
        tabStrip?.setHoveredCell(tab)
        return tab?.pointerCursor(at: location)
    }

    func refreshTabHover() {
        guard isKeyWindow else { return }
        updateTabHover(at: mouseLocationOutsideOfEventStream)?.set()
    }

    override func becomeKey() {
        super.becomeKey()
        refreshTabHover()
    }

    override func resignKey() {
        super.resignKey()
        tabStrip?.setHoveredCell(nil)
    }

    private func toolbarTab(at location: NSPoint) -> TabStripCell? {
        guard let tabStrip, !tabStrip.isHiddenOrHasHiddenAncestor,
              let tab = tabStrip.visibleCell(at: location),
              let hit = contentHit(at: location),
              hit === tabStrip || hit.isDescendant(of: tabStrip)
        else { return nil }
        return tab
    }

    private func contentHit(at location: NSPoint) -> NSView? {
        guard attachedSheet == nil, !BrowserLockManager.shared.isLocked,
              let contentView, let container = contentView.superview else { return nil }
        // An overlay can cover the toolbar. Hit-test the entire content tree
        // before treating the press as a toolbar action.
        return contentView.hitTest(container.convert(location, from: nil))
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if let focusPolicy, !focusPolicy(responder) { return false }
        return super.makeFirstResponder(responder)
    }
}
