import AppKit
import WebKit

/// Shows exactly one tab's page at a time, or an error, or nothing.
///
/// Only the visible tab's web view is in the hierarchy. Background tabs keep
/// their web view but are detached, so AppKit does no layout or drawing for
/// them.
final class WebContainerView: NSView {
    /// Long enough to read as a transition, short enough never to be in the way
    /// of someone switching tabs quickly.
    private static let crossfadeDuration: TimeInterval = 0.12

    var onNewTab: (() -> Void)?
    var isYouTubeTheaterMode = false

    private weak var current: WKWebView?
    private weak var currentDocument: NSView?
    private let pageHost = NSView()
    private let errorPage = ErrorPageView()
    private let emptyState = NSStackView()
    private let pageLoadingCover = NSView()
    private var presentationTask: Task<Void, Never>?
    private var presentationAfterFullscreen: (() -> Void)?
    private var darkPageCommitCount = 0

    var isCoveringUnpaintedPage: Bool { !pageLoadingCover.isHidden }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        pageHost.frame = bounds
        pageHost.autoresizingMask = [.width, .height]
        addSubview(pageHost)
        buildEmptyState()
        pageLoadingCover.translatesAutoresizingMaskIntoConstraints = false
        pageLoadingCover.wantsLayer = true
        pageLoadingCover.layer?.backgroundColor = Style.Colors.pageLoadingFill.cgColor
        pageLoadingCover.isHidden = true
        pageLoadingCover.setAccessibilityElement(false)
        addSubview(pageLoadingCover)
        pin(pageLoadingCover)

