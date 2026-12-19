import AppKit

/// Brings the Note app forward on a file Kit just saved.
///
/// Note picks the request up from the same inbox the quotes go through. The
/// ".open" extension keeps it apart from them.
struct NoteFileOpener {
    static let noteBundleID = "com.mskkhanh.note"

    private struct Request: Encodable {
        let version = 1
        let path: String
    }

    var inboxDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".note/inbox", directoryHint: .isDirectory)

    @MainActor
    func open(_ file: URL) throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.noteBundleID) else { return }
        try request(file)
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func request(_ file: URL) throws {
        let files = FileManager.default
        if !files.fileExists(atPath: inboxDirectory.path) {
            try files.createDirectory(at: inboxDirectory, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
        }
        let data = try JSONEncoder().encode(Request(path: file.absoluteURL.standardizedFileURL.path))
        try data.write(to: inboxDirectory.appending(path: "\(UUID().uuidString).open", directoryHint: .notDirectory),
                       options: .atomic)
    }
}
