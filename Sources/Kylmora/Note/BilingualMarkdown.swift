import Foundation
import NaturalLanguage

/// An article's Markdown cut into the pieces a translator sees, and put back
/// together with each translated block right under its original.
///
/// Code blocks, tables, bare links and anything without words stay as they
/// are and are never sent. A paragraph is one piece; a list or a quote is one
/// piece per line, so its markers stay where Markdown needs them.
struct BilingualMarkdown: Equatable {
    struct Line: Equatable {
        /// List marker, quote marker and indentation, kept out of translation.
        let prefix: String
        let text: String
        /// Index into `segments`, or nil when the line is left as it is.
        let segment: Int?
    }

    enum Block: Equatable {
        case verbatim(String)
        case heading(prefix: String, text: String, segment: Int)
        case lines([Line])
    }

    let blocks: [Block]
    /// The texts to translate, in order.
    let segments: [String]

    init(_ markdown: String) {
        var blocks: [Block] = []
        var segments: [String] = []
        func segment(_ text: String) -> Int? {
            guard Self.isTranslatable(text) else { return nil }
            segments.append(text)
            return segments.count - 1
        }

        for raw in Self.rawBlocks(markdown) {
            let lines = raw.components(separatedBy: "\n")
            if Self.isFence(lines[0]) || lines.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }) {
                blocks.append(.verbatim(raw))
            } else if lines.count == 1, let match = raw.firstMatch(of: /^(#{1,6} +)(.+)$/) {
                let text = String(match.2)
                if let index = segment(text) {
                    blocks.append(.heading(prefix: String(match.1), text: text, segment: index))
                } else {
                    blocks.append(.verbatim(raw))
                }
            } else {
                let parts = lines.map(Self.split)
                if parts.allSatisfy({ $0.prefix.isEmpty }) {
                    // A plain paragraph, soft line breaks and all, is one piece.
                    let index = segment(raw)
                    blocks.append(index == nil ? .verbatim(raw) : .lines([Line(prefix: "", text: raw, segment: index)]))
                } else {
                    let converted = parts.map { Line(prefix: $0.prefix, text: $0.text, segment: segment($0.text)) }
                    blocks.append(converted.contains { $0.segment != nil } ? .lines(converted) : .verbatim(raw))
                }
            }
        }
        self.blocks = blocks
        self.segments = segments
    }

    /// Whether the article reads as English. Only English is translated:
    /// Vietnamese needs nothing, and other languages are left alone.
    var isEnglish: Bool {
        let sample = segments.map(Self.plainText).joined(separator: "\n")
        guard !sample.isEmpty else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(sample.prefix(4000)))
        return recognizer.dominantLanguage == .english
    }

    /// The article with each translated block below its original. A heading
    /// keeps one line: "## Original / Bản dịch". Pieces whose translation came
    /// back empty or unchanged are not repeated.
    func interleaved(with translations: [String]) -> String {
        func translated(_ index: Int) -> String? {
            guard translations.indices.contains(index) else { return nil }
            let text = translations[index].trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty || text == segments[index].trimmingCharacters(in: .whitespacesAndNewlines) ? nil : text
        }
        var output: [String] = []
        for block in blocks {
            switch block {
            case .verbatim(let text):
                output.append(text)
            case .heading(let prefix, let text, let index):
                let line = Self.oneLine(translated(index) ?? "")
                output.append(prefix + text + (line.isEmpty ? "" : " / " + line))
            case .lines(let lines):
                output.append(lines.map { $0.prefix + $0.text }.joined(separator: "\n"))
                guard lines.contains(where: { $0.segment.flatMap(translated) != nil }) else { continue }
                output.append(lines.compactMap { line in
                    guard !NoteImageMarkdown.isImage(line.text) else { return nil }
                    let text = line.segment.flatMap(translated) ?? line.text
                    // A translation that runs over several lines keeps the
                    // quote marker on each, or the quote ends after its first.
                    let continuation = line.prefix.contains(">")
                        ? line.prefix.replacingOccurrences(of: #"[-*+]\s+|\d+[.)]\s+"#, with: "", options: .regularExpression)
                        : String(repeating: " ", count: line.prefix.count)
                    return line.prefix + text.replacingOccurrences(of: "\n", with: "\n" + continuation)
                }.joined(separator: "\n"))
            }
        }
        return output.joined(separator: "\n\n")
    }

    // MARK: - Parsing

    /// Blocks separated by blank lines, a fenced code block always being one.
    private static func rawBlocks(_ markdown: String) -> [String] {
        var blocks: [String] = []
        var current: [String] = []
        var fence: String?
        func flush() {
            if !current.isEmpty { blocks.append(current.joined(separator: "\n")) }
            current = []
        }
        for line in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if let open = fence {
                current.append(line)
                if line.trimmingCharacters(in: .whitespaces).hasPrefix(open) {
                    fence = nil
                    flush()
                }
            } else if let marker = fenceMarker(line) {
                flush()
                fence = marker
                current.append(line)
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else if NoteImageMarkdown.isImage(line) {
                flush()
                blocks.append(line)
            } else {
                current.append(line)
            }
        }
        flush()
        return blocks
    }

    static func fenceMarker(_ line: String) -> String? {
        guard let match = line.trimmingCharacters(in: .whitespaces).firstMatch(of: /^(`{3,}|~{3,})/) else { return nil }
        return String(match.1)
    }

    private static func isFence(_ line: String) -> Bool { fenceMarker(line) != nil }

    static func split(_ line: String) -> (prefix: String, text: String) {
        guard let match = line.firstMatch(of: /^(\s*(?:>\s?)*(?:[-*+]\s+|\d+[.)]\s+)?)(.*)$/) else { return ("", line) }
        return (String(match.1), String(match.2))
    }

    /// Words worth sending: not a bare URL, a lone link or image, or symbols.
    static func isTranslatable(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.wholeMatch(of: /<?https?:\/\/\S+>?/) != nil { return false }
        if NoteImageMarkdown.isImage(trimmed) { return false }
        if trimmed.wholeMatch(of: /!?\[[^\]]*\]\([^)]*\)/) != nil { return false }
        let letters = plainText(trimmed).unicodeScalars.filter(CharacterSet.letters.contains)
        return letters.count >= 2
    }

    /// The words alone: link targets, inline code and emphasis marks removed.
    static func plainText(_ markdown: String) -> String {
        markdown
            .replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"`[^`]*`"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[*_\\]"#, with: "", options: .regularExpression)
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
