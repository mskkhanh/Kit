import AppKit

@MainActor
final class NoteQuotePopover: NSPopover, NSPopoverDelegate, NSTextFieldDelegate {
    private let field = NSTextField()
    private var onSave: ((String) -> Void)?

    init(quote: String, onSave: @escaping (String) -> Void) {
        self.onSave = onSave
        super.init()
        behavior = .transient
        delegate = self

        let width: CGFloat = 260
        let preview = NSTextField(wrappingLabelWithString: quote)
        preview.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        preview.textColor = .secondaryLabelColor
        preview.maximumNumberOfLines = 4
        preview.cell?.truncatesLastVisibleLine = true
        preview.preferredMaxLayoutWidth = width
        preview.widthAnchor.constraint(equalToConstant: width).isActive = true

        field.placeholderString = "Add a note…"
        field.setAccessibilityLabel("Add a note")
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.delegate = self
        field.widthAnchor.constraint(equalToConstant: width).isActive = true

        let stack = NSStackView(views: [preview, field])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        let controller = NSViewController()
        controller.view = stack
        controller.preferredContentSize = stack.fittingSize
        contentViewController = controller
    }

    required init?(coder: NSCoder) {
        fatalError("NoteQuotePopover is created in code only")
    }

    func popoverDidShow(_ notification: Notification) {
        field.window?.makeFirstResponder(field)
    }

    func popoverDidClose(_ notification: Notification) {
        onSave = nil
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let save = onSave
            onSave = nil
            let note = textView.string
            close()
            save?(note)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
    }
}
