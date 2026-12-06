import AppKit
import Testing
@testable import Kylmora

@Suite("Browser appearance")
@MainActor
struct AppearanceTests {
    @Test("A restored light space still opens in a dark browser window")
    func browserUsesDark() {
        let session = TestSession.make().0
        session.activeSpace.look.appearance = .light
        let controller = BrowserWindowController(session: session)
        #expect(controller.window?.appearance?.name == .darkAqua)
    }

    @Test("Legacy space layouts can decode their saved appearance values")
    func tolerantDecoding() {
        #expect(AppearancePreference(storedValue: nil) == .system)
        #expect(AppearancePreference(storedValue: "sepia") == .system)
        #expect(AppearancePreference(storedValue: "light") == .light)
        #expect(AppearancePreference(storedValue: "dark") == .dark)
    }
}
