import AppKit
import Testing
@testable import Kylmora

@Suite("Browser Escape handling")
@MainActor
struct BrowserEscapeTests {
    @Test("A browser Escape command is safe in regular mode and exits Zen Mode")
    func escapeCommand() throws {
        let settings = Settings.shared
        let previousZenMode = settings.zenModeEnabled
        settings.zenModeEnabled = false
        defer { settings.zenModeEnabled = previousZenMode }

        let controller = BrowserWindowController(session: TestSession.make().0)
        let content = try #require(controller.window?.contentViewController as? WebContentViewController)
        let cancel = #selector(NSResponder.cancelOperation(_:))

        controller.doCommand(by: cancel)
        #expect(!content.topBar.isHidden)

        controller.toggleZenMode(nil)
        #expect(content.topBar.isHidden)
        controller.doCommand(by: cancel)
        #expect(!content.topBar.isHidden)
        #expect(!settings.zenModeEnabled)
    }
}