        errorPage.translatesAutoresizingMaskIntoConstraints = false
        errorPage.isHidden = true
        addSubview(errorPage)
        pin(errorPage)
    }

    required init?(coder: NSCoder) {
        fatalError("WebContainerView is created in code only")
    }

    override func keyDown(with event: NSEvent) {
        // YouTube can seek without cancelling the DOM key event. WebKit then
        // forwards it up the responder chain, where AppKit would beep.
        if isYouTubeTheaterMode, let current, window?.firstResponder === current,
           event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
           event.specialKey == .leftArrow || event.specialKey == .rightArrow {
            return
        }
        super.keyDown(with: event)
    }

    private func buildEmptyState() {
        let label = NSTextField(labelWithString: "No tab open")
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.textColor = .secondaryLabelColor

        let button = NSButton(title: "New Tab", target: self, action: #selector(newTab))
        button.keyEquivalent = "\r"

        emptyState.setViews([label, button], in: .center)
        emptyState.orientation = .vertical
        emptyState.alignment = .centerX
        emptyState.spacing = 12
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyState)

        NSLayoutConstraint.activate([
            emptyState.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyState.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    private func pin(_ view: NSView) {
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    /// - Parameters:
    ///   - webView: the page to show, or nil when there is no tab.
    ///   - failure: shown instead of the page when the load failed.
    ///   - url: the address the failure refers to.
    ///   - document: a viewer shown over the page, for a tab that is showing
    ///     a document rather than a web page.
    func show(
        _ webView: WKWebView?, document: NSView? = nil, failure: NavigationFailure?, url: URL?,
        isAwaitingFirstCommit: Bool = false, darkPageCommitCount: Int = 0, onRetry: (() -> Void)?
    ) {
        let committedDarkPage = darkPageCommitCount != 0 && darkPageCommitCount != self.darkPageCommitCount
        if let current, current.fullscreenState != .notInFullscreen || presentationAfterFullscreen != nil {
            // WebKit temporarily moves this view to its own window. Ordinary
            // tab updates (including Theater mode) must leave it there.
            let isClosingFullscreen = presentationAfterFullscreen != nil
            if !isClosingFullscreen, webView === current, document == nil, failure == nil,
               !isAwaitingFirstCommit, !committedDarkPage {
                return
            }

            // When the selected page changes, wait for WebKit to return the
            // old view. Keep the most recent presentation if updates arrive meanwhile.
            presentationAfterFullscreen = { [weak self] in
                self?.present(webView, document: document, failure: failure, url: url,
                              isAwaitingFirstCommit: isAwaitingFirstCommit,
                              darkPageCommitCount: darkPageCommitCount, onRetry: onRetry)
            }
            if !isClosingFullscreen {
                current.closeAllMediaPresentations { [weak self] in
                    self?.presentOnceFullscreenEnds()
                }
            }
            return
        }

        present(webView, document: document, failure: failure, url: url,
                isAwaitingFirstCommit: isAwaitingFirstCommit,
                darkPageCommitCount: darkPageCommitCount, onRetry: onRetry)
    }

    /// WebKit can report that media closed, even synchronously, while the view
    /// is still leaving fullscreen. Wait for the state itself, for a bounded
    /// time so a stuck fullscreen cannot hold back the next page forever.
    private func presentOnceFullscreenEnds() {
        guard isCurrentInFullscreen else { return presentPending() }
        Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(3)
            while self?.isCurrentInFullscreen == true, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.presentPending()
        }
    }

    private var isCurrentInFullscreen: Bool {
        current.map { $0.fullscreenState != .notInFullscreen } ?? false
    }

    private func presentPending() {
        let present = presentationAfterFullscreen
        presentationAfterFullscreen = nil
        present?()
    }

    private func present(
        _ webView: WKWebView?, document: NSView?, failure: NavigationFailure?, url: URL?,
        isAwaitingFirstCommit: Bool, darkPageCommitCount: Int, onRetry: (() -> Void)?
    ) {
        let committedDarkPage = darkPageCommitCount != 0 && darkPageCommitCount != self.darkPageCommitCount
        let replacedOverlay = currentDocument != nil && document == nil
        let changedPage = swapWebView(webView)
        self.darkPageCommitCount = darkPageCommitCount
        swapDocument(document)
        updatePageCover(for: webView, holdingForCommit: isAwaitingFirstCommit,
                        showingOverlay: document != nil || failure != nil,
                        changedPage: changedPage || committedDarkPage || replacedOverlay)

        emptyState.isHidden = webView != nil || document != nil || failure != nil

        if let failure {
            errorPage.configure(with: failure, url: url)
            errorPage.onRetry = onRetry
            reveal(errorPage)
        } else if !errorPage.isHidden {
            errorPage.isHidden = true
        }
    }

    private func swapDocument(_ document: NSView?) {
        guard document !== currentDocument else { return }
        currentDocument?.removeFromSuperview()
        currentDocument = document
        guard let document else { return }
        document.translatesAutoresizingMaskIntoConstraints = false
        addSubview(document, positioned: .below, relativeTo: errorPage)
        pin(document)
        if !(document is WebsiteBlockedView) { reveal(document) }
        window?.makeFirstResponder(document)
    }

    /// The view on top for the tab: its document if it has one, else its page.
    var visibleContent: NSView? { currentDocument ?? current }

    @discardableResult
    private func swapWebView(_ webView: WKWebView?) -> Bool {
        guard webView !== current || (webView != nil && webView?.superview !== pageHost) else { return false }

        // Removing a focused page does not make WebKit end Secure Input, which a
        // password field turns on. Left on, it blocks input methods in the next tab.
        if let current, let focused = window?.firstResponder as? NSView, focused.isDescendant(of: current) {
            window?.makeFirstResponder(nil)
        }
        current?.removeFromSuperview()
        current = webView

        guard let webView else { return true }
        // WebKit carries the frame and autoresizing mask into fullscreen and
        // back. Constraints from the browser window cannot follow that move.
        webView.translatesAutoresizingMaskIntoConstraints = true
        webView.frame = pageHost.bounds
        webView.autoresizingMask = [.width, .height]
        pageHost.addSubview(webView)
        window?.makeFirstResponder(webView)
        return true
    }

    private func updatePageCover(
        for webView: WKWebView?, holdingForCommit: Bool, showingOverlay: Bool, changedPage: Bool
    ) {
        if changedPage || holdingForCommit || showingOverlay || webView == nil {
            presentationTask?.cancel()
            presentationTask = nil
        }
        guard let webView, !showingOverlay else {
            pageLoadingCover.isHidden = true
            return
        }
        if changedPage || holdingForCommit { pageLoadingCover.isHidden = false }
        guard !holdingForCommit, isCoveringUnpaintedPage, presentationTask == nil else { return }

        presentationTask = Task { [weak self, weak webView] in
            let deadline = ContinuousClock.now + .seconds(3)
            repeat {
                let ready = await Self.waitForRenderReply(until: deadline) { [weak webView] reply in
                    webView?.callAsyncJavaScript(
                        """
                        function readyToShow() {
                            if (!document.body) return false;
                            const theme = document.getElementById(darkModeStyleID);
                            if (theme?.hasAttribute(darkModePending)) return false;
                            // A streaming page can show the HTML that has already been recolored.
                            return document.readyState !== 'loading'
                                || (!!theme && getComputedStyle(document.documentElement).colorScheme === 'dark');
                        }
                        if (!readyToShow()) return false;
                        await new Promise(resolve => {
                            setTimeout(resolve, 150);
                            requestAnimationFrame(() => requestAnimationFrame(resolve));
                        });
                        return readyToShow();
                        """,
                        arguments: [
                            "darkModeStyleID": BoostCoordinator.darkModeElementID,
                            "darkModePending": SmartDarkMode.pendingAttribute,
                        ],
                        in: nil, in: .defaultClient,
                        completionHandler: { result in
                            reply(((try? result.get()) as? Bool) == true)
                        }
                    )
                }
                guard ready == false, !Task.isCancelled else { break }
                try? await Task.sleep(for: .milliseconds(35))
            } while !Task.isCancelled && ContinuousClock.now < deadline

            guard !Task.isCancelled else { return }
            // WebKit may report an animation frame before the composited page
            // reaches the window. Allow a few frames for an all-white snapshot.
            let configuration = WKSnapshotConfiguration()
            configuration.snapshotWidth = 32
            configuration.afterScreenUpdates = true
            let snapshotDeadline = ContinuousClock.now + .milliseconds(350)
            repeat {
                let blank = await Self.waitForRenderReply(until: snapshotDeadline) { [weak webView] reply in
                    webView?.takeSnapshot(with: configuration) { image, _ in
                        reply(image.map(Self.isBlankWhiteFrame) ?? false)
                    }
                }
                guard blank == true, !Task.isCancelled else { break }
                try? await Task.sleep(for: .milliseconds(35))
            } while !Task.isCancelled && ContinuousClock.now < snapshotDeadline

            // Give the updated surface time to reach the window before revealing it.
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled, let self, let webView, self.current === webView else { return }
            self.presentationTask = nil
            self.pageLoadingCover.isHidden = true
        }
    }

    /// A hidden page can stop its timers before WebKit replies. A cancellable
    /// wait with a native deadline keeps that reply from owning the web view.
    private static func waitForRenderReply(
        until deadline: ContinuousClock.Instant,
        start: (@escaping @Sendable (Bool) -> Void) -> Void
    ) async -> Bool? {
        let (replies, continuation) = AsyncStream<Bool>.makeStream()
        let timeout = Task {
            try? await Task.sleep(until: deadline)
            continuation.finish()
        }
        defer { timeout.cancel() }
        start { value in
            continuation.yield(value)
            continuation.finish()
        }
        var iterator = replies.makeAsyncIterator()
        return await iterator.next()
    }

    private static func isBlankWhiteFrame(_ image: NSImage) -> Bool {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        return (1...3).allSatisfy { row in
            (1...3).allSatisfy { column in
                let x = min(bitmap.pixelsWide - 1, bitmap.pixelsWide * column / 4)
                let y = min(bitmap.pixelsHigh - 1, bitmap.pixelsHigh * row / 4)
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                return color.alphaComponent > 0.98 && color.redComponent > 0.97
                    && color.greenComponent > 0.97 && color.blueComponent > 0.97
            }
        }
    }

    /// Fades a view in rather than snapping it, which is the whole of the
    /// animation budget here: anything longer gets in the way of switching tabs.
    private func reveal(_ view: NSView) {
        view.isHidden = false
        view.wantsLayer = true
        view.layer?.opacity = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.crossfadeDuration
            context.allowsImplicitAnimation = true
            view.animator().layer?.opacity = 1
        }
    }

    @objc private func newTab() {
        onNewTab?()
    }
}
