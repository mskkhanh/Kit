import AppKit

enum TabStripPlacement {
    case hidden
    case belowToolbar
    case inToolbar
}

/// The page side of the window: the top bar, then the page, inside a single
/// rounded card.
///
/// A narrow gutter lets the window's material show around the card.
/// Along the leading edge, its width depends on the sidebar layout.
///
/// Clipping is done with a layer mask rather than by insetting the web view,
/// because a `WKWebView` inset from its container leaves a strip of container
/// colour that scrolls independently of the page and looks like a rendering
/// bug.
///
/// The card sits on a `.sidebar` visual-effect view rather than on whatever
/// happens to be behind the window. Both places the card does not cover -- the
/// band along its top and the notch each rounded corner cuts out -- have to
/// read as the sidebar continuing behind the page, and an inherited window
/// background is a flat grey that does not. It is the material showing through
/// that makes the corner legible as a corner at all.
@MainActor
final class ContentContainerView: NSView {
    let topBar = ContentTopBar()
    /// Under the top bar, inside the card; shown per space.
    let bookmarksBar = BookmarksBarView()
    private var bookmarksBarHeight: NSLayoutConstraint!

    let tabStrip = TabStripView()
    private let tabStripRow = NSView()
    private var tabStripRowHeight: NSLayoutConstraint!
    private var tabStripConstraints: [NSLayoutConstraint] = []

    var tabStripPlacement: TabStripPlacement = .hidden {
        didSet {
            guard tabStripPlacement != oldValue else { return }
            updateTabStripPlacement()
        }
    }

    var showsBookmarksBar: Bool = false {
        didSet {
            guard showsBookmarksBar != oldValue else { return }
            bookmarksBar.isHidden = !showsBookmarksBar
            bookmarksBarHeight.constant = showsBookmarksBar ? BookmarksBarView.height : 0
        }
    }

    private let card = NSView()
    private(set) var topBarTopConstraint: NSLayoutConstraint!
    private var cardLeadingConstraint: NSLayoutConstraint!
    private var outerGutterConstraints: [NSLayoutConstraint] = []

    func setCardInsets(leading: CGFloat, outer: CGFloat) {
        cardLeadingConstraint.constant = leading
        for constraint in outerGutterConstraints {
            constraint.constant = outer
        }
    }

    private let underlay = NSVisualEffectView()
    private let tint = TintView()
    private var page: NSView?

    /// What the page card casts onto the sidebar material beside it.
    ///
    /// A separate layer because the card itself must clip its contents -- a
    /// `WKWebView` has square corners and the card's mask is the only thing
    /// rounding them -- and a layer that masks to its bounds cannot also cast
    /// a shadow outside them. This one sits behind the card, matches its frame
    /// and corner, and is otherwise empty.
    ///
    /// Without it the card is a rectangle of white that happens to abut the
    /// sidebar. The shadow is what says the page is a sheet lying on the
    /// chrome, which is the whole idea the rounded corners and the gutter are
    /// reaching for.
    private let cardShadow = CALayer()

    /// The colour of the space in front. It goes on the strip around the page
    /// card, not on the card: the page is the site's, and washing it would be
    /// colouring somebody else's document.
    /// See `SidebarViewController.setOpaque`.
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

