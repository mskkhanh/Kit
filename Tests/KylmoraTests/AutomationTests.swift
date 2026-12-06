import AppKit
import Testing
@testable import Kylmora

@Suite("Removed automation controls")
@MainActor
struct AutomationRemovalTests {
    @Test("Settings and the command palette have no Spaces or Automations controls")
    func settingsAndPaletteHaveNoRules() {
        let panes = SettingsWindowController.Pane.allCases.map(\.title)
        #expect(!panes.contains("Spaces"))
        #expect(!panes.contains("Automations"))
        let commands = CommandCatalog.all.map(\.id)
        #expect(!commands.contains { $0 == "automations" || $0.hasPrefix("automation:") })
        #expect(!commands.contains("new-space"))
    }
}
