import Foundation

/// The part every Add to Note translator shares: the article's pieces go out
/// in chunks, and come back matched by number.
///
/// Each piece carries its number, so a piece the model splits or skips is
/// seen for what it is. Matching by position alone lost the whole article
/// whenever one reply had a piece too many.
struct PieceTranslation: Sendable {
    /// Names the service in the log.
    let name: String
    /// Source characters per request. Vietnamese comes back at roughly two
    /// to three times the tokens, which keeps a reply far under its limit.
    var chunkCharacters = 6000
    var parallelRequests = 4

    static let systemPrompt = """
    You translate English web articles into natural, fluent Vietnamese for a Vietnamese reader.
    You receive a JSON array of Markdown fragments from one article, in order, each with an "id" and its \
    "text". Return one entry per fragment in the "translations" array, with the same "id" and the Vietnamese \
    "text". Never split a fragment into several entries, merge fragments or skip one, even when a fragment \
    has several lines.
    Keep all Markdown syntax exactly: emphasis marks, inline code in backticks, and links. In a link \
    [text](url), translate only the text and copy the url unchanged. Never translate code, URLs, file \
    paths, or product and person names. Keep line breaks inside a fragment. Do not add notes or explanations.
    """

    static let schema = #"{"type":"object","properties":{"translations":{"type":"array","items":{"type":"object","properties":{"id":{"type":"integer"},"text":{"type":"string"}},"required":["id","text"],"additionalProperties":false}}},"required":["translations"],"additionalProperties":false}"#

    /// The translations in order. A piece that could not be translated comes
    /// back empty; only when nothing works does the whole article fail.
    ///
    /// `send` delivers one chunk and returns the raw reply; `read` finds the
    /// `{"translations": …}` object in it.
    func translate(
        _ texts: [String],
        send: @escaping @Sendable (Data) async throws -> Data,
        read: @escaping @Sendable (Data) throws -> [String: Any]
    ) async throws -> [String] {
        let chunks = Self.chunks(texts.indices, sizes: texts.map(\.count), limit: chunkCharacters)
        var results = Array(repeating: "", count: texts.count)
        for start in stride(from: 0, to: chunks.count, by: parallelRequests) {
            let wave = chunks[start..<min(start + parallelRequests, chunks.count)]
            var failure: Error?
            var succeeded = false
            await withTaskGroup(of: Result<[Int: String], Error>.self) { group in
                for range in wave {
                    group.addTask {
                        do {
                            return .success(try await translateChunk(texts, range, send: send, read: read))
                        } catch {
                            return .failure(error)
                        }
                    }
                }
                for await result in group {
                    switch result {
                    case .success(let translated):
                        succeeded = true
                        for (index, text) in translated { results[index] = text }
                    case .failure(let error):
                        failure = error
                    }
                }
            }
            // Signed out, offline or out of quota: the rest would fail too.
            if !succeeded, let failure {
                if start == 0 { throw failure }
                break
            }
        }
        return results
    }

    /// Runs one chunk, then once more for whatever the first reply left out.
    private func translateChunk(
        _ texts: [String], _ range: Range<Int>,
        send: @Sendable (Data) async throws -> Data,
        read: @Sendable (Data) throws -> [String: Any]
    ) async throws -> [Int: String] {
        var found: [Int: String] = [:]
        var lastError: Error?
        for attempt in 1...2 {
            let wanted = range.filter { found[$0] == nil }
            guard !wanted.isEmpty else { break }
            var output = Data()
            do {
                output = try await send(try Self.input(texts, wanted))
                let reply = try Self.pieces(in: try read(output), ids: Set(wanted))
                found.merge(reply) { old, _ in old }
                lastError = nil
                if reply.count < wanted.count { throw NoteTranslationError.badResponse }
            } catch {
                lastError = error
                let missing = range.filter { found[$0] == nil }
                NoteTranslationLog.record("\(name) attempt \(attempt) failed", details: [
                    ("error", NoteTranslationLog.describe(error)),
                    ("pieces", "\(range.lowerBound)-\(range.upperBound - 1), missing \(missing.map(String.init).joined(separator: ", "))"),
                    ("reply", String(decoding: output, as: UTF8.self))
                ])
                if (error as? NoteTranslationError)?.isWorthRetrying == false { break }
            }
        }
        if found.isEmpty, let lastError { throw lastError }
        return found
    }

    /// Consecutive ranges whose texts add up to at most `limit` characters.
    static func chunks(_ indices: Range<Int>, sizes: [Int], limit: Int) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = indices.lowerBound
        var total = 0
        for index in indices {
            if index > start, total + sizes[index] > limit {
                ranges.append(start..<index)
                start = index
                total = 0
            }
            total += sizes[index]
        }
        if start < indices.upperBound { ranges.append(start..<indices.upperBound) }
        return ranges
    }

    static func input(_ texts: [String], _ ids: [Int]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ids.map { ["id": $0, "text": texts[$0]] as [String: Any] })
    }

    /// The translated pieces by number. Numbers that were not asked for are
    /// dropped, and so is a number given twice: the piece was split, and
    /// half of it would read as the whole.
    static func pieces(in reply: [String: Any], ids: Set<Int>) throws -> [Int: String] {
        guard let entries = reply["translations"] as? [[String: Any]] else { throw NoteTranslationError.badResponse }
        var byID: [Int: [String]] = [:]
        for entry in entries {
            guard let id = entry["id"] as? Int, ids.contains(id), let text = entry["text"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            byID[id, default: []].append(text)
        }
        return byID.compactMapValues { $0.count == 1 ? $0[0] : nil }
    }

    /// The JSON object in a model's text, whatever it wrote around it.
    static func object(in text: String) throws -> [String: Any] {
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close,
              let object = try? JSONSerialization.jsonObject(with: Data(text[open...close].utf8)) as? [String: Any]
        else { throw NoteTranslationError.badResponse }
        return object
    }
}
