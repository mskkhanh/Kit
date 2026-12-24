import AVFoundation
import Foundation

/// The film Note made for the post written in a tab. The site gets it the first time the user
/// presses the site's own button for a file; the page itself is never touched. Later the usual
/// panel opens, as something else may be wanted.
///
/// X opens before the film is done. A button pressed by then waits for it for a while, and a
/// second press opens the usual panel.
@MainActor
final class VideoOffer {
    typealias Reply = @MainActor ([URL]?) -> Void

    /// Which note this is for, as Note calls it.
    let note: String?
    let hosts: Set<String>
    private(set) var video: URL?
    /// Told when a press starts to wait, and when it waited in vain.
    var onWait: (() -> Void)?
    var onGiveUp: (() -> Void)?

    private var isGiven = false
    private var isExpected: Bool
    private let patience: TimeInterval
    private let ends: Date
    private var waiting: (reply: Reply, timer: Timer)?

    init(note: String? = nil, hosts: Set<String>, video: URL? = nil, isExpected: Bool = false,
         patience: TimeInterval = 3 * 60, ends: Date = .distantFuture) {
        self.note = note
        self.hosts = hosts
        self.video = video
        self.isExpected = isExpected
        self.patience = patience
        self.ends = ends
    }

    var isWaiting: Bool { waiting != nil }

    /// Whether a page of `origin` asking for a file is answered here, now or once the film is
    /// done. If not, `reply` is not kept.
    func answer(_ origin: URL?, reply: @escaping Reply) -> Bool {
        guard let origin, origin.scheme == "https", WebsiteBlocks.isBlocked(origin, by: hosts),
              !isGiven, ends > .now else { return false }
        if let video {
            guard FileManager.default.isReadableFile(atPath: video.path) else { return false }
            isGiven = true
            reply([video])
            return true
        }
        guard isExpected, !isWaiting else {
            cancel()
            return false
        }
        let timer = Timer(timeInterval: patience, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.expectNothing()
                self?.onGiveUp?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        waiting = (reply, timer)
        onWait?()
        return true
    }

    /// The film is done. Returns whether a press was waiting for it.
    @discardableResult
    func arrive(_ video: URL) -> Bool {
        self.video = video
        isGiven = false
        guard let waiting else { return false }
        self.waiting = nil
        waiting.timer.invalidate()
        isGiven = true
        waiting.reply([video])
        return true
    }

    /// No film will come: the next press opens the usual panel.
    func expectNothing() {
        isExpected = false
        cancel()
    }

    /// WebKit needs an answer to every request for a file, also when the page goes away.
    func cancel() {
        guard let waiting else { return }
        self.waiting = nil
        waiting.timer.invalidate()
        waiting.reply(nil)
    }

    /// Why X would refuse `video` from an account that does not pay, if it would.
    /// https://help.x.com/en/using-x/x-videos
    nonisolated static func problemOnX(_ video: URL) async -> String? {
        let size = (try? video.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let duration = try? await AVURLAsset(url: video).load(.duration)
        return problemOnX(seconds: duration?.seconds, bytes: size)
    }

    nonisolated static func problemOnX(seconds: Double?, bytes: Int) -> String? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return "Không đọc được video, bài X chỉ có chữ." }
        // The sound may end a moment after the last picture.
        if seconds >= 140.5 { return "Video dài \(Int(seconds.rounded())) giây, X chỉ nhận 140 giây. Bài X chỉ có chữ." }
        if bytes > 512 * 1_048_576 { return "Video nặng \(bytes / 1_048_576) MB, X chỉ nhận 512 MB. Bài X chỉ có chữ." }
        return nil
    }
}
