import AppKit
import CoreLocation
import WebKit

/// The per-site choices that can only be honoured from inside the page.
///
/// WebKit has no public switch for a page's use of autoplay, notifications,
/// geolocation, screen capture or picture in picture, and no reader. So each
/// of those is a script Kylmora puts in the page. The document-start policy
/// is injected before the behavior scripts that read it.
///
/// Notifications and geolocation are provided, not just gated: the page's
/// calls come to Kylmora over a message handler, and Kylmora answers them with the
/// system's notification centre and Core Location.
@MainActor
final class SitePolicy: NSObject {
    static let shared = SitePolicy()

    static let messageName = "kylmoraSite"
    private static let policyPrefix = "window.__kylmoraSite = "

    private let settings: SiteSettings
    private let centre: WebNotificationCentre
    private let youtubeLoopRanges: YouTubeLoopRanges
    private let controllers = NSHashTable<WKUserContentController>.weakObjects()
    private let location = LocationProvider()
    /// The tab behind a web view, for reports that belong to a tab.
    var tabResolver: ((WKWebView) -> Tab?)?

    init(settings: SiteSettings = .shared, centre: WebNotificationCentre = .shared,
         youtubeLoopRanges: YouTubeLoopRanges = YouTubeLoopRanges()) {
        self.settings = settings
        self.centre = centre
        self.youtubeLoopRanges = youtubeLoopRanges
    }

    /// Adds the behaviour scripts and the message handler once.
    func attach(_ controller: WKUserContentController) {
        guard !controllers.contains(controller) else { return }
        controllers.add(controller)
        controller.addScriptMessageHandler(self, contentWorld: .page, name: Self.messageName)
        controller.addScriptMessageHandler(self, contentWorld: .defaultClient, name: YouTubeTheaterMode.messageName)
        controller.addScriptMessageHandler(self, contentWorld: .defaultClient, name: YouTubeLoopButton.messageName)
        controller.addScriptMessageHandler(self, contentWorld: .defaultClient, name: YouTubeMP3Transfer.messageName)
        controller.addScriptMessageHandler(self, contentWorld: .defaultClient, name: YouTubeCaptions.messageName)
        for script in SiteBehaviourScripts.all {
            controller.addUserScript(script)
        }
    }

    /// Calculates a deterministic seed for a given space identity.
    func seed(for spaceIdentity: Space.Identity?) -> Int {
        switch spaceIdentity {
        case .standard, nil:
            return 42069
        case .isolated(let uuid):
            return abs(uuid.hashValue)
        case .ephemeral(let uuid):
            return abs(uuid.hashValue)
        }
    }

    /// A page is about to load on `url`: give its scripts the site's values.
    func apply(for url: URL?, to controller: WKUserContentController, spaceIdentity: Space.Identity? = nil) {
        var policy: [String: Any] = settings.policy(for: url)
        policy["spaceSeed"] = seed(for: spaceIdentity)
        policy["canvasNoise"] = Settings.shared.canvasNoiseEnabled
        policy["audioNoise"] = Settings.shared.audioNoiseEnabled
        policy["hardwareMasking"] = Settings.shared.hardwareMaskingEnabled
        if !Settings.shared.antiFingerprintingEnabled {
            policy["antiFingerprinting"] = "off"
        }
        if !Settings.shared.blockHostilePageBehaviour {
            policy["blockHostileBehaviour"] = "off"
        }
        guard let data = try? JSONSerialization.data(withJSONObject: policy) else { return }
        let host = url?.host()?.lowercased() ?? ""
        let isYouTube = YouTubeAdBlocking.hosts.contains(host) || host == "youtu.be"
        let blocksYouTubeAds = isYouTube && Settings.shared.contentBlocking.blocksAds && settings.blocksContent(for: url)
        let source = Self.policyPrefix + String(decoding: data, as: UTF8.self) + ";"
            + (blocksYouTubeAds ? "\n" + YouTubeAdBlocking.blockingScript : "")
        let scripts = controller.userScripts
        guard scripts.first?.source != source else { return }
        let others = scripts.filter { !$0.source.hasPrefix(Self.policyPrefix) }
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        for script in others { controller.addUserScript(script) }
    }

