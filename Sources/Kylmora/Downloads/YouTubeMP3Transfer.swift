import Foundation

/// One user-initiated audio download. The helper writes to a private working
/// directory, and the manager publishes the MP3 only after conversion succeeds.
@MainActor
final class YouTubeMP3Transfer {
    static let messageName = "kylmoraYouTubeMP3"
    static let hosts = ["youtube.com", "www.youtube.com", "m.youtube.com"]

    private nonisolated static let helperDirectories = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"]

    /// Where a command-line helper is installed, if it is.
    nonisolated static func helper(_ name: String) -> String? {
        helperDirectories.lazy.map { "\($0)/\(name)" }.first(where: FileManager.default.isExecutableFile(atPath:))
    }

    /// What yt-dlp runs YouTube's scripts with, as its --js-runtimes wants it.
    nonisolated static var javaScriptRuntime: String? {
        helper("deno").map { "deno:\($0)" } ?? helper("node").map { "node:\($0)" }
    }

    private let process = Process()
    private let workspace: URL
    private let diagnostics: FileHandle
    private let output = Pipe()

    /// Bytes of audio fetched. Indeterminate until the size is known, and again
    /// while FFmpeg converts the file, which reports nothing.
    let progress: Progress = {
        let progress = Progress(totalUnitCount: -1)
        progress.kind = .file
        progress.fileOperationKind = .downloading
        return progress
    }()
    private var wasCancelled = false

    struct Failure: LocalizedError {
        var errorDescription: String?

        init(_ message: String) {
            errorDescription = message
        }
    }

    static func watchURL(from url: URL?, videoID: String) -> URL? {
        guard let url, url.scheme == "https", let host = url.host(), hosts.contains(host),
              url.port == nil || url.port == 443, url.user == nil, url.password == nil,
              url.path == "/watch", videoID.utf8.count == 11,
              videoID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              query.filter({ $0.name == "v" }).map(\.value) == [videoID]
        else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=\(videoID)")
    }

    private static let progressTemplate = "download:KIT %(progress.status)s %(progress.downloaded_bytes)s "
        + "%(progress.total_bytes)s %(progress.total_bytes_estimate)s"

    /// Applies the newest progress line in a chunk of yt-dlp output.
    nonisolated static func update(_ progress: Progress, from text: String) {
        guard let line = text.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix("KIT ") }) else { return }
        let fields = line.split(separator: " ")
        guard fields.count == 5, fields[1] == "downloading", let received = Double(fields[2]),
              let total = Double(fields[3]) ?? Double(fields[4]), total.isFinite, total > 0
        else {
            progress.totalUnitCount = -1
            return
        }
        progress.totalUnitCount = Int64(total)
        progress.completedUnitCount = Int64(min(received, total))
    }

    init(source: URL) throws {
        let manager = FileManager.default
        guard let downloader = Self.helper("yt-dlp"), let ffmpeg = Self.helper("ffmpeg"),
              let runtime = Self.javaScriptRuntime
        else { throw Failure("MP3 download requires yt-dlp, FFmpeg and Deno or Node.js.") }

        workspace = manager.temporaryDirectory.appending(path: "Kit-MP3-\(UUID())", directoryHint: .isDirectory)
        do {
            try manager.createDirectory(at: workspace, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
            let log = workspace.appending(path: "download.log")
            try Data().write(to: log)
            diagnostics = try FileHandle(forWritingTo: log)
        } catch {
            try? manager.removeItem(at: workspace)
            throw error
        }

        process.executableURL = URL(filePath: downloader)
        process.currentDirectoryURL = workspace
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = diagnostics
        process.arguments = [
            "--ignore-config", "--no-plugin-dirs", "--no-remote-components", "--no-update",
            "--no-cookies", "--no-cookies-from-browser", "--no-cache-dir",
            "--no-js-runtimes", "--js-runtimes", runtime,
            "--ffmpeg-location", URL(filePath: ffmpeg).deletingLastPathComponent().path(percentEncoded: false),
            "--no-playlist", "--quiet", "--no-warnings",
            "--progress", "--newline", "--progress-template", Self.progressTemplate, "--socket-timeout", "20",
            "--abort-on-unavailable-fragments", "--format", "bestaudio/best",
            "--extract-audio", "--audio-format", "mp3", "--audio-quality", "0",
            "--output", "audio.%(ext)s", "--", source.absoluteString
        ]
    }

    func start(completion: @escaping @MainActor (Result<URL, any Error>) -> Void) throws {
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            Task { @MainActor in
                guard let self else { return }
                defer { self.cleanUp() }
                guard !self.wasCancelled else {
                    completion(.failure(CancellationError()))
                    return
                }
                let file = self.workspace.appending(path: "audio.mp3")
                let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard status == 0, values?.isRegularFile == true, (values?.fileSize ?? 0) > 0 else {
                    completion(.failure(Failure(self.failureMessage())))
                    return
                }
                completion(.success(file))
            }
        }
        output.fileHandleForReading.readabilityHandler = { [progress] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            Self.update(progress, from: String(decoding: data, as: UTF8.self))
        }
        do {
            try process.run()
        } catch {
            cleanUp()
            throw error
        }
    }

    func cancel() {
        wasCancelled = true
        if process.isRunning { process.terminate() }
    }

    private func failureMessage() -> String {
        let fallback = "Could not download audio from this YouTube video."
        let log = workspace.appending(path: "download.log")
        guard let handle = try? FileHandle(forReadingFrom: log) else { return fallback }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(),
              (try? handle.seek(toOffset: size - min(size, 8192))) != nil,
              let data = try? handle.read(upToCount: 8192),
              let line = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
                  .last(where: { $0.hasPrefix("ERROR: ") })
        else { return fallback }
        return String(line.dropFirst("ERROR: ".count).prefix(240))
    }

    private func cleanUp() {
        process.terminationHandler = nil
        output.fileHandleForReading.readabilityHandler = nil
        try? diagnostics.close()
        try? FileManager.default.removeItem(at: workspace)
    }
}
