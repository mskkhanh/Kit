import AppKit
import Testing
@testable import Kylmora

@Suite("Settings Escape")
@MainActor
struct SettingsEscapeTests {
    @Test("Escape closes Settings even when its search field has focus")
    func closesWindow() throws {
        let controller = SettingsWindowController(session: TestSession.make().0)
        let window = try #require(controller.window)
        defer { window.orderOut(nil) }
        window.orderBack(nil)
        controller.searchSettings(nil)
        #expect(window.firstResponder is NSTextView)

        window.sendEvent(try escape(in: window, modifiers: .shift))
        #expect(window.isVisible)
        window.sendEvent(try escape(in: window))
        #expect(!window.isVisible)
    }

    private func escape(in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
    }
}
