import AppKit

final class WebsiteBlockedView: NSView {
    private static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 100, weight: .ultraLight)
    private static let dateFont = NSFont.monospacedDigitSystemFont(ofSize: 22, weight: .light)
    private let clock = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let labels = NSStackView()
    private var timer: Timer?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        clock.font = Self.timeFont
        dateLabel.font = Self.dateFont
        clock.textColor = NSColor(white: 0.65, alpha: 1)
        dateLabel.textColor = clock.textColor
        labels.orientation = .vertical
        labels.alignment = .centerX
        labels.spacing = 8
        labels.addArrangedSubview(clock)
        labels.addArrangedSubview(dateLabel)
        labels.translatesAutoresizingMaskIntoConstraints = false
        addSubview(labels)
        NSLayoutConstraint.activate([
            labels.centerXAnchor.constraint(equalTo: centerXAnchor),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityLabel("Website blocked")
        updateClock()
    }

    required init?(coder: NSCoder) { fatalError("WebsiteBlockedView is created in code only") }

    override func layout() {
        if bounds.width > 0, bounds.height > 0 {
            let time = (clock.stringValue as NSString).size(withAttributes: [.font: Self.timeFont])
            let date = (dateLabel.stringValue as NSString).size(withAttributes: [.font: Self.dateFont])
            let scale = min(1, (bounds.width - 24) / max(1, time.width, date.width),
                            (bounds.height - 24 - labels.spacing) / max(1, time.height + date.height))
            let timeSize = max(1, (Self.timeFont.pointSize * scale).rounded(.down))
            let dateSize = max(1, (Self.dateFont.pointSize * scale).rounded(.down))
            if clock.font?.pointSize != timeSize {
                clock.font = .monospacedDigitSystemFont(ofSize: timeSize, weight: .ultraLight)
            }
            if dateLabel.font?.pointSize != dateSize {
                dateLabel.font = .monospacedDigitSystemFont(ofSize: dateSize, weight: .light)
            }
        }
        super.layout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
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
        let text = Self.clockText(at: .now)
        guard clock.stringValue != text.time || dateLabel.stringValue != text.date else { return }
        clock.stringValue = text.time
        dateLabel.stringValue = text.date
        needsLayout = true
    }

    static func clockText(at instant: Date, timeZone: TimeZone = .autoupdatingCurrent) -> (time: String, date: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute, .day, .month], from: instant)
        return (String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0),
                String(format: "%02d/%02d", parts.day ?? 0, parts.month ?? 0))
    }
}
