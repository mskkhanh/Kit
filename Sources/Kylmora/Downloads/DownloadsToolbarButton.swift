import AppKit
import Combine

@MainActor
final class DownloadsToolbarButton: IconButton {
    private enum Status: Equatable {
        case idle
        case transferring(count: Int, percent: Int?)
        case finished
    }

    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private var transferUpdates: AnyCancellable?
    private var timer: AnyCancellable?
    private var hasNewCompletion = false
    private var status: Status = .idle

    init() {
        super.init(symbolName: "arrow.down.circle", label: "Downloads",
                   height: Style.Metrics.compactTopBarHeight,
                   symbolScale: Style.Metrics.compactTopBarScale,
                   showsHoverFeedback: false)
        for shape in [track, ring] {
            shape.fillColor = nil
            shape.lineWidth = 2 * Style.Metrics.compactTopBarScale
            shape.lineCap = .round
            shape.isHidden = true
            layer?.addSublayer(shape)
        }
        updateRingColors()
    }

    required init?(coder: NSCoder) {
        fatalError("DownloadsToolbarButton is created in code only")
    }

    func bind(to manager: DownloadManager) {
        setClickHandler { [weak self, weak manager] in
            guard let self, let manager else { return }
            self.hasNewCompletion = false
            self.refresh(from: manager)
            manager.toggleList()
        }
        transferUpdates = manager.changes.sink { [weak self, weak manager] change in
            guard let self, let manager else { return }
            if case .download(let download) = change, download.state == .finished {
                self.hasNewCompletion = true
            }
            self.refresh(from: manager)
        }
        refresh(from: manager)
    }

    private func refresh(from manager: DownloadManager) {
        let running = manager.downloads.filter { $0.state == .running }
        if running.isEmpty {
            timer = nil
            apply(hasNewCompletion ? .finished : .idle)
            return
        }
        if timer == nil {
            timer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
                .sink { [weak self, weak manager] _ in
                    if let manager { self?.refresh(from: manager) }
                }
        }
        let details = running.compactMap(\.progress)
        let percent = details.count == running.count ? Self.combinedPercent(details) : nil
        apply(.transferring(count: running.count, percent: percent))
    }

    /// Weight the ring by bytes. An unknown file size leaves it indeterminate.
    static func combinedPercent(_ transfers: [Progress]) -> Int? {
        guard !transfers.isEmpty, transfers.allSatisfy({ $0.totalUnitCount > 0 && !$0.isIndeterminate }) else { return nil }
        let expected = transfers.reduce(0.0) { $0 + Double($1.totalUnitCount) }
        let received = transfers.reduce(0.0) {
            $0 + Double(min(max(0, $1.completedUnitCount), $1.totalUnitCount))
        }
        return Int(100 * received / expected)
    }

    private func apply(_ next: Status) {
        guard status != next else { return }
        status = next

        let description: String?
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch next {
        case .idle, .finished:
            track.isHidden = true
            ring.isHidden = true
            ring.removeAnimation(forKey: "spinning")
            setSymbol(next == .finished ? "checkmark.circle" : "arrow.down.circle", label: "Downloads")
            description = next == .finished ? "Download complete" : nil
        case .transferring(let count, let percent):
            setSymbol("arrow.down", label: "Downloads")
            track.isHidden = false
            ring.isHidden = false
            ring.strokeEnd = percent.map { CGFloat($0) / 100 } ?? 0.26
            if percent == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                if ring.animation(forKey: "spinning") == nil {
                    let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                    spin.byValue = 2 * Double.pi
                    spin.duration = 1.2
                    spin.repeatCount = .infinity
                    ring.add(spin, forKey: "spinning")
                }
            } else {
                ring.removeAnimation(forKey: "spinning")
            }
            let files = count == 1 ? "1 file" : "\(count) files"
            description = percent.map { "Downloading \(files) · \($0)%" } ?? "Downloading \(files)"
        }
        CATransaction.commit()
        setAccessibilityValue(description)
    }

    override func layout() {
        super.layout()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) * 0.37 * Style.Metrics.compactTopBarScale
        let path = CGMutablePath()
        // A button's y axis points down, so this starts at the top and fills clockwise.
        path.addArc(center: center, radius: radius, startAngle: -.pi / 2, endAngle: 3 * .pi / 2, clockwise: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for shape in [track, ring] {
            shape.frame = bounds
            shape.path = path
        }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateRingColors()
    }

    private func updateRingColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.strokeColor = NSColor.labelColor.withAlphaComponent(0.2).cgColor
            ring.strokeColor = NSColor.controlAccentColor.cgColor
        }
    }
}
