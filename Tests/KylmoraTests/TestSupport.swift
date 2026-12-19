import AppKit

/// A menu delegate that does nothing, for building the main menu in tests.
@MainActor
final class MenuDelegateStub: NSObject, NSMenuDelegate {
    override init() {
        MainActor.assumeIsolated { _ = NSApplication.shared }
        super.init()
    }
}