    // MARK: - Notifications

    /// The origin a notification belongs to: scheme and host, so that two
    /// pages on the same site share a group in the notification centre and
    /// neither can close the other site's notifications.
    static func origin(of url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host() else { return nil }
        guard scheme == "http" || scheme == "https" else { return nil }
        if let port = url.port { return "\(scheme)://\(host):\(port)" }
        return "\(scheme)://\(host)"
    }

    /// Asks the person, then remembers the answer where the Websites pane can
    /// show it. Without writing it back, a page that was granted permission
    /// would find `Notification.permission` back at "default" on its next load
    /// and ask again on every visit.
    private func requestNotificationAuthorisation(for url: URL?) async -> Bool {
        let granted = await centre.requestAuthorisation()
        if let host = url?.host() {
            settings.update { $0.set(granted ? "allow" : "deny", for: host, in: .notifications) }
        }
        return granted
    }

    private func handleYouTubeLoopRange(_ message: WKScriptMessage) -> (Any?, String?) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https",
              YouTubeAdBlocking.hosts.contains(origin.host),
              message.webView?.configuration.websiteDataStore.isPersistent == true,
              let body = message.body as? [String: Any],
              let videoID = body["videoID"] as? String, (1...64).contains(videoID.utf8.count),
              videoID.allSatisfy({ character in
                  character.isASCII && (character.isLetter || character.isNumber || character == "-" || character == "_")
              }) else { return (nil, nil) }

        switch body["operation"] as? String {
        case "load":
            return (youtubeLoopRanges.segment(for: videoID)?.payload, nil)
        case "save":
            let end = body["end"] as? Double
            guard let start = body["start"] as? Double, body["end"] == nil || end != nil,
                  let segment = YouTubeLoopRanges.Segment(start: start, end: end) else { return (nil, nil) }
            youtubeLoopRanges.set(segment, for: videoID)
        case "clear":
            youtubeLoopRanges.set(nil, for: videoID)
        default:
            break
        }
        return (nil, nil)
    }
}

