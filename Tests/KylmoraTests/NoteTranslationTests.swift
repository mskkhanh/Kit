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
        NoteTranslator.set(.apple, defaults)
        #expect(NoteTranslator.current(defaults) == .apple)
    }

    @Test("Claude Code replies are read from structured output, and errors are reported")
    func claudeCodeReplies() throws {
        func reply(_ object: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
        let structured = try reply(["is_error": false, "structured_output": ["translations": ["Một", "Hai"]]])
        #expect(try ClaudeCodeTranslator.translations(from: structured, count: 2) == ["Một", "Hai"])
        let text = try reply(["is_error": false, "result": #"{"translations":["Một"]}"#])
        #expect(try ClaudeCodeTranslator.translations(from: text, count: 1) == ["Một"])
        #expect(throws: NoteTranslationError.claudeCode("Not logged in")) {
            try ClaudeCodeTranslator.translations(from: reply(["is_error": true, "result": "Not logged in"]), count: 1)
        }
        #expect(ClaudeCodeTranslator.arguments().contains("--json-schema"))
        #expect(!ClaudeCodeTranslator.arguments().contains("--bare"))
        #expect(ClaudeCodeTranslator.arguments().contains("--strict-mcp-config"))
    }

    @Test("Translation off leaves the article alone")
    @MainActor
    func off() async {
        let article = NoteArticle(title: "T", markdown: "This is an English article about browsers and notes.")
        let (result, outcome) = await NoteArticleTranslation.translate(article, in: nil, translator: .off)
        #expect(outcome == .notNeeded)
        #expect(result.markdown == article.markdown)
    }
}
