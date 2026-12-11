import AppKit

/// The toolbar, bookmarks and web content inside the browser window.
@MainActor
final class ContentContainerView: NSView {
    let topBar = ContentTopBar()
    /// Under the top bar, inside the card; shown per space.
    let bookmarksBar = BookmarksBarView()
    private var bookmarksBarHeight: NSLayoutConstraint!

    let tabStrip = TabStripView()
    var showsBookmarksBar: Bool = false {
        didSet {
            guard showsBookmarksBar != oldValue else { return }
            updateBookmarksVisibility()
        }
    }

    private let card = NSView()
    private var topBarTopConstraint: NSLayoutConstraint!
    private var hidesToolbar = false
    private var automaticallyHidesToolbar = false
    private var showsVideoOnly = false
    private var pointerIsOverToolbar = false
    private var toolbarTrackingArea: NSTrackingArea?

    var showsToolbarForAddressEditing = false {
        didSet {
            if showsToolbarForAddressEditing != oldValue { updateToolbarVisibility() }
        }
    }

    func setToolbarVisibility(hidden: Bool, automaticallyHides: Bool) {
        guard hidden != hidesToolbar || automaticallyHides != automaticallyHidesToolbar else { return }
        hidesToolbar = hidden
        automaticallyHidesToolbar = automaticallyHides
        pointerIsOverToolbar = false
        updateToolbarVisibility()
    }

    func setVideoOnly(_ enabled: Bool) {
        guard enabled != showsVideoOnly else { return }
        showsVideoOnly = enabled
        updateToolbarVisibility()
        updateBookmarksVisibility()
    }

    private func updateBookmarksVisibility() {
        let visible = showsBookmarksBar && !showsVideoOnly
        bookmarksBar.isHidden = !visible
        bookmarksBarHeight.constant = visible ? BookmarksBarView.height : 0
    }

    private func updateToolbarVisibility() {
        let hidden = !showsToolbarForAddressEditing
            && (showsVideoOnly || hidesToolbar || (automaticallyHidesToolbar && !pointerIsOverToolbar))
        topBar.isHidden = hidden
        topBarTopConstraint.constant = hidden ? -Style.Metrics.compactTopBarHeight : 0
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let toolbarTrackingArea { removeTrackingArea(toolbarTrackingArea) }
        let height = Style.Metrics.compactTopBarHeight
        let band = NSRect(x: bounds.minX, y: isFlipped ? bounds.minY : bounds.maxY - height,
                          width: bounds.width, height: height)
        let area = NSTrackingArea(rect: band, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        toolbarTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard event.trackingArea === toolbarTrackingArea else { return }
        pointerIsOverToolbar = true
        updateToolbarVisibility()
    }

    override func mouseExited(with event: NSEvent) {
        guard event.trackingArea === toolbarTrackingArea else { return }
        pointerIsOverToolbar = false
        updateToolbarVisibility()
    }

    private let underlay = NSVisualEffectView()
    private let tint = TintView()
    private var page: NSView?

    func setOpaque(_ opaque: Bool) {
        underlay.blendingMode = opaque ? .withinWindow : .behindWindow
    }

    var spaceWash: NSColor? {
        get { tint.wash }
        set { tint.wash = newValue }
    }

    /// The gradient wash on the strip, for a space washed with two colours. Nil
    /// is the plain solid `spaceWash`.
    var spaceGradient: WashGradient? {
        get { tint.gradientWash }
        set { tint.gradientWash = newValue }
    }

    func showSpaceGradient(_ gradient: WashGradient?, animatedOver duration: TimeInterval) {
        tint.transitionDuration = duration
        tint.gradientWash = gradient
        tint.transitionDuration = 0
    }

    func showSpaceWash(_ wash: NSColor?, animatedOver duration: TimeInterval) {
        tint.transitionDuration = duration
        tint.wash = wash
        tint.transitionDuration = 0
        // The same colour again after a blend has to travel back too, and the
        // setter ignores an unchanged value.
        tint.show(wash, animatedOver: duration)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        underlay.material = .sidebar
        underlay.blendingMode = .behindWindow
        underlay.state = .followsWindowActiveState
        underlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(underlay)
        addSubview(tint)

        // The titled window provides the outer edge and rounded corners.
        card.wantsLayer = true
        card.layer?.masksToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        card.addSubview(topBar)
        topBar.inlineTabArea.addSubview(tabStrip)
        tabStrip.setInlineAddressField(topBar.addressField)
        card.addSubview(bookmarksBar)
        bookmarksBar.isHidden = true
        let barHeight = bookmarksBar.heightAnchor.constraint(equalToConstant: 0)
        barHeight.priority = .required
        bookmarksBarHeight = barHeight

        let topBarTop = topBar.topAnchor.constraint(equalTo: card.topAnchor)
        topBarTopConstraint = topBarTop

        NSLayoutConstraint.activate([
            underlay.topAnchor.constraint(equalTo: topAnchor),
            underlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            underlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            underlay.bottomAnchor.constraint(equalTo: bottomAnchor),

            tint.topAnchor.constraint(equalTo: topAnchor),
            tint.leadingAnchor.constraint(equalTo: leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: trailingAnchor),
            tint.bottomAnchor.constraint(equalTo: bottomAnchor),

            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),

            topBarTop,
            topBar.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: card.trailingAnchor),

            tabStrip.topAnchor.constraint(equalTo: topBar.inlineTabArea.topAnchor),
            tabStrip.leadingAnchor.constraint(equalTo: topBar.inlineTabArea.leadingAnchor),
            tabStrip.trailingAnchor.constraint(equalTo: topBar.inlineTabArea.trailingAnchor),
            tabStrip.bottomAnchor.constraint(equalTo: topBar.inlineTabArea.bottomAnchor),

            bookmarksBar.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            bookmarksBar.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            bookmarksBar.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            barHeight
        ])

        updateBackground()
    }

    required init?(coder: NSCoder) {
        fatalError("ContentContainerView is created in code only")
    }

    /// Puts a view -- in practice the existing web content view -- below the
    /// top bar. Passing `nil` empties the card, which is what a window with no
    /// tabs shows.
    func setPage(_ view: NSView?) {
        page?.removeFromSuperview()
        page = view
        guard let view else { return }
        view.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: bookmarksBar.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: card.bottomAnchor)
        ])
    }

    /// A `CALayer` background colour is a fixed `CGColor`, so unlike an
    /// `NSColor` it does not follow the appearance on its own.
    override func updateLayer() {
        super.updateLayer()
        updateBackground()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            card.layer?.backgroundColor = Style.Colors.pageFill.cgColor
        }
    }
}

