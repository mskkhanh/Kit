import AppKit
import Foundation
import Testing
@testable import Kylmora

@Suite("Toolbar layout")
@MainActor
struct ToolbarLayoutTests {
    private let names = ["Add to Note", "Shield", "Translate Page", "Reader Mode", "Share", "Add Bookmark"]

    @Test("The default layout keeps every button in its default order")
    func defaults() {
        let layout = ToolbarLayout.default
        #expect(layout.isDefault)
        #expect(layout.arrange(names, label: { $0 }) == names)
        #expect(layout.fullOrder() == ToolbarLayout.catalog.map(\.label))
    }

    @Test("Saved buttons keep their relative order and missing buttons follow their default neighbours")
    func arranging() {
        var layout = ToolbarLayout(order: ["Page Menu", "Share", "Shield", "Long Gone"], hidden: ["Reader Mode", "Never Seen"])
        #expect(layout.arrange(names, label: { $0 }) == ["Translate Page", "Share", "Add Bookmark", "Add to Note", "Shield"])
        #expect(layout.editorOrder == layout.fullOrder())
        layout.move("Add Bookmark", by: -1)
        #expect(layout.fullOrder().suffix(4) == ["Add Bookmark", "Find in Page", "Add to Note", "Shield"])
        let before = layout.fullOrder()
        layout.move("Shield", by: -before.count)
        #expect(layout.fullOrder() == before, "moving past the start does nothing")
        layout.setHidden("Reader Mode", false)
        #expect(!layout.hidden.contains("Reader Mode"))
    }

    @Test("The saved toolbar shows Add to Note immediately before Shield")
    func savedLayout() throws {
        let json = """
        {"order":["Shield","Translate Page","Reader Mode","Reading List","Site Settings","Share","Find in Page","Add Bookmark","Page Menu","Extensions","AI Assistant"],"hidden":["Translate Page","Share","AI Assistant","Page Menu","Extensions","Reader Mode","Reading List","Find in Page","Site Settings","Add Bookmark"]}
        """
        var layout = try JSONDecoder().decode(ToolbarLayout.self, from: Data(json.utf8))
        let catalog = ToolbarLayout.catalog.map(\.label)
        #expect(layout.fullOrder() == catalog)
        #expect(layout.editorOrder == catalog)
        #expect(layout.arrange(catalog, label: { $0 }) == ["Add to Note", "Shield"])

        layout.setHidden("Add to Note", true)
        #expect(layout.arrange(catalog, label: { $0 }) == ["Shield"])
        #expect(layout.editorOrder == catalog)
    }

    @Test("A layout persists, announces changes, and the default clears the stored value")
    func persistence() {
        let settings = Settings.shared
        let before = settings.toolbarLayout
        defer { settings.toolbarLayout = before }
        var notified = 0
        let token = NotificationCenter.default.addObserver(forName: .toolbarLayoutDidChange, object: nil, queue: nil) { _ in notified += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        var layout = ToolbarLayout()
        layout.setHidden("Share", true)
        layout.move("Add Bookmark", by: -1)
        settings.toolbarLayout = layout
        #expect(settings.toolbarLayout == layout)
        settings.toolbarLayout = layout
        #expect(notified == 1, "the same layout again is not a change")
        settings.toolbarLayout = .default
        #expect(settings.toolbarLayout.isDefault)
        #expect(notified == 2)
    }

    @Test("Every catalog symbol exists")
    func symbols() {
        for entry in ToolbarLayout.catalog {
            #expect(NSImage(systemSymbolName: entry.symbolName, accessibilityDescription: nil) != nil, "\(entry.label)")
        }
    }

    @Test("The top bar shows only what the layout allows")
    func topBar() throws {
        let bar = ContentTopBar()
        let actions = names.map { TopBarAction(symbolName: "circle", label: $0) {} }
        bar.setActions(ToolbarLayout(order: ["Share"], hidden: ["Shield"]).arrange(actions, label: \.label))
        #expect(bar.actionButton(labelled: "Share") != nil)
        #expect(bar.actionButton(labelled: "Shield") == nil)
        #expect(bar.actionButton(labelled: "Reader Mode") != nil)

        bar.setActions(actions)
        for label in names {
            let button = try #require(bar.actionButton(labelled: label) as? IconButton)
            button.updateTrackingAreas()
            #expect(button.toolTip == nil)
            #expect(!button.trackingAreas.contains { $0.owner === button && $0.options.contains(.mouseEnteredAndExited) })
        }
        #expect(bar.downloadsButton.toolTip == nil)
    }

    @Test("Dragging a button several places takes it there, keeping the rest in order")
    func moveToAnAbsolutePlace() {
        // A swap would have been enough while the arrows were the only way to
        // reorder, because a swap and a move are the same thing one step at a
        // time. They are not the same over three: swapping the first with the
        // fourth puts the fourth one first and leaves the two between them
        // where they were, which is not what a drag showed you it would do.
        var layout = ToolbarLayout()
        let before = layout.fullOrder()
        let first = before[0]
        layout.move(first, to: 3)
        let after = layout.fullOrder()

        #expect(after[3] == first)
        #expect(after[0] == before[1])
        #expect(after[1] == before[2])
        #expect(after[2] == before[3])
        #expect(Set(after) == Set(before), "nothing is lost or invented")
        #expect(after.count == before.count)
    }

    @Test("Dragging a button back up is the same move in reverse")
    func moveUpwards() {
        var layout = ToolbarLayout()
        let before = layout.fullOrder()
        let fourth = before[3]
        layout.move(fourth, to: 0)
        let after = layout.fullOrder()
        #expect(after[0] == fourth)
        #expect(after[1] == before[0])
        #expect(after[3] == before[2])
    }

    @Test("A move of one place is exactly what the arrows always did")
    func oneStepIsUnchanged() {
        var moved = ToolbarLayout()
        var swapped = ToolbarLayout()
        let names = moved.fullOrder()
        moved.move(names[2], to: 3)
        swapped.move(names[2], by: 1)
        #expect(moved.fullOrder() == swapped.fullOrder())
    }

    @Test("A move to nowhere leaves the order alone")
    func moveOutOfRange() {
        var layout = ToolbarLayout()
        let before = layout.fullOrder()
        layout.move(before[0], to: -1)
        layout.move(before[0], to: before.count)
        layout.move("Not a button", to: 2)
        layout.move(before[0], to: 0)
        #expect(layout.fullOrder() == before)
    }
}
