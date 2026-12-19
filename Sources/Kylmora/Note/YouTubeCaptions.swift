import Foundation

/// A YouTube video's captions, read as an article: the spoken words joined
/// into paragraphs, under the video's chapters.
struct YouTubeCaptions {
    static let messageName = "kylmoraYouTubeNote"

    struct Failure: LocalizedError, Equatable {
        var errorDescription: String?

        init(_ message: String) {
            errorDescription = message
        }
    }

    /// What yt-dlp knows about the video, as far as captions go.
    struct Video: Decodable {
        struct Chapter: Decodable {
            let start_time: Double
            let title: String
        }

        struct File: Decodable {
            let ext: String
            let url: URL
        }

        let title: String
        var channel: String?
        var language: String?
        var chapters: [Chapter]?
        /// Written by people, by language.
        var subtitles: [String: [File]]?
        /// YouTube's own. "xx-orig" is what was heard; nearly every other
        /// language is a machine translation of it.
        var automatic_captions: [String: [File]]?

        /// The best captions to read: English written by people, then
        /// English as heard, then the spoken language.
        var captions: URL? {
            let written = (subtitles ?? [:]).compactMapValues(Self.json)
            let automatic = (automatic_captions ?? [:]).compactMapValues(Self.json)
            func pick(_ files: [String: URL], _ language: String) -> URL? {
                files[language] ?? files.filter { $0.key.hasPrefix(language + "-") }.min { $0.key < $1.key }?.value
            }
            if let english = pick(written, "en") { return english }
            // A video dubbed into other languages has an "-orig" for each of them.
            let heard = automatic.filter { $0.key.hasSuffix("-orig") }
            if let english = pick(heard, "en") { return english }
            let main = language?.split(separator: "-").first.map { $0 + "-" }
            let original = heard.min {
                (main.map($0.key.hasPrefix) == true ? 0 : 1, $0.key) < (main.map($1.key.hasPrefix) == true ? 0 : 1, $1.key)
            }
            let spoken = (original?.key ?? language)?.split(separator: "-").first.map(String.init)
            if spoken != "en", let spoken, let own = pick(written, spoken) { return own }
            return original?.value ?? automatic["en"] ?? written.min { $0.key < $1.key }?.value
        }

        private static func json(_ files: [File]) -> URL? {
            files.first { $0.ext == "json3" && $0.url.scheme == "https" }?.url
        }
    }

    struct Word: Equatable {
        let start: Double
        let text: String

