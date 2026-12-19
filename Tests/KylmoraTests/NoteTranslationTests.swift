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
        let ranges = PieceTranslation.chunks(0..<5, sizes: [3000, 3000, 100, 7000, 10], limit: 6000)
        #expect(ranges == [0..<2, 2..<3, 3..<4, 4..<5])
    }

    @Test("The request names the model, the API version and a JSON reply")
    func request() throws {
        let translator = ClaudeTranslator(apiKey: "test-key", model: NoteTranslator.claudeHaiku.claudeModel!)
        let request = try translator.request(for: PieceTranslation.input(["One", "Two"], [0, 1]))
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == ClaudeTranslator.apiVersion)
        let body = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        #expect(body["model"] as? String == "claude-haiku-5-5")
        let messages = try #require(body["messages"] as? [[String: Any]])
        let content = try #require(messages.first?["content"] as? String)
        let sent = try #require(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [[String: Any]])
        #expect(sent.map { $0["text"] as? String } == ["One", "Two"])
        let config = try #require(body["output_config"] as? [String: Any])
        #expect((config["format"] as? [String: Any])?["type"] as? String == "json_schema")
    }

    @Test("Replies are read, and refusals, cut-offs and errors are reported")
    func replies() throws {
        func reply(_ object: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
        let ok = try reply([
            "stop_reason": "end_turn",
            "content": [["type": "text", "text": #"{"translations":[{"id":0,"text":"Một"}]}"#]]
        ])
        #expect(try PieceTranslation.pieces(in: ClaudeTranslator.reply(from: ok), ids: [0, 1]) == [0: "Một"])
        #expect(throws: NoteTranslationError.refused) {
            try ClaudeTranslator.reply(from: reply(["stop_reason": "refusal", "content": []]))
        }
        #expect(throws: NoteTranslationError.truncated) {
            try ClaudeTranslator.reply(from: reply(["stop_reason": "max_tokens", "content": []]))
        }
        let rejected = try reply(["type": "error", "error": ["type": "authentication_error", "message": "invalid x-api-key"]])
        #expect(ClaudeTranslator.failure(from: rejected, status: 401) == .api(status: 401, message: "invalid x-api-key"))
        let vaaya = try reply(["choices": [["finish_reason": "stop", "message": [
            "content": "Here you go: {\"translations\":[{\"id\":0,\"text\":\"Một\"}]}"
        ]]]])
        #expect(try PieceTranslation.pieces(in: VaayaTranslator.reply(from: vaaya), ids: [0]) == [0: "Một"])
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
        #expect(try PieceTranslation.pieces(in: ClaudeCodeTranslator.reply(from: structured), ids: [0, 1, 2]) == [0: "Một"])
        let text = try reply(["is_error": false, "result": #"{"translations":[{"id":0,"text":"Một"}]}"#])
        #expect(try PieceTranslation.pieces(in: ClaudeCodeTranslator.reply(from: text), ids: [0]) == [0: "Một"])
        #expect(throws: NoteTranslationError.claudeCode("Not logged in")) {
            try ClaudeCodeTranslator.reply(from: reply(["is_error": true, "result": "Not logged in"]))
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
            try await PieceTranslation(name: "Test").translate(["a", "b", "c"], send: { input in
                let ids = Self.pieces(input)
                return try Self.reply(ids.count == 3 ? [0, 2] : ids)
            }, read: { try ClaudeCodeTranslator.reply(from: $0) })
        }
        #expect(result == ["vi 0", "vi 1", "vi 2"])
        #expect(try String(contentsOf: log.file, encoding: .utf8).contains("missing 1"))
    }

    @Test("One failing chunk leaves only its own pieces in English; all failing is an error")
    func partialFailure() async throws {
        let log = temporaryLog()
        defer { try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent()) }
        try await NoteTranslationLog.$current.withValue(log) {
            let translator = PieceTranslation(name: "Test", chunkCharacters: 1)
            let result = try await translator.translate(["a", "b", "c"], send: { input in
                let ids = Self.pieces(input)
                if ids == [1] { throw NoteTranslationError.timedOut }
                return try Self.reply(ids)
            }, read: { try ClaudeCodeTranslator.reply(from: $0) })
            #expect(result == ["vi 0", "", "vi 2"])
            await #expect(throws: NoteTranslationError.claudeCode("Not logged in")) {
                try await translator.translate(["a", "b"], send: { _ in throw NoteTranslationError.claudeCode("Not logged in") },
                                               read: { _ in [:] })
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
    @MainActor
    func live() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["KIT_LIVE_ARTICLE"])
        // The first choice fails, so the real Claude Code has to take over.
        let quota = NoteTranslationError.api(status: 429, message: "Out of quota")
        let article = NoteArticle(title: "T", markdown: try String(contentsOfFile: path, encoding: .utf8))
        let (result, outcome) = await NoteTranslationLog.$current.withValue(temporaryLog()) {
            await NoteArticleTranslation.translate(article, translator: .vaaya, isSetUp: { $0 == .claudePlan }, run: {
                if $0 == .vaaya { throw quota }
                return try await NoteArticleTranslation.run($0, $1)
            })
        }
        #expect(outcome == .translated(by: "Claude", note: quota.localizedDescription))
        #expect(result.markdown.count > article.markdown.count * 3 / 2)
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
            await NoteArticleTranslation.translate(article, translator: .claudeHaiku, isSetUp: { _ in false })
        }
        #expect(outcome == .failed("No Claude API key"))
        #expect(result.markdown == article.markdown)
        #expect(try String(contentsOf: log.file, encoding: .utf8).contains("No Claude API key"))
    }

    @Test("The chosen translator goes first, then the others that are set up")
    func order() {
        #expect(NoteTranslator.claudePlan.order { _ in true } == [.claudePlan, .claudeHaiku, .vaaya])
        #expect(NoteTranslator.vaaya.order { _ in true } == [.vaaya, .claudePlan, .claudeHaiku])
        #expect(NoteTranslator.claudeSonnet.order { _ in true } == [.claudeSonnet, .claudePlan, .vaaya])
        #expect(NoteTranslator.claudePlan.order { $0 == .vaaya } == [.claudePlan, .vaaya])
        #expect(NoteTranslator.off.order { _ in true }.isEmpty)
    }

    @Test("Out of quota, the next translator takes over, and only for what is missing")
    @MainActor
    func switches() async {
        let log = temporaryLog()
        defer { try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent()) }
        let article = NoteArticle(title: "T", markdown: "This is the first English paragraph.\n\nThis is the second English paragraph.")
        func translate(_ claude: @escaping () throws -> [String]) async -> (NoteArticle, NoteArticleTranslation.Outcome, [[String]], [NoteTranslator]) {
            var asked: [[String]] = []
            var switched: [NoteTranslator] = []
            let (result, outcome) = await NoteTranslationLog.$current.withValue(log) {
                await NoteArticleTranslation.translate(article, translator: .claudePlan, isSetUp: { $0 == .vaaya }, run: { who, texts in
                    if who == .claudePlan { return try claude() }
                    asked.append(texts)
                    return texts.map { "vi " + $0 }
                }, onSwitch: { switched.append($0) })
            }
            return (result, outcome, asked, switched)
        }
        let quota = NoteTranslationError.claudeCode("usage limit reached")
        let failed = await translate { throw quota }
        #expect(failed.1 == .translated(by: "vaaya", note: quota.localizedDescription))
        #expect(failed.2 == [["This is the first English paragraph.", "This is the second English paragraph."]])
        #expect(failed.3 == [.vaaya])

        let partial = await translate { ["Đoạn một.", ""] }
        #expect(partial.1 == .translated(by: "Claude and vaaya", note: nil))
        #expect(partial.2 == [["This is the second English paragraph."]])
        #expect(partial.0.markdown.contains("Đoạn một.") && partial.0.markdown.contains("vi This is the second"))

        let complete = await translate { ["Đoạn một.", "Đoạn hai."] }
        #expect(complete.1 == .translated(by: "Claude", note: nil))
        #expect(complete.3.isEmpty)
    }

    @Test("A spent quota or refused key is not asked again")
    func noRetryOnQuota() {
        #expect(!NoteTranslationError.api(status: 429, message: "").isWorthRetrying)
        #expect(!NoteTranslationError.timedOut.isWorthRetrying)
        #expect(NoteTranslationError.badResponse.isWorthRetrying)
    }

    @Test("Note is asked to open the translated file through its inbox")
    func opensInNote() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kit-inbox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try NoteFileOpener(inboxDirectory: folder).request(URL(fileURLWithPath: "/tmp/Bài viết.md"))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(files.map(\.pathExtension) == ["open"])
        let request = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: files[0])) as? [String: Any])
        #expect(request["version"] as? Int == 1)
        #expect(request["path"] as? String == "/tmp/Bài viết.md")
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
