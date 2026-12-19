import AppKit

/// Handles two-stroke shortcuts and website blocking before the page receives the key.
///
/// A chord is a leader stroke (⌘K) followed, within a moment, by a plain
/// key (T). The leader is swallowed and remembered; the next stroke either
/// completes a chord or falls through. Pure enough to test: `decide` takes
/// a key and its modifiers and answers with what to do.
@MainActor
final class ShortcutDispatcher {
    static let shared = ShortcutDispatcher()

    enum Decision: Equatable {
        case pass
        case armed
        case perform(id: String)
    }

    /// How long a leader waits for its second stroke.
    static let chordWindow: TimeInterval = 1.5

    private var pendingLeader: (key: String, modifiers: NSEvent.ModifierFlags, at: Date)?
    private var monitor: Any?
    var bindings: () -> [ShortcutManager.Binding] = { ShortcutManager.shared.dispatcherBindings }
    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let swallow = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return swallow ? nil : event
        }
    }

    func handle(_ event: NSEvent, using manager: ShortcutManager = .shared) -> Bool {
        guard let chars = event.charactersIgnoringModifiers, !chars.isEmpty else { return false }
        let window = event.window ?? NSApp?.keyWindow
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Keep unmodified typing in a native text field unless a chord is pending.
        if modifiers.isEmpty, window?.firstResponder is NSTextView, pendingLeader == nil {
            return false
        }
        let key = chars.lowercased()
        if handle(key: key, modifiers: modifiers) { return true }

        // WebKit editors and page scripts can consume a menu key equivalent.
        let shortcutID = "block-website"
        guard window?.attachedSheet == nil,
              let browser = window?.windowController as? BrowserWindowController,
              manager.secondKey(for: shortcutID) == nil,
              let shortcut = manager.effectiveShortcut(for: shortcutID),
              shortcut.key.lowercased() == key,
              modifiers == shortcut.modifiers || modifiers.subtracting(.capsLock) == shortcut.modifiers else { return false }
        return browser.blockWebsite()
    }

    func uninstall() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        pendingLeader = nil
    }

    /// Acts on a stroke. Returns whether it was consumed.
    @discardableResult
    func handle(key: String, modifiers: NSEvent.ModifierFlags, now: Date = .now) -> Bool {
        switch decide(key: key, modifiers: modifiers, now: now) {
        case .pass:
            return false
        case .armed:
            return true
        case .perform(let id):
            perform(id)
            return true
        }
    }

    func decide(key: String, modifiers: NSEvent.ModifierFlags, now: Date = .now) -> Decision {
        let flags = modifiers.intersection(.deviceIndependentFlagsMask)
        let all = bindings()

        if let leader = pendingLeader {
            pendingLeader = nil
            if now.timeIntervalSince(leader.at) <= Self.chordWindow {
                let completed = all.first { binding in
                    binding.secondKey == key && binding.key == leader.key && binding.modifiers == leader.modifiers
                        && (flags.isEmpty || flags == leader.modifiers)
                }
                if let completed { return .perform(id: completed.id) }
            }
        }

        if all.contains(where: { $0.secondKey != nil && $0.key == key && $0.modifiers == flags }) {
            pendingLeader = (key, flags, now)
            return .armed
        }
        return .pass
    }

    private func perform(_ id: String) {
        guard let selector = bindings().first(where: { $0.id == id })?.selector else { return }
        NSApplication.shared.sendAction(selector, to: nil, from: nil)
    }
}
