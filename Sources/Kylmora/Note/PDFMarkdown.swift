import PDFKit

enum PDFMarkdown {
    enum ReadError: Error, Equatable {
        case unreadable
        case locked
    }

    static func article(from data: Data, sourceURL: URL, password: String? = nil) throws -> NoteArticle? {
        guard let document = PDFDocument(data: data) else {
            throw ReadError.unreadable
        }
        guard !document.isLocked || document.unlock(withPassword: password ?? "") else {
            throw ReadError.locked
        }

        // A compact pair with a zero-padded numerator may be a cover date.
        let pageNumber = /(?i:page)\s+\d+|\d+(?:\s+\/\s*|\/\s+)\d+|[1-9]\d*\/\d+|-\s*\d+\s*-/
        let outline = document.outlineRoot.flatMap { root in
            root.numberOfChildren == 0 ? nil : outlineHeadings(under: root, in: document)
        }
        let pages = (0..<document.pageCount).map { index in
            document.page(at: index).map { lines(on: $0, pageNumber: pageNumber, bookmarks: outline?[index]) } ?? []
        }
        let widerMarginNumbers = alignedPageNumbers(in: pages)
        let edges = pages.map { pages.count >= 3 ? runningLineIndices(on: $0) : [] }
        var pageCounts: [String: Int] = [:]
        for (page, indices) in zip(pages, edges) {
            for key in Set(indices.map { runningKey(page[$0].text) }) {
                pageCounts[key, default: 0] += 1
            }
        }

        let style = VisualStyle()
        var blocks: [String] = []
        var block: [String] = []
        var isList = false
        var firstLine: String?
        var firstHeading: String?

        func flush() {
            if !block.isEmpty { blocks.append(block.joined(separator: "\n")) }
            block.removeAll(keepingCapacity: true)
            isList = false
        }

        for (pageIndex, page) in pages.enumerated() {
            let indices = edges[pageIndex]
            let bookmarkLevels = outline?[pageIndex].map { headingLevels(in: page, for: $0) } ?? [:]
            let cleaned = page.indices.compactMap { index -> (line: Line, level: Int?)? in
                let line = page[index]
                let level = bookmarkLevels[index]
                if level == nil {
                    if widerMarginNumbers[pageIndex].contains(index) { return nil }
                    if indices.contains(index),
                       let count = pageCounts[runningKey(line.text)], count * 2 >= pages.count {
                        return nil
                    }
                }
                return (line, level)
            }
            guard let first = cleaned.firstIndex(where: { !$0.line.text.isEmpty }),
                  let last = cleaned.lastIndex(where: { !$0.line.text.isEmpty }) else { continue }
            if firstLine == nil { firstLine = cleaned[first].line.text }

            for index in first...last {
                let (line, bookmarkLevel) = cleaned[index]
                guard !line.text.isEmpty else { flush(); continue }
                let startsParagraph = index == first || paragraphBreak(from: cleaned[index - 1].line, to: line)
                let item = style.listItem(line.text)
                var headingLevel = bookmarkLevel
                if outline == nil, startsParagraph,
                   index == last || paragraphBreak(from: line, to: cleaned[index + 1].line),
                   style.isHeading(at: index, in: cleaned, listItem: item) {
                    headingLevel = 2
                }
                if let headingLevel {
                    flush()
                    blocks.append(String(repeating: "#", count: headingLevel) + " " + line.text)
                    if firstHeading == nil { firstHeading = line.text }
                    continue
                }

                // A sentence can carry over a page even after its running matter is gone.
                let continuesAcrossPage = index == first && line.text.first?.isLowercase == true
                    && block.last?.last.map { !".!?…".contains($0) } == true
                if startsParagraph && !continuesAcrossPage { flush() }
                if let item {
                    if !isList { flush() }
                    block.append(item)
                    isList = true
                } else if var previous = block.popLast() {
                    let joinsHyphen = previous.last == "-" && previous.dropLast().last?.isLetter == true
                        && line.text.first?.isLowercase == true
                    if joinsHyphen { previous.removeLast() }
                    else { previous.append(" ") }
                    previous.append(line.text)
                    block.append(previous)
                } else {
                    block.append(line.text)
                }
            }
        }
        flush()
        guard !blocks.isEmpty else { return nil }
        let metadata = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        // A cover page usually opens with the title, so a short opening
        // paragraph beats a later heading such as a table of contents.
        let opening = blocks.first.flatMap { block -> String? in
            let withoutHashes = block.drop(while: { $0 == "#" })
            let hashCount = block.distance(from: block.startIndex, to: withoutHashes.startIndex)
            let text = (2...4).contains(hashCount) && withoutHashes.first == " " ? withoutHashes.dropFirst() : block[...]
            return text.count <= 120 && !text.hasPrefix("- ") && !text.hasSuffix(".") ? String(text) : nil
        }
        let firstShortLine = firstLine.flatMap { $0.count <= 120 ? $0 : nil }
        let title = [meaningfulTitle(metadata), opening, firstHeading, firstShortLine]
            .compactMap { $0 }
            .first { !$0.lowercased().hasPrefix("http") && !$0.lowercased().hasPrefix("www.") }
            ?? filename(for: sourceURL)
        return NoteArticle(title: title, markdown: blocks.joined(separator: "\n\n") + "\n")
    }

