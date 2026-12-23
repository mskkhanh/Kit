import Foundation

/// Opens the X posts Note has filled in and the Facebook reels it has filmed, one tab
/// each, for the user to press Post.
///
/// Note drops `<uuid>.post` and `<uuid>.reel` files in a folder only this user can write
/// to. That is what lets such a tab past a block on its site: a web page has no way to ask
/// for it. Kit opens the address and shows a hint, and never touches the page itself: a
/// reel's film is only what the page gets when the user presses its button for a video.
@MainActor
final class NotePostInbox {
    struct Post: Equatable {
        let url: URL
        let hint: String?
        /// The hosts of the site posted to.
        var hosts = Tab.postingHosts
        /// For the page's file chooser.
        var video: URL?
    }

    private struct ReelRequest: Decodable {
        let version: Int
        let video: String
        let hint: String?
    }

    nonisolated static let reelPage = URL(string: "https://www.facebook.com/reels/create")!

    private struct Request: Decodable {
        let version: Int
        let url: URL
        let hint: String?
    }

    /// The folder's existence tells Note that this Kit takes posts.
    static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".note/kit-inbox", directoryHint: .isDirectory)
    /// Long enough for Kit to start. Anything older is dropped, so no post opens by surprise later.
    private static let lifetime: TimeInterval = 2 * 60

    private let directory: URL
    private let open: (Post) -> Void
    private var watcher: (any DispatchSourceFileSystemObject)?

    init(directory: URL = NotePostInbox.defaultDirectory, open: @escaping (Post) -> Void) {
        self.directory = directory
        self.open = open
    }

    func start() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let folder = Darwin.open(directory.path, O_EVTONLY)
        guard folder >= 0 else { return }
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: folder, eventMask: .write, queue: .main)
        watcher.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.openWaitingPosts() }
        }
        watcher.setCancelHandler { close(folder) }
        watcher.resume()
        self.watcher = watcher
        openWaitingPosts()
    }

    func stop() {
        watcher?.cancel()
        watcher = nil
    }

    func openWaitingPosts(at now: Date = .now) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        let requests = files.filter { ["post", "reel"].contains($0.pathExtension) }.map { file in
            (file, (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
        }
        for (file, written) in requests.sorted(by: { $0.1 < $1.1 }) {
            let post = (try? Data(contentsOf: file)).flatMap(file.pathExtension == "reel" ? Self.reel(from:) : Self.post(from:))
            // Removed first: a request that stayed would open again on the next change.
            guard (try? FileManager.default.removeItem(at: file)) != nil,
                  now.timeIntervalSince(written) < Self.lifetime, let post else { continue }
            open(post)
        }
    }

    /// Only X's own "write a post" page gets through.
    nonisolated static func post(from data: Data) -> Post? {
        guard let request = try? JSONDecoder().decode(Request.self, from: data), request.version == 1,
              let parts = URLComponents(url: request.url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "x.com", parts.path == "/intent/post",
              parts.port == nil, parts.user == nil, parts.password == nil else { return nil }
        return Post(url: request.url, hint: request.hint)
    }

    /// The page is Kit's own choice; the request only names the film.
    nonisolated static func reel(from data: Data) -> Post? {
        guard let request = try? JSONDecoder().decode(ReelRequest.self, from: data), request.version == 1,
              request.video.hasPrefix("/") else { return nil }
        let video = URL(filePath: request.video)
        guard video.pathExtension == "mp4",
              (try? video.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return Post(url: reelPage, hint: request.hint, hosts: Tab.reelHosts, video: video)
    }
}
