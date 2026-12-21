import CryptoKit
import Foundation

enum NoteImageMarkdown {
    static let directoryName = "image"

    static func isImage(_ text: String) -> Bool {
        text.wholeMatch(of: /!\[(?:\\.|[^\]\\])*\]\([^\n]*\)/) != nil
    }

    static func remoteLines(in markdown: String) -> [String: URL] {
        remoteImages(in: markdown).reduce(into: [:]) { $0[String($1.line)] = $1.url }
    }

    /// Remote image lines outside code fences, in order.
    private static func remoteImages(in markdown: String) -> [(line: Substring, url: URL)] {
        var images: [(line: Substring, url: URL)] = []
        var fence: String?
        for line in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let text = BilingualMarkdown.split(String(line)).text
            if let open = fence {
                if text.hasPrefix(open) { fence = nil }
                continue
            }
            if let marker = BilingualMarkdown.fenceMarker(text) {
                fence = marker
                continue
            }
            guard let match = text.wholeMatch(of: /!\[[^\]]*\]\(<([^<>]+)>\)/),
                  let url = URL(string: match.1.replacingOccurrences(of: "&amp;", with: "&")),
                  ArticleMarkdownScript.isWebPage(url) || url.scheme == "data" else { continue }
            images.append((line, url))
        }
        return images
    }

    static func replacements(in markdown: String, files: [URL: URL], beside note: URL) -> [String: String] {
        remoteLines(in: markdown).reduce(into: [:]) { result, image in
            guard let file = files[image.value], let end = image.key.range(of: "](<") else { return }
            result[image.key] = String(image.key[..<end.upperBound]) + relativePath(to: file, from: note) + ">)"
        }
    }

    static func replacingLines(in markdown: String, with replacements: [String: String]) -> String {
        guard !replacements.isEmpty else { return markdown }
        var output = ""
        var cursor = markdown.startIndex
        for image in remoteImages(in: markdown) {
            guard let replacement = replacements[String(image.line)] else { continue }
            output += markdown[cursor..<image.line.startIndex]
            output += replacement
            cursor = image.line.endIndex
        }
        return output + markdown[cursor...]
    }

    static func relativePath(to file: URL, from note: URL) -> String {
        let origin = note.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let target = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let common = zip(origin, target).prefix { $0 == $1 }.count
        let path = (Array(repeating: "..", count: origin.count - common) + target.dropFirst(common)).joined(separator: "/")
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }
}

struct NoteArticleImages: Sendable {
    let workspace: URL
    private static let limit = 25 * 1024 * 1024
    private static let extensions = ["jpg", "png", "gif", "webp", "avif", "svg"]
    private static let types = [
        "image/jpeg": "jpg", "image/jpg": "jpg", "image/png": "png", "image/gif": "gif",
        "image/webp": "webp", "image/avif": "avif", "image/svg+xml": "svg"
    ]

    static func stem(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func fileExtension(mimeType: String?, url: URL) -> String? {
        let mime = mimeType?.split(separator: ";", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespaces).lowercased()
        if let mime, let ext = types[mime] { return ext }
        guard mime == nil || mime == "application/octet-stream" || mime?.hasPrefix("image/") == true else { return nil }
        let ext = url.pathExtension.lowercased()
        return ext == "jpeg" ? "jpg" : (extensions.contains(ext) ? ext : nil)
    }

    func download(_ urls: Set<URL>, page: URL, cookies: [HTTPCookie]) async -> [URL: URL] {
        guard !urls.isEmpty else { return [:] }
        let directory = workspace.appending(path: NoteImageMarkdown.directoryName, directoryHint: .isDirectory)
        let files = FileManager.default
        // Keep article assets inside the workspace even if an image symlink was created there.
        guard (try? files.destinationOfSymbolicLink(atPath: directory.path)) == nil,
              (try? files.createDirectory(at: directory, withIntermediateDirectories: true)) != nil else { return [:] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 20
        for cookie in cookies { configuration.httpCookieStorage?.setCookie(cookie) }
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        var pending = urls.makeIterator()
        return await withTaskGroup(of: (URL, URL?).self) { group in
            for _ in 0..<4 {
                guard let url = pending.next() else { break }
                group.addTask { (url, await Self.download(url, into: directory, page: page, session: session)) }
            }
            var saved: [URL: URL] = [:]
            for await (url, file) in group {
                saved[url] = file
                if let next = pending.next() {
                    group.addTask { (next, await Self.download(next, into: directory, page: page, session: session)) }
                }
            }
            return saved
        }
    }

    private static func download(_ url: URL, into directory: URL, page: URL, session: URLSession) async -> URL? {
        let stem = stem(for: url)
        for ext in extensions {
            let file = directory.appending(path: "\(stem).\(ext)", directoryHint: .notDirectory)
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
            if let values = try? file.resourceValues(forKeys: keys),
               values.isRegularFile == true, values.isSymbolicLink != true { return file }
        }
        var request = URLRequest(url: url)
        var referrer = URLComponents(url: page, resolvingAgainstBaseURL: false)
        referrer?.fragment = nil
        referrer?.user = nil
        referrer?.password = nil
        request.setValue(referrer?.string, forHTTPHeaderField: "Referer")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            if url.scheme != "data" {
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            }
            guard response.expectedContentLength <= Int64(limit),
                  let ext = fileExtension(mimeType: response.mimeType, url: response.url ?? url)
                    ?? fileExtension(mimeType: response.mimeType, url: url) else { return nil }
            var data = Data()
            if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
            for try await byte in bytes {
                guard data.count < limit else { return nil }
                data.append(byte)
            }
            guard !data.isEmpty else { return nil }
            let file = directory.appending(path: "\(stem).\(ext)", directoryHint: .notDirectory)
            try data.write(to: file, options: .atomic)
            return file
        } catch {
            return nil
        }
    }
}
