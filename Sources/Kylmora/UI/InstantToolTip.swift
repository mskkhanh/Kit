import AppKit

/// A tooltip that appears the moment the pointer reaches a view, for icons
/// whose only name is their tooltip. AppKit's own `toolTip` waits about a
/// second and the delay is app-wide, so a view that wants it immediately
/// shows this instead (and leaves `toolTip` nil, or both would appear).
@MainActor
final class InstantToolTip {
    static let shared = InstantToolTip()

    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private weak var owner: NSView?

    /// The text showing now, if any; for tests.
    var visibleText: String? { panel.isVisible ? label.stringValue : nil }

    private init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true

        let background = NSVisualEffectView()
        background.material = .toolTip
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 5
        background.layer?.masksToBounds = true
        label.font = .toolTipsFont(ofSize: 0)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -7),
            label.centerYAnchor.constraint(equalTo: background.centerYAnchor)
        ])
        panel.contentView = background
    }

    /// Shows `text` centred under `view`, kept on the view's screen.
    func show(_ text: String, below view: NSView) {
        guard !text.isEmpty, let window = view.window else { return }
        owner = view
        label.stringValue = text
        label.preferredMaxLayoutWidth = 0
        let textSize = label.intrinsicContentSize
        let size = NSSize(width: min(ceil(textSize.width) + 14, 400), height: ceil(textSize.height) + 6)
        let anchor = window.convertToScreen(view.convert(view.bounds, to: nil))
        var origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.minY - 4 - size.height)
        if let screen = (window.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
            if origin.y < screen.minY { origin.y = anchor.maxY + 4 }
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFront(nil)
    }

    /// Hides the tooltip if `view` (or no one in particular) owns it.
    func hide(for view: NSView? = nil) {
        guard view == nil || view === owner else { return }
        owner = nil
        panel.orderOut(nil)
    }
}
