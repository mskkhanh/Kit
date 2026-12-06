import Foundation

struct NoteFileMarkdown {
    let source: String
    let quotes: String
    let article: String

    init?(_ markdown: String) {
        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count >= 3 else { return nil }
        let headings = lines[0].hasPrefix("> ") ? 1..<(lines.count - 2) : 0..<1
        if let heading = headings.first(where: { index in
            lines[index].hasPrefix("# ") && lines[index + 1].isEmpty && lines[index + 2].hasPrefix("[link](")
        }), let source = Self.linkDestination(lines[heading + 2]) {
            self.source = source
            let start = lines[heading].startIndex
            quotes = String(markdown[..<start])
            article = String(markdown[start...])
        } else {
            guard lines[0].hasPrefix("# "), lines[1].isEmpty,
                  let url = URL(string: String(lines[2])), url.host() != nil else { return nil }
            source = url.absoluteString
            // The old layout put the date on line four and started the body on line six.
            let bodyStart = min(5, lines.count)
            let marker = lines.indices.last { index in
                index >= bodyStart && lines[index] == "## Quotes" && lines[index - 1].isEmpty
            }
            let legacyQuotes = marker.flatMap { Self.legacyQuotes(in: markdown, lines: lines[($0 + 1)...]) }
            let bodyEnd = legacyQuotes == nil ? lines.count : marker ?? lines.count
            let body = bodyStart < bodyEnd
                ? String(markdown[lines[bodyStart].startIndex..<lines[bodyEnd - 1].endIndex])
                : ""
            quotes = legacyQuotes ?? ""
            article = Self.article(title: String(lines[0].dropFirst(2)), url: url, body: body)
        }
    }

    static func article(title: String, url: URL, body: String = "") -> String {
        let title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let heading = title.isEmpty ? url.host() ?? "Untitled" : title
        let source = url.absoluteString.replacingOccurrences(of: "(", with: "\\(")
            .replacingOccurrences(of: ")", with: "\\)")
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return "# \(heading)\n\n[link](\(source))\n" + (body.isEmpty ? "" : "\n\(body)\n")
    }

    private static func linkDestination(_ line: Substring) -> String? {
        guard line.hasSuffix(")") else { return nil }
        return String(line.dropFirst("[link](".count).dropLast())
            .replacingOccurrences(of: "\\(", with: "(")
            .replacingOccurrences(of: "\\)", with: ")")
    }

    private static func legacyQuotes(in markdown: String, lines: ArraySlice<Substring>) -> String? {
        var blocks: [String] = []
        var remaining = lines.drop(while: \.isEmpty)
        while let first = remaining.first {
            let block = remaining.prefix(while: { !$0.isEmpty })
            let quoteLines = block.prefix(while: { $0.hasPrefix("> ") })
            guard !quoteLines.isEmpty, block.count - quoteLines.count <= 1, let last = block.last else { return nil }
            let separator = markdown[last.endIndex...].prefix(while: \.isNewline)
            blocks.append(String(markdown[first.startIndex..<last.endIndex])
                + separator.prefix(2) + String(repeating: "\n", count: max(0, 2 - separator.count)))
            remaining = remaining.dropFirst(block.count).drop(while: \.isEmpty)
        }
        return blocks.isEmpty ? nil : blocks.reversed().joined()
    }
}