    private struct Line {
        let text: String
        let bounds: CGRect
        let isInMargin: Bool
        let widerMarginPosition: CGFloat?
    }

    private static func lines(on page: PDFPage, pageNumber: Regex<Substring>, bookmarks: [String: Bookmark]?) -> [Line] {
        guard let text = page.string else { return [] }
        let cropBox = page.bounds(for: .cropBox)
        let isSideways = page.rotation == 90 || page.rotation == 270
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return Line(text: "", bounds: .zero, isInMargin: false, widerMarginPosition: nil) }
            // PDFKit often emits only one newline across a visible paragraph gap.
            let range = NSRange(rawLine.startIndex..<rawLine.endIndex, in: text)
            let bounds = page.selection(for: range)?.bounds(for: page) ?? .zero
            let origin = isSideways ? cropBox.minX : cropBox.minY
            let height = isSideways ? cropBox.width : cropBox.height
            let position = ((isSideways ? bounds.midX : bounds.midY) - origin) / height
            let distance = min(position, 1 - position)
            let isInMargin = !bounds.isEmpty && (0...0.08).contains(distance)
            if isInMargin, line.allSatisfy(\.isWholeNumber) || line.wholeMatch(of: pageNumber) != nil,
               bookmarks?[outlineLabel(line).lowercased()] == nil {
                return nil
            }
            let halfLine = (isSideways ? bounds.width : bounds.height) / (2 * height)
            let nearMargin = !bounds.isEmpty && distance > 0.08 && distance - halfLine <= 0.10
            return Line(text: line, bounds: bounds, isInMargin: isInMargin, widerMarginPosition: nearMargin ? position : nil)
        }
    }

    private static func alignedPageNumbers(in pages: [[Line]]) -> [Set<Int>] {
        var indices = Array(repeating: Set<Int>(), count: pages.count)
        guard pages.count >= 3 else { return indices }
        let candidates = pages.map { page in
            page.indices.compactMap { index -> (index: Int, number: Int, position: CGFloat)? in
                let line = page[index]
                guard let position = line.widerMarginPosition, line.text.allSatisfy(\.isWholeNumber),
                      let number = Int(line.text), (1..<Int.max).contains(number) else { return nil }
                return (index, number, position)
            }
        }
        // Some PDFs inset the folio. Require three consecutive numbers at the same edge position.
        for page in 1..<(pages.count - 1) {
            for (index, number, position) in candidates[page] {
                guard let previous = candidates[page - 1].first(where: {
                    $0.number == number - 1 && abs($0.position - position) <= 0.005
                }), let next = candidates[page + 1].first(where: {
                    $0.number == number + 1 && abs($0.position - position) <= 0.005
                }) else { continue }
                indices[page - 1].insert(previous.index)
                indices[page].insert(index)
                indices[page + 1].insert(next.index)
            }
        }
        return indices
    }

    private static func paragraphBreak(from previous: Line, to next: Line) -> Bool {
        if previous.text.isEmpty || next.text.isEmpty { return true }
        guard !previous.bounds.isEmpty, !next.bounds.isEmpty else { return false }
        let height = max(previous.bounds.height, next.bounds.height)
        return abs(previous.bounds.midY - next.bounds.midY) > height * 1.7
    }

    private static func runningLineIndices(on page: [Line]) -> Set<Int> {
        let content = page.indices.filter { !page[$0].text.isEmpty }
        guard let first = content.first, let last = content.last, first != last else { return [] }
        let breaks = zip(content, content.dropFirst()).compactMap { previous, next in
            next > previous + 1 || paragraphBreak(from: page[previous], to: page[next]) ? next : nil
        }
        // Include multiline running matter when gaps separate both edge blocks from the body.
        guard breaks.count >= 2, let top = breaks.first, let bottom = breaks.last else {
            return Set([first, last].filter { page[$0].isInMargin })
        }
        return Set(content.filter { page[$0].isInMargin && ($0 < top || $0 >= bottom) })
    }

    private static func runningKey(_ text: String) -> String {
        text.filter { !$0.isWholeNumber }.trimmingCharacters(in: .whitespaces)
    }

    private struct Bookmark {
        let label: String
        let level: Int
    }

    private static func outlineHeadings(under root: PDFOutline, in document: PDFDocument) -> [Int: [String: Bookmark]] {
        var headings: [Int: [String: Bookmark]] = [:]
        func visitChildren(of parent: PDFOutline, level: Int) {
            for index in 0..<parent.numberOfChildren {
                guard let child = parent.child(at: index) else { continue }
                if let rawLabel = child.label, let page = child.destination?.page {
                    let label = outlineLabel(rawLabel)
                    let key = label.lowercased()
                    let pageIndex = document.index(for: page)
                    if !key.isEmpty, pageIndex < document.pageCount, headings[pageIndex]?[key] == nil {
                        headings[pageIndex, default: [:]][key] = Bookmark(label: label, level: level)
                    }
                }
                visitChildren(of: child, level: min(level + 1, 4))
            }
        }
        visitChildren(of: root, level: 2)
        return headings
    }

    private static func outlineLabel(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func headingLevels(in page: [Line], for bookmarks: [String: Bookmark]) -> [Int: Int] {
        var matches: [String: (index: Int, level: Int, exactCase: Bool)] = [:]
        for (index, line) in page.enumerated() {
            let label = outlineLabel(line.text)
            let key = label.lowercased()
            guard let bookmark = bookmarks[key] else { continue }
            let exactCase = label == bookmark.label
            if let match = matches[key], match.exactCase || !exactCase { continue }
            matches[key] = (index, bookmark.level, exactCase)
        }
        return Dictionary(uniqueKeysWithValues: matches.values.map { ($0.index, $0.level) })
    }

    private struct VisualStyle {
        private let listPattern = /^(•|(?:[-–*]|[0-9]+\.|[A-Za-z]\))\s+)\s*(\S.*)$/
        private let headingPattern = /^[0-9]+\.(?:[0-9]+(?:\.[0-9]+)*\.?)?\s+\p{Lu}/

        func listItem(_ text: String) -> String? {
            guard let match = text.wholeMatch(of: listPattern) else { return nil }
            let marker = match.1.first?.isNumber == true ? match.1.trimmingCharacters(in: .whitespaces) : "-"
            return "\(marker) \(match.2)"
        }

        func isHeading(at index: Int, in lines: [(line: Line, level: Int?)], listItem item: String?) -> Bool {
            let text = lines[index].line.text
            guard text.count <= 80, !text.hasSuffix(".") else { return false }
            if text.firstMatch(of: headingPattern) != nil {
                guard item != nil else { return true }
                let previous = lines[..<index].last { !$0.line.text.isEmpty }
                let next = lines[(index + 1)...].first { !$0.line.text.isEmpty }
                return ![previous, next].contains { $0.flatMap { listItem($0.line.text) } != nil }
            }
            return item == nil && text.first?.isUppercase == true && text == text.uppercased()
        }
    }

    private static func meaningfulTitle(_ metadata: String?) -> String? {
        guard let title = metadata?.split(whereSeparator: \.isWhitespace).joined(separator: " "), !title.isEmpty else {
            return nil
        }
        let lower = title.lowercased()
        guard lower.wholeMatch(of: /untitled(?: document)?|microsoft word\s*[-–—].*|.*\.(?:docx?|pdf|rtf|txt|odt|tex|pages|pptx?|xlsx?|indd|html?)/) == nil else {
            return nil
        }
        return title
    }

    private static func filename(for url: URL) -> String {
        let file = url.pathExtension.lowercased() == "pdf" ? url.deletingPathExtension() : url
        let name = file.lastPathComponent
        return name.isEmpty || name == "/" ? "Untitled" : name
    }
}
