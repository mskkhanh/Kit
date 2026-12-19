import AppKit

final class WebsiteBlockCalendarView: NSView {
    private static let rowHeight: CGFloat = 18
    private static let normalColor = NSColor(white: 0.57, alpha: 1)
    private static let mutedColor = NSColor(white: 0.43, alpha: 1)
    private let title = NSTextField(labelWithString: "")
    private let weekdays = (0..<7).map { _ in NSTextField(labelWithString: "") }
    private let weeks = (0..<6).map { _ in (0..<7).map { _ in NSTextField(labelWithString: "") } }
    private lazy var grid = NSGridView(views: [weekdays] + weeks)
    private let monthFormatter = DateFormatter()
    private var shownDay: Date?
    private var shownCalendar: Calendar?
    private var currentWeek = 0
    private var numberOfWeeks = 0

    var isCompact = false {
        didSet { if isCompact != oldValue { updateVisibleWeeks() } }
    }

    var preferredHeight: CGFloat {
        22 + Self.rowHeight * CGFloat(1 + (isCompact ? 1 : numberOfWeeks))
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title.font = .systemFont(ofSize: 11)
        title.textColor = Self.normalColor

        grid.xPlacement = .fill
        grid.yPlacement = .center
        grid.rowSpacing = 0
        grid.columnSpacing = 0
        for column in 0..<grid.numberOfColumns { grid.column(at: column).width = 25 }
        for row in 0..<grid.numberOfRows { grid.row(at: row).height = Self.rowHeight }
        for label in weekdays {
            label.font = .systemFont(ofSize: 9)
            label.textColor = Self.mutedColor
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
        }
        for label in weeks.joined() {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .light)
            label.alignment = .center
            label.wantsLayer = true
            label.layer?.cornerRadius = 4
        }

        let content = NSStackView(views: [title, grid])
        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = 4
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("WebsiteBlockCalendarView is created in code only") }

    func show(_ date: Date, using calendar: Calendar) {
        let today = calendar.startOfDay(for: date)
        guard today != shownDay || calendar != shownCalendar,
              let month = calendar.dateInterval(of: .month, for: today),
              let days = calendar.range(of: .day, in: .month, for: today) else { return }
        shownDay = today
        shownCalendar = calendar

        monthFormatter.calendar = calendar
        monthFormatter.timeZone = calendar.timeZone
        monthFormatter.locale = calendar.locale
        monthFormatter.setLocalizedDateFormatFromTemplate("MMM yyyy")
        title.stringValue = monthFormatter.string(from: today)

        let firstWeekday = calendar.firstWeekday
        let symbols = calendar.shortStandaloneWeekdaySymbols
        for (column, label) in weekdays.enumerated() {
            label.stringValue = symbols[(firstWeekday - 1 + column) % 7]
        }

        let leadingDays = (calendar.component(.weekday, from: month.start) - firstWeekday + 7) % 7
        let dayOfMonth = calendar.component(.day, from: today)
        currentWeek = (leadingDays + dayOfMonth - 1) / 7
        numberOfWeeks = (leadingDays + days.count + 6) / 7
        for (offset, label) in weeks.joined().enumerated() {
            let day = offset - leadingDays + 1
            let isToday = day == dayOfMonth
            label.stringValue = days.contains(day) ? String(day) : ""
            label.textColor = isToday ? NSColor(white: 0.86, alpha: 1) : Self.normalColor
            label.layer?.backgroundColor = isToday ? NSColor(white: 0.18, alpha: 1).cgColor : nil
            label.setAccessibilityLabel(isToday ? "Today, \(day)" : nil)
        }
        updateVisibleWeeks()
    }

    private func updateVisibleWeeks() {
        for week in weeks.indices {
            grid.row(at: week + 1).isHidden = isCompact ? week != currentWeek : week >= numberOfWeeks
        }
    }
}
