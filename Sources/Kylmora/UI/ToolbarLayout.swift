import AppKit

/// Which buttons the bar above the page shows, and in what order.
///
/// Buttons are named by their labels, which are also their accessibility
/// labels, so a layout written by one build still applies to the next: a
/// label this build does not know is ignored, and a button the layout does
/// not mention takes its place alongside its default neighbours.
struct ToolbarLayout: Codable, Equatable, Sendable {
    /// Labels in the order they appear. Empty means the default order.
    var order: [String] = []
    /// Labels not shown.
    var hidden: Set<String> = []

    static let `default` = ToolbarLayout()

    static let addToNoteSymbol = NSImage(systemSymbolName: "note.text.badge.plus", accessibilityDescription: nil) != nil
        ? "note.text.badge.plus" : "square.and.pencil"

    /// Every button the bar can hold, in default order, with its symbol, so
    /// Settings can list them without a window.
    static let catalog: [(label: String, symbolName: String)] = [
        ("Add to Note", addToNoteSymbol),
        ("Shield", "checkmark.shield.fill"),
        ("Translate Page", "translate"),
        ("Reader Mode", "doc.plaintext"),
        ("Reading List", "eyeglasses"),
        ("Site Settings", "gearshape.fill"),
        ("Share", "square.and.arrow.up"),
        ("Find in Page", "magnifyingglass"),
        ("Add Bookmark", "bookmark"),
    ]

    var isDefault: Bool { order.isEmpty && hidden.isEmpty }

    /// Applies the resolved order and hides the buttons the user turned off.
    func arrange<T>(_ actions: [T], label: (T) -> String) -> [T] {
        let catalogNames = Self.catalog.map(\.label)
        let otherNames = actions.map(label).filter { !catalogNames.contains($0) }
        var remaining = actions
        var arranged: [T] = []
        for name in resolvedOrder(catalogNames + otherNames) {
            guard let index = remaining.firstIndex(where: { label($0) == name }) else { continue }
            arranged.append(remaining.remove(at: index))
        }
        arranged.append(contentsOf: remaining)
        return arranged.filter { !hidden.contains(label($0)) }
    }

    /// The editor includes hidden buttons so they can be moved or shown again.
    var editorOrder: [String] {
        fullOrder()
    }

    /// Moves a button so many places along the order.
    mutating func move(_ name: String, by delta: Int) {
        guard let index = fullOrder().firstIndex(of: name) else { return }
        move(name, to: index + delta)
    }

    /// Moves a button to an absolute position.
    ///
    /// Taken out and put back in, not swapped with whatever is there. For a
    /// step of one the two are the same, which is why swapping was good enough
    /// while the arrows were the only way to reorder. They are not the same for
    /// anything longer: dragging the first button to the fourth place by
    /// swapping puts the fourth one first and leaves the two in between where
    /// they were, which is not what the drag showed you it would do.
    mutating func move(_ name: String, to destination: Int) {
        var names = fullOrder()
        guard let index = names.firstIndex(of: name),
              names.indices.contains(destination), destination != index
        else { return }
        names.remove(at: index)
        names.insert(name, at: destination)
        order = names
    }

    mutating func setHidden(_ name: String, _ isHidden: Bool) {
        if isHidden { hidden.insert(name) } else { hidden.remove(name) }
    }

    /// Every catalog label in current order, hidden ones included.
    func fullOrder() -> [String] {
        resolvedOrder(Self.catalog.map(\.label))
    }

    private func resolvedOrder(_ defaults: [String]) -> [String] {
        var names: [String] = []
        for name in order where defaults.contains(name) && !names.contains(name) {
            names.append(name)
        }
        for (index, name) in defaults.enumerated() where !names.contains(name) {
            // Anchor to the next saved default neighbour, or to the preceding
            // one when this button belongs at the end of the default order.
            if let next = defaults.dropFirst(index + 1).first(where: { names.contains($0) }),
               let position = names.firstIndex(of: next) {
                names.insert(name, at: position)
            } else if index > 0, let position = names.firstIndex(of: defaults[index - 1]) {
                names.insert(name, at: position + 1)
            } else {
                names.append(name)
            }
        }
        return names
    }
}

extension Notification.Name {
    static let toolbarLayoutDidChange = Notification.Name("toolbarLayoutDidChange")
}