extension SitePolicy: WKScriptMessageHandlerWithReply {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        if message.name == YouTubeLoopButton.messageName {
            return handleYouTubeLoopRange(message)
        }
        if message.name == YouTubeMP3Transfer.messageName || message.name == YouTubeCaptions.messageName {
            let origin = message.frameInfo.securityOrigin
            guard message.frameInfo.isMainFrame, origin.protocol == "https",
                  YouTubeMP3Transfer.hosts.contains(origin.host),
                  let webView = message.webView, webView.url?.host() == origin.host,
                  let videoID = message.body as? String,
                  let source = YouTubeMP3Transfer.watchURL(from: webView.url, videoID: videoID)
            else { return (nil, "The current YouTube video could not be identified.") }
            if message.name == YouTubeCaptions.messageName {
                (webView.window?.windowController as? BrowserWindowController)?.addVideoToNote(source)
                return (nil, nil)
            }
            guard settings.allowsDownloads(for: webView.url) else {
                return (nil, "Downloads are disabled for this website in Kit Settings.")
            }
            DownloadManager.shared.downloadYouTubeMP3(from: source, title: webView.title, host: webView)
            return (nil, nil)
        }
        if message.name == YouTubeTheaterMode.messageName {
            guard message.frameInfo.isMainFrame, let enabled = message.body as? Bool,
                  let webView = message.webView, let tab = tabResolver?(webView) else { return (nil, nil) }
            if enabled {
                guard let url = webView.url, url.scheme == "https", url.path == "/watch",
                      let host = url.host(), ["youtube.com", "www.youtube.com", "m.youtube.com"].contains(host)
                else { return (nil, nil) }
            }
            tab.setYouTubeTheaterMode(enabled)
            return (nil, nil)
        }
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else {
            return (nil, "Unrecognised message.")
        }
        let pageURL = message.frameInfo.request.url ?? message.webView?.url
        let site = pageURL?.host() ?? "a website"
        switch kind {
        case "askNotification":
            if settings.permission(.notifications, for: pageURL) == .deny { return ("denied", nil) }
            return (await requestNotificationAuthorisation(for: pageURL) ? "granted" : "denied", nil)
        case "notification":
            guard settings.permission(.notifications, for: pageURL) != .deny else { return (nil, "Denied.") }
            guard let origin = Self.origin(of: pageURL) else { return (nil, "Denied.") }
            var payload = body
            if payload["title"] == nil { payload["title"] = site }
            let tabID = message.webView.flatMap { tabResolver?($0) }?.id
            let id = await centre.show(payload: payload, origin: origin, tabID: tabID)
            return (id, nil)
        case "closeNotification":
            guard let origin = Self.origin(of: pageURL), let id = body["id"] as? String else { return (nil, "Unknown.") }
            centre.close(id: id, origin: origin)
            return (true, nil)
        case "getNotifications":
            guard let origin = Self.origin(of: pageURL) else { return ([], nil) }
            let tag = body["tag"] as? String ?? ""
            return (centre.notifications(origin: origin, tag: tag), nil)
        case "pictureInPicture":
            if let webView = message.webView, let tab = tabResolver?(webView) {
                tab.setPictureInPicture(body["active"] as? Bool ?? false)
            }
            return (true, nil)
        case "mediaPlayback":
            if let webView = message.webView, let tab = tabResolver?(webView) {
                let isPlaying = body["isPlaying"] as? Bool ?? false
                let hasAudio = body["hasAudio"] as? Bool ?? false
                let hasVideo = body["hasVideo"] as? Bool ?? false
                let isMuted = body["isMuted"] as? Bool ?? false
                let title = body["title"] as? String ?? ""
                let artist = body["artist"] as? String ?? ""
                tab.setMediaState(
                    isPlaying: isPlaying,
                    hasAudio: hasAudio,
                    hasVideo: hasVideo,
                    isMuted: isMuted,
                    title: title,
                    artist: artist
                )
            }
            return (true, nil)
        case "geolocation":
            guard settings.permission(.location, for: pageURL) != .deny else { return (["error": "denied"], nil) }
            do {
                let fix = try await location.currentLocation()
                return ([
                    "latitude": fix.coordinate.latitude, "longitude": fix.coordinate.longitude,
                    "accuracy": fix.horizontalAccuracy, "timestamp": fix.timestamp.timeIntervalSince1970 * 1000
                ], nil)
            } catch {
                return (["error": "unavailable", "message": error.localizedDescription], nil)
            }
        default:
            return (nil, "Unrecognised message.")
        }
    }
}

/// One location fix at a time from Core Location, with the system's own
/// permission prompt on first use.
@MainActor
private final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation, Error>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func currentLocation() async throws -> CLLocation {
        try await withCheckedThrowingContinuation { continuation in
            waiting.append(continuation)
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                manager.requestLocation()
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // The manager is read back through `self` on the main actor rather
        // than carried into the task: it is not `Sendable`, and it is ours.
        Task { @MainActor in
            switch self.manager.authorizationStatus {
            case .authorized, .authorizedAlways:
                if !waiting.isEmpty { self.manager.requestLocation() }
            case .denied, .restricted:
                fail(CLError(.denied))
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let fix = locations.last else { return }
        Task { @MainActor in
            let continuations = waiting
            waiting.removeAll()
            for continuation in continuations { continuation.resume(returning: fix) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in fail(error) }
    }

    private func fail(_ error: Error) {
        let continuations = waiting
        waiting.removeAll()
        for continuation in continuations { continuation.resume(throwing: error) }
    }
}
