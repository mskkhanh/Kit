import AppKit
import Combine

final class WebsiteBlockedView: NSView, NSTextViewDelegate {
    private static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 100, weight: .ultraLight)
    private let clock = NSTextField(labelWithString: "")
    private let calendarView = WebsiteBlockCalendarView(frame: .zero)
    private let noteScroll = BlockedNoteScrollView()
    private let noteEditor = NSTextView(frame: .zero)
    private lazy var editGesture = NSClickGestureRecognizer(target: self, action: #selector(editNote))
    private let websiteBlocks: WebsiteBlocks
    private var noteObservation: AnyCancellable?
    private var timer: Timer?

    init(websiteBlocks: WebsiteBlocks) {
        self.websiteBlocks = websiteBlocks
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        clock.font = Self.timeFont
        clock.textColor = NSColor(white: 0.65, alpha: 1)
        clock.translatesAutoresizingMaskIntoConstraints = false
        addSubview(clock)
        calendarView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(calendarView)
        let clockArea = NSLayoutGuide()
        addLayoutGuide(clockArea)
        NSLayoutConstraint.activate([
            clockArea.topAnchor.constraint(equalTo: topAnchor),
            clockArea.leadingAnchor.constraint(equalTo: leadingAnchor),
            clockArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            clockArea.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 2.0 / 3),
            clock.centerXAnchor.constraint(equalTo: centerXAnchor),
            clock.centerYAnchor.constraint(equalTo: clockArea.centerYAnchor),
            calendarView.centerXAnchor.constraint(equalTo: clock.centerXAnchor),
            calendarView.bottomAnchor.constraint(equalTo: clock.topAnchor, constant: -12),
        ])
        buildNote()
        noteObservation = websiteBlocks.$note.sink { [weak self] note in self?.showNote(note) }
        setAccessibilityLabel("Website blocked")
        setAccessibilityHelp("Double-click to edit the note shared by all blocked websites.")
        updateClock()
    }

    required init?(coder: NSCoder) { fatalError("WebsiteBlockedView is created in code only") }

    override var acceptsFirstResponder: Bool { true }

    private func buildNote() {
        noteEditor.delegate = self
        noteEditor.isRichText = false
        noteEditor.isEditable = false
        noteEditor.isSelectable = false
        noteEditor.drawsBackground = false
        noteEditor.font = .systemFont(ofSize: 20, weight: .light)
        noteEditor.textColor = clock.textColor
        noteEditor.insertionPointColor = .lightGray
        noteEditor.alignment = .center
        noteEditor.isHorizontallyResizable = false
        noteEditor.isVerticallyResizable = true
        noteEditor.textContainer?.widthTracksTextView = true
        noteEditor.textContainerInset = NSSize(width: 8, height: 7)
        noteEditor.setAccessibilityLabel("Website note")

        noteScroll.documentView = noteEditor
        noteScroll.drawsBackground = false
        noteScroll.hasVerticalScroller = true
        noteScroll.autohidesScrollers = true
        noteScroll.scrollerStyle = .overlay
        noteScroll.translatesAutoresizingMaskIntoConstraints = false
        noteScroll.isHidden = true
        addSubview(noteScroll)
        let preferredWidth = noteScroll.widthAnchor.constraint(equalToConstant: 600)
        preferredWidth.priority = .defaultHigh
        let preferredGap = noteScroll.topAnchor.constraint(equalTo: clock.bottomAnchor, constant: 44)
        preferredGap.priority = .defaultHigh
        let minimumHeight = noteScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 32)
        minimumHeight.priority = NSLayoutConstraint.Priority(rawValue: 751)
        NSLayoutConstraint.activate([
            preferredWidth,
            preferredGap,
            minimumHeight,
            noteScroll.centerXAnchor.constraint(equalTo: centerXAnchor),
            noteScroll.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24),
            noteScroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])

        editGesture.numberOfClicksRequired = 2
        editGesture.delaysPrimaryMouseButtonEvents = false
        addGestureRecognizer(editGesture)
    }

    private func showNote(_ note: String) {
        guard !noteEditor.isEditable else { return }
        if noteEditor.string != note { noteEditor.string = note }
        noteScroll.isHidden = note.isEmpty
    }

    @objc private func editNote() {
        guard let window, !noteEditor.isEditable else { return }
        noteScroll.isHidden = false
        noteEditor.isSelectable = true
        noteEditor.isEditable = true
        editGesture.isEnabled = false
        guard window.makeFirstResponder(noteEditor) else {
            finishEditingNote()
            return
        }
        noteEditor.moveToEndOfDocument(nil)
    }

    func textDidChange(_ notification: Notification) {
        websiteBlocks.setNote(noteEditor.string)
    }

    func textDidEndEditing(_ notification: Notification) {
        finishEditingNote()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        let acceptsNote = selector == #selector(NSResponder.insertNewline(_:))
            && NSEvent.modifierFlags.contains(.command)
        guard !textView.hasMarkedText(), acceptsNote || selector == #selector(NSResponder.cancelOperation(_:)) else {
            return false
        }
        window?.makeFirstResponder(self)
        return true
    }

    private func finishEditingNote() {
        noteEditor.isEditable = false
        noteEditor.isSelectable = false
        showNote(websiteBlocks.note)
        editGesture.isEnabled = true
    }

    override func layout() {
        if bounds.width > 0, bounds.height > 0 {
            calendarView.isHidden = bounds.width < 200 || bounds.height < 320
            calendarView.isCompact = bounds.height < 720
            let calendarSpace = calendarView.isHidden ? 12 : calendarView.preferredHeight + 24
            let time = (clock.stringValue as NSString).size(withAttributes: [.font: Self.timeFont])
            let scale = min(1, (bounds.width - 24) / max(1, time.width),
                            (bounds.height * 2 / 3 - 2 * calendarSpace) / max(1, time.height))
            let timeSize = max(1, (Self.timeFont.pointSize * scale).rounded(.down))
            if clock.font?.pointSize != timeSize {
                clock.font = .monospacedDigitSystemFont(ofSize: timeSize, weight: .ultraLight)
            }
        }
        super.layout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else {
            finishEditingNote()
            return
        }
        updateClock()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.updateClock() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func updateClock() {
        let now = Date.now
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        calendarView.show(now, using: calendar)
        let text = Self.clockText(at: now)
        guard clock.stringValue != text else { return }
        clock.stringValue = text
        needsLayout = true
    }

    static func clockText(at instant: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: instant)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}

private final class BlockedNoteScrollView: NSScrollView {
    override func tile() {
        super.tile()
        // The document can already contain a saved note when the viewport first gets its width.
        guard let documentView, documentView.frame.width != contentSize.width else { return }
        documentView.setFrameSize(NSSize(width: contentSize.width, height: documentView.frame.height))
    }
}
