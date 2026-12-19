import Foundation
import Testing
@testable import Kylmora

@Suite("Add to Note translation")
struct NoteTranslationTests {
    private let english = """
    ## Why it matters

    The browser saves the main text of the page so you can read it later.
    It keeps soft line breaks.

    - First point about reading
    - Second point with [a link](https://example.com/a)

    > A quoted sentence from the author.

    ```swift
    let code = "never translated"
    ```

    https://example.com/plain

    | a | b |
    | - | - |
    """

    @Test("Code, tables and bare links are kept out of translation")
    func segments() {
        let plan = BilingualMarkdown(english)
        #expect(plan.segments == [
            "Why it matters",
            "The browser saves the main text of the page so you can read it later.\nIt keeps soft line breaks.",
            "First point about reading",
            "Second point with [a link](https://example.com/a)",
            "A quoted sentence from the author."
        ])
        #expect(plan.isEnglish)
    }

    @Test("Each translated block sits right under its original")
    func interleaves() {
        let plan = BilingualMarkdown(english)
        let output = plan.interleaved(with: [
            "Vì sao quan trọng",
            "Trình duyệt lưu phần chính của trang.\nNó giữ ngắt dòng.",
            "Ý thứ nhất",
            "Ý thứ hai với [một liên kết](https://example.com/a)",
            "Một câu trích của tác giả."
        ])
        #expect(output == """
        ## Why it matters / Vì sao quan trọng

        The browser saves the main text of the page so you can read it later.
        It keeps soft line breaks.

        Trình duyệt lưu phần chính của trang.
        Nó giữ ngắt dòng.

        - First point about reading
        - Second point with [a link](https://example.com/a)

        - Ý thứ nhất
        - Ý thứ hai với [một liên kết](https://example.com/a)

        > A quoted sentence from the author.

        > Một câu trích của tác giả.

        ```swift
        let code = "never translated"
        ```

        https://example.com/plain

        | a | b |
        | - | - |
        """)
    }

    @Test("Untranslated pieces are not repeated")
    func skipsUnchanged() {
        let plan = BilingualMarkdown("Hello there, this is English text.")
        #expect(plan.interleaved(with: ["Hello there, this is English text."]) == "Hello there, this is English text.")
        #expect(plan.interleaved(with: []) == "Hello there, this is English text.")
    }

    @Test("Vietnamese articles are not translated")
    func detectsVietnamese() {
        let plan = BilingualMarkdown("Trình duyệt lưu phần nội dung chính của trang để bạn đọc lại sau. Đây là một bài viết tiếng Việt.")
        #expect(!plan.isEnglish)
    }

    @Test("Long articles are split into requests under the size limit")
    func chunks() {
        let ranges = ClaudeTranslator.chunks(0..<5, sizes: [3000, 3000, 100, 7000, 10], limit: 6000)
        #expect(ranges == [0..<2, 2..<3, 3..<4, 4..<5])
    }

    @Test("The request names the model, the API version and a JSON reply")
    func request() throws {
        let translator = ClaudeTranslator(apiKey: "test-key", model: NoteTranslator.claudeHaiku.claudeModel!)
        let request = try translator.request(for: ["One", "Two"])
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == ClaudeTranslator.apiVersion)
        let body = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        #expect(body["model"] as? String == "claude-haiku-5-5")
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.first?["content"] as? String == #"["One","Two"]"#)
        let config = try #require(body["output_config"] as? [String: Any])
        #expect((config["format"] as? [String: Any])?["type"] as? String == "json_schema")
    }

    @Test("Replies are read, and refusals, cut-offs and errors are reported")
    func replies() throws {
        func reply(_ object: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
        let ok = try reply([
            "stop_reason": "end_turn",
            "content": [["type": "text", "text": #"{"translations":["Một","Hai"]}"#]]
        ])
        #expect(try ClaudeTranslator.translations(from: ok, status: 200, count: 2) == ["Một", "Hai"])
        #expect(throws: NoteTranslationError.badResponse) {
            try ClaudeTranslator.translations(from: ok, status: 200, count: 3)
        }
        #expect(throws: NoteTranslationError.refused) {
            try ClaudeTranslator.translations(from: reply(["stop_reason": "refusal", "content": []]), status: 200, count: 1)
        }
        #expect(throws: NoteTranslationError.truncated) {
            try ClaudeTranslator.translations(from: reply(["stop_reason": "max_tokens", "content": []]), status: 200, count: 1)
        }
        #expect(throws: NoteTranslationError.api(status: 401, message: "invalid x-api-key")) {
            try ClaudeTranslator.translations(
                from: reply(["type": "error", "error": ["type": "authentication_error", "message": "invalid x-api-key"]]),
                status: 401, count: 1
            )
        }
    }

    @Test("Claude on the user's plan is the default translator")
    func defaultTranslator() throws {
        let defaults = try #require(UserDefaults(suiteName: "NoteTranslationTests"))
        defaults.removePersistentDomain(forName: "NoteTranslationTests")
        #expect(NoteTranslator.current(defaults) == .claudePlan)
        NoteTranslator.set(.claudeSonnet, defaults)
        #expect(NoteTranslator.current(defaults) == .claudeSonnet)
        // Apple was a choice once; a Mac that still names it gets the default.
        defaults.set("apple", forKey: NoteTranslator.defaultsKey)
        #expect(NoteTranslator.current(defaults) == .claudePlan)
    }

    @Test("Claude Code replies are read from structured output, and errors are reported")
    func claudeCodeReplies() throws {
        func reply(_ object: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
        let structured = try reply(["is_error": false, "structured_output": ["translations": [
            ["id": 0, "text": "Một"], ["id": 1, "text": "Hai"], ["id": 1, "text": "Hai nữa"], ["id": 9, "text": "Thừa"]
        ]]])
        #expect(try ClaudeCodeTranslator.translations(from: structured, ids: [0, 1, 2]) == [0: "Một"])
        let text = try reply(["is_error": false, "result": #"{"translations":[{"id":0,"text":"Một"}]}"#])
        #expect(try ClaudeCodeTranslator.translations(from: text, ids: [0]) == [0: "Một"])
        #expect(throws: NoteTranslationError.claudeCode("Not logged in")) {
            try ClaudeCodeTranslator.translations(from: reply(["is_error": true, "result": "Not logged in"]), ids: [0])
        }
        #expect(ClaudeCodeTranslator.arguments().contains("--json-schema"))
        #expect(!ClaudeCodeTranslator.arguments().contains("--bare"))
        #expect(ClaudeCodeTranslator.arguments().contains("--strict-mcp-config"))
    }

    private static func pieces(_ input: Data) -> [Int] {
        (try? JSONSerialization.jsonObject(with: input) as? [[String: Any]])?.compactMap { $0["id"] as? Int } ?? []
    }

    private static func reply(_ ids: [Int]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["is_error": false, "structured_output": [
            "translations": ids.map { ["id": $0, "text": "vi \($0)"] as [String: Any] }
        ]])
    }

    private func temporaryLog(maxBytes: Int = 1_000_000) -> NoteTranslationLog {
        NoteTranslationLog(
            file: FileManager.default.temporaryDirectory.appendingPathComponent("kit-log-\(UUID().uuidString)/t.log"),
            maxBytes: maxBytes
        )
    }

    @Test("A skipped piece is asked for again, alone, and logged")
    func retriesMissing() async throws {
        let log = temporaryLog()
        defer { try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent()) }
        let result = try await NoteTranslationLog.$current.withValue(log) {
            try await ClaudeCodeTranslator().translate(["a", "b", "c"]) { input in
                let ids = Self.pieces(input)
                return try Self.reply(ids.count == 3 ? [0, 2] : ids)
            }
        }
        #expect(result == ["vi 0", "vi 1", "vi 2"])
        #expect(try String(contentsOf: log.file, encoding: .utf8).contains("missing 1"))
    }

    @Test("One failing chunk leaves only its own pieces in English; all failing is an error")
    func partialFailure() async throws {
        let log = temporaryLog()
        defer { try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent()) }
        try await NoteTranslationLog.$current.withValue(log) {
            let translator = ClaudeCodeTranslator(chunkCharacters: 1)
            let result = try await translator.translate(["a", "b", "c"]) { input in
                let ids = Self.pieces(input)
                if ids == [1] { throw NoteTranslationError.claudeCode("timed out") }
                return try Self.reply(ids)
            }
            #expect(result == ["vi 0", "", "vi 2"])
            await #expect(throws: NoteTranslationError.claudeCode("Not logged in")) {
                try await translator.translate(["a", "b"]) { _ in throw NoteTranslationError.claudeCode("Not logged in") }
            }
        }
    }

    @Test("The log names the article and starts over when it grows too large")
    func logRotates() throws {
        let log = temporaryLog(maxBytes: 50)
        let folder = log.file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        NoteTranslationLog.$article.withValue("Title (https://example.com)") {
            log.append("First failure", details: [("error", "boom")])
        }
        let first = try String(contentsOf: log.file, encoding: .utf8)
        #expect(first.contains("article: Title (https://example.com)") && first.contains("error: boom"))
        log.append("Second failure")
        #expect(try !String(contentsOf: log.file, encoding: .utf8).contains("First failure"))
        #expect(try String(contentsOf: folder.appendingPathComponent("t.old.log"), encoding: .utf8) == first)
    }

    /// Runs the real Claude Code on a saved article: KIT_LIVE_ARTICLE=path.
    @Test("Live article", .enabled(if: ProcessInfo.processInfo.environment["KIT_LIVE_ARTICLE"] != nil))
    func live() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["KIT_LIVE_ARTICLE"])
        let plan = BilingualMarkdown(try String(contentsOfFile: path, encoding: .utf8))
        let result = try await ClaudeCodeTranslator().translate(plan.segments)
        #expect(result.count == plan.segments.count)
        #expect(result.filter(\.isEmpty).isEmpty)
    }

    @Test("A failed translation keeps the English article and is logged")
    @MainActor
    func failureKeepsEnglish() async throws {
        ClaudeAPIKeyStore.testOverride = .some(nil)
        defer { ClaudeAPIKeyStore.testOverride = nil }
        let log = temporaryLog()
        defer { try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent()) }
        let article = NoteArticle(title: "T", markdown: "This is an English article about browsers and notes.")
        let (result, outcome) = await NoteTranslationLog.$current.withValue(log) {
            await NoteArticleTranslation.translate(article, translator: .claudeHaiku)
        }
        #expect(outcome == .failed("No Claude API key"))
        #expect(result.markdown == article.markdown)
        #expect(try String(contentsOf: log.file, encoding: .utf8).contains("No Claude API key"))
    }

    @Test("Translation off leaves the article alone")
    @MainActor
    func off() async {
        let article = NoteArticle(title: "T", markdown: "This is an English article about browsers and notes.")
        let (result, outcome) = await NoteArticleTranslation.translate(article, translator: .off)
        #expect(outcome == .notNeeded)
        #expect(result.markdown == article.markdown)
    }
}