    /// The strip follows the sidebar through a space switch: part-way between
    /// two colours during the drag, and the rest of the way on release.
    func blendSpaceWash(toward other: NSColor?, fraction: CGFloat) {
        tint.blend(toward: other, fraction: fraction)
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
        // Otherwise the strip beside the card stays saturated while the sidebar
        // it is meant to be part of greys out with the rest of the window.
        underlay.state = .followsWindowActiveState
        underlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(underlay)
        addSubview(tint)

        wantsLayer = true
        cardShadow.cornerCurve = .continuous
        cardShadow.cornerRadius = Style.Metrics.contentCornerRadius
        cardShadow.shadowOffset = CGSize(width: 0, height: -Style.Metrics.cardShadowOffset)
        cardShadow.shadowRadius = Style.Metrics.cardShadowRadius
        cardShadow.shadowOpacity = 1
        cardShadow.actions = ["bounds": NSNull(), "position": NSNull(), "shadowPath": NSNull()]

        card.wantsLayer = true
        card.layer?.cornerRadius = Style.Metrics.contentCornerRadius
        // The measured corner is a squircle, not a circular arc: a circle of the
        // measured radius runs about a pixel wide of the reference at every
        // point on the curve, and `.continuous` lands on it.
        card.layer?.cornerCurve = .continuous
        // The card's four corners clip the toolbar and page together.
        card.layer?.maskedCorners = [
            .layerMinXMinYCorner, .layerMinXMaxYCorner,
            .layerMaxXMinYCorner, .layerMaxXMaxYCorner
        ]
        card.layer?.masksToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        // Under the card's own layer, which is this view's subview and so sits
        // above anything added directly to the backing layer.
        layer?.addSublayer(cardShadow)

        card.addSubview(topBar)
        tabStripRow.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(tabStripRow)
        let stripHeight = tabStripRow.heightAnchor.constraint(equalToConstant: 0)
        tabStripRowHeight = stripHeight
        card.addSubview(bookmarksBar)
        bookmarksBar.isHidden = true
        let barHeight = bookmarksBar.heightAnchor.constraint(equalToConstant: 0)
        barHeight.priority = .required
        bookmarksBarHeight = barHeight

        // The bar's offset from the top of the card. Compact mode animates it
        // so the bar slides out and the card's own mask clips it; the page
        // follows because it is pinned to the bar's bottom edge.
        // Flush while the sidebar is showing: the divider between the two is
        // what the user drags to resize, so the page has to begin exactly where
        // that divider ends or the drag target is not the edge it looks like.
        // With the sidebar hidden there is no divider, and the page needs the
        // same gutter here as it has on its other three sides.
        let cardLeading = card.leadingAnchor.constraint(equalTo: leadingAnchor)
        cardLeadingConstraint = cardLeading
        let initialOuterInset = CardGutter.windowInset(backingScaleFactor: 1)
        outerGutterConstraints = [
            card.topAnchor.constraint(equalTo: topAnchor, constant: initialOuterInset),
            trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: initialOuterInset),
            bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: initialOuterInset)
        ]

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

            cardLeading,

            topBarTop,
            topBar.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: card.trailingAnchor),

            tabStripRow.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            tabStripRow.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            tabStripRow.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stripHeight,

            bookmarksBar.topAnchor.constraint(equalTo: tabStripRow.bottomAnchor),
            bookmarksBar.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            bookmarksBar.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            barHeight
        ] + outerGutterConstraints)

        updateTabStripPlacement()
        updateBackground()
    }

    required init?(coder: NSCoder) {
        fatalError("ContentContainerView is created in code only")
    }

    private func updateTabStripPlacement() {
        let inline = tabStripPlacement == .inToolbar
        if inline {
            topBar.showsInlineTabs = true
            tabStrip.setInlineAddressField(topBar.addressField)
        } else {
            tabStrip.setInlineAddressField(nil)
            topBar.showsInlineTabs = false
        }
        let host = inline ? topBar.inlineTabArea : tabStripRow
        if tabStrip.superview !== host {
            NSLayoutConstraint.deactivate(tabStripConstraints)
            tabStrip.removeFromSuperview()
            host.addSubview(tabStrip)
            tabStripConstraints = [
                tabStrip.topAnchor.constraint(equalTo: host.topAnchor),
                tabStrip.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                tabStrip.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                tabStrip.bottomAnchor.constraint(equalTo: host.bottomAnchor)
            ]
            NSLayoutConstraint.activate(tabStripConstraints)
        }
        tabStrip.isHidden = tabStripPlacement == .hidden
        tabStripRowHeight.constant = tabStripPlacement == .belowToolbar ? TabStripView.height : 0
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

    var onPinchToOverview: (() -> Void)?

    override func magnify(with event: NSEvent) {
        if event.magnification < -0.15 {
            onPinchToOverview?()
        } else {
            super.magnify(with: event)
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cardShadow.frame = card.frame
        cardShadow.shadowPath = CGPath(
            roundedRect: CGRect(origin: .zero, size: card.frame.size),
            cornerWidth: Style.Metrics.contentCornerRadius,
            cornerHeight: Style.Metrics.contentCornerRadius,
            transform: nil
        )
        CATransaction.commit()
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            card.layer?.backgroundColor = Style.Colors.pageFill.cgColor
            // A hairline at the card's edge. The page is usually white and the
            // washed material beside it is usually pale, so in light mode the
            // two meet with almost no contrast and the rounded corner -- the
            // one thing that says this is a card -- disappears.
            card.layer?.borderColor = Style.Colors.hairline.cgColor
            card.layer?.borderWidth = Style.Metrics.hairline
            cardShadow.shadowColor = Style.Colors.cardShadow.cgColor
        }
    }
}