        /// Closes a sentence, with or without a quote mark after the stop.
        var endsSentence: Bool {
            guard !["Mr.", "Mrs.", "Ms.", "Dr.", "St.", "vs."].contains(text) else { return false }
            return text.wholeMatch(of: /.*[.?!…]["'”’)\]]*/) != nil
        }
    }

    // MARK: - Fetching

    static func article(for video: URL) async throws -> NoteArticle {
        let info = try await lookUp(video)
        guard let captions = info.captions else { throw Failure("This video has no captions") }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: captions, timeoutInterval: 30))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw Failure(status == 429 ? "YouTube is limiting requests, try again later" : "Couldn't get the captions (\(status))")
        }
        let markdown = markdown(words(in: data), chapters: info.chapters ?? [])
        guard !markdown.isEmpty else { throw Failure("This video has no captions") }
        return NoteArticle(title: info.title, markdown: markdown, byline: info.channel)
    }

    private static func lookUp(_ video: URL) async throws -> Video {
        guard let downloader = YouTubeMP3Transfer.helper("yt-dlp") else {
            throw Failure("Reading captions requires yt-dlp")
        }
        let process = Process()
        process.executableURL = URL(filePath: downloader)
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.arguments = [
            "--ignore-config", "--no-plugin-dirs", "--no-remote-components", "--no-update",
            "--no-cookies", "--no-cookies-from-browser", "--no-cache-dir", "--no-js-runtimes"
        ] + (YouTubeMP3Transfer.javaScriptRuntime.map { ["--js-runtimes", $0] } ?? []) + [
            "--no-playlist", "--quiet", "--no-warnings", "--socket-timeout", "20",
            "--skip-download", "--ignore-no-formats-error",
            "--print", "%(.{title,channel,language,chapters,subtitles,automatic_captions})j",
            "--", video.absoluteString
        ]
        let stdout = Pipe(), stderr = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let errors = Task.detached { (try? stderr.fileHandleForReading.readToEnd()) ?? Data() }
        let watchdog = Task {
            try await Task.sleep(for: .seconds(60))
            if process.isRunning { process.terminate() }
        }
        defer { watchdog.cancel() }
        let data = try await Task.detached { try stdout.fileHandleForReading.readToEnd() ?? Data() }.value
        if let info = try? JSONDecoder().decode(Video.self, from: data) { return info }
        let reason = String(decoding: await errors.value, as: UTF8.self).split(whereSeparator: \.isNewline)
            .last { $0.hasPrefix("ERROR: ") }?.dropFirst("ERROR: ".count).prefix(160)
        throw Failure(reason.map(String.init) ?? "Couldn't read this video")
    }

    // MARK: - Reading

    /// The words of YouTube's json3 captions, each with the time it is said,
    /// or the time its line appears when that is all there is.
    static func words(in data: Data) -> [Word] {
        struct Captions: Decodable {
            struct Event: Decodable {
                struct Segment: Decodable {
                    let utf8: String?
                    let tOffsetMs: Double?
                }
                let tStartMs: Double?
                let segs: [Segment]?
            }
            let events: [Event]
        }
        guard let captions = try? JSONDecoder().decode(Captions.self, from: data) else { return [] }
        return captions.events.flatMap { event -> [Word] in
            let segments = event.segs ?? []
            // Tags and sounds such as [Music] can span segments, so a line is
            // cleaned whole when it has any.
            let line = segments.compactMap(\.utf8).joined()
            let cleaned = line
                .replacingOccurrences(of: #"<[^>]+>|\[[\p{L} ]+\]|[\u200B\uFEFF]"#, with: " ", options: .regularExpression)
            let start = event.tStartMs ?? 0
            let parts = cleaned == line
                ? segments.map { (start + ($0.tOffsetMs ?? 0), $0.utf8 ?? "") }
                : [(start, cleaned)]
            var words: [Word] = []
            var endsOpen = false
            for (time, text) in parts {
                for (index, piece) in text.split(whereSeparator: \.isWhitespace).enumerated() {
                    // A segment without a leading space goes on with the word before it.
                    if index == 0, endsOpen, text.first?.isWhitespace == false, let last = words.popLast() {
                        words.append(Word(start: last.start, text: last.text + piece))
                    } else {
                        words.append(Word(start: time / 1000, text: String(piece)))
                    }
                }
                if let last = text.last { endsOpen = !last.isWhitespace }
            }
            return words
        }
    }

    /// Paragraphs break where a sentence ends once they are long enough, at a
    /// new speaker (">>"), and at a chapter. Captions without punctuation
    /// break on length alone.
    static func markdown(_ words: [Word], chapters: [Video.Chapter]) -> String {
        guard !words.isEmpty else { return "" }
        let enough = 350, limit = 700
        var headings: [Int: [String]] = [:]
        let sentences = words.indices.filter { $0 == 0 || words[$0 - 1].endsSentence }
        for chapter in chapters {
            // A chapter often starts a moment into a sentence.
            let nearest = sentences.min {
                abs(words[$0].start - chapter.start_time) < abs(words[$1].start - chapter.start_time)
            }
            let index = nearest.flatMap { abs(words[$0].start - chapter.start_time) <= 10 ? $0 : nil }
                ?? words.firstIndex { $0.start >= chapter.start_time }
            let title = chapter.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if let index, !title.isEmpty { headings[index, default: []].append(title) }
        }

        var blocks: [String] = []
        var paragraph = ""
        /// `joinsShort`: a sentence or two left over goes on the paragraph before.
        func flush(joinsShort: Bool = false) {
            // A leading dash or number sign would turn the paragraph into Markdown.
            let text = paragraph.replacingOccurrences(of: #"^[-–>#*+\s]+"#, with: "", options: .regularExpression)
            if joinsShort, text.count < 120, let last = blocks.last, !last.hasPrefix("## ") {
                blocks[blocks.count - 1] = last + (text.isEmpty ? "" : " " + text)
            } else if !text.isEmpty {
                blocks.append(text)
            }
            paragraph = ""
        }
        var startsWithSpeaker = false
        for (index, word) in words.enumerated() {
            if let titles = headings[index] {
                flush(joinsShort: !startsWithSpeaker)
                blocks += titles.map { "## " + $0 }
            }
            var text = word.text
            if text.hasPrefix(">>") {
                flush()
                startsWithSpeaker = true
                text = String(text.drop { $0 == ">" })
                if text.isEmpty { continue }
            }
            paragraph += (paragraph.isEmpty ? "" : " ") + text
            if paragraph.count >= limit || (paragraph.count >= enough && word.endsSentence) {
                flush()
                startsWithSpeaker = false
            }
        }
        flush(joinsShort: !startsWithSpeaker)
        return blocks.joined(separator: "\n\n")
    }
}
