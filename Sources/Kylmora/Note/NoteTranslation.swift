import AppKit
import Foundation
import Security
#if canImport(Translation)
@preconcurrency import Translation
#endif

/// Who translates English articles saved with Add to Note.
enum NoteTranslator: String, CaseIterable, Sendable {
    case claudePlan
    case claudeHaiku
    case claudeSonnet
    case claudeOpus
    case vaaya
    case apple
    case off

    static let defaultsKey = "noteTranslator"
    static let `default`: NoteTranslator = .claudePlan

    static func current(_ defaults: UserDefaults = .standard) -> NoteTranslator {
        defaults.string(forKey: defaultsKey).flatMap(NoteTranslator.init(rawValue:)) ?? .default
    }

    static func set(_ translator: NoteTranslator, _ defaults: UserDefaults = .standard) {
        defaults.set(translator.rawValue, forKey: defaultsKey)
    }

    var title: String {
        switch self {
        case .claudePlan: return "Claude, your plan (via Claude Code)"
        case .claudeHaiku: return "Claude Haiku (fast, cheapest)"
        case .claudeSonnet: return "Claude Sonnet"
        case .claudeOpus: return "Claude Opus (best)"
        case .vaaya: return "vaaya.ai free (test)"
        case .apple: return "Apple, on this Mac (free)"
        case .off: return "Don't translate"
        }
    }

    var claudeModel: String? {
        switch self {
        case .claudeHaiku: return "claude-haiku-5-5"
        case .claudeSonnet: return "claude-sonnet-5-5"
        case .claudeOpus: return "claude-opus-5-5"
        case .claudePlan, .vaaya, .apple, .off: return nil
        }
    }
}

/// An API key kept in the login Keychain and nowhere else.
struct KeychainAPIKey: Sendable {
    let service: String
    let account: String
    let label: String

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func key() -> String? {
        var query = query
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    /// Stores the key, or removes it when `key` is empty.
    @discardableResult
    func setKey(_ key: String) -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(key.utf8)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = label
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// The Claude API key.
@MainActor
enum ClaudeAPIKeyStore {
    static let serviceName = "com.kylmora.browser.claude-api-key"
    static let accountName = "ClaudeAPIKey"
    /// Stands in for the Keychain in tests.
    static var testOverride: String??
    private static let store = KeychainAPIKey(service: serviceName, account: accountName, label: "Kit Claude API key")

    static func key() -> String? {
        if let testOverride { return testOverride }
        return store.key()
    }

    @discardableResult
    static func setKey(_ key: String) -> Bool {
        if testOverride != nil {
            let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
            testOverride = .some(key.isEmpty ? nil : key)
            return true
        }
        return store.setKey(key)
    }
}

/// The vaaya.ai API key. Without one saved, VAAYA_API_KEY from the
/// environment is used, for Kit started from Terminal.
enum VaayaAPIKeyStore {
    static let store = KeychainAPIKey(service: "com.kylmora.browser.vaaya-api-key", account: "VaayaAPIKey", label: "Kit vaaya.ai API key")

    static func key() -> String? {
        if let saved = store.key() { return saved }
        let env = ProcessInfo.processInfo.environment["VAAYA_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return env?.isEmpty == false ? env : nil
    }
}

enum NoteTranslationError: LocalizedError, Equatable {
    case noAPIKey
    case noVaayaKey
    case api(status: Int, message: String)
    case refused
    case truncated
    case badResponse
    case appleUnavailable
    case claudeCodeMissing
    case claudeCode(String)

    var errorDescription: String? {
        switch self {
        case .noAPIKey: return "No Claude API key"
        case .noVaayaKey: return "No vaaya.ai API key"
        case .api(let status, let message): return "Claude API \(status): \(message)"
        case .refused: return "Claude declined to translate"
        case .truncated: return "The translation was cut off"
        case .badResponse: return "Unexpected reply from Claude"
        case .appleUnavailable: return "Apple translation is not available"
        case .claudeCodeMissing: return "Claude Code is not installed"
        case .claudeCode(let message): return "Claude Code: \(message)"
        }
    }
}

/// English to Vietnamese through the Claude Messages API.
struct ClaudeTranslator: Sendable {
    let apiKey: String
    let model: String
    var session: URLSession = .shared
    /// Source characters per request. Vietnamese comes back at roughly two
    /// to three times the tokens, which keeps a reply far under `maxTokens`.
    var chunkCharacters = 6000
    var parallelRequests = 4

    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let apiVersion = "2026-10-21"
    static let maxTokens = 16000

    static let systemPrompt = """
    You translate English web articles into natural, fluent Vietnamese for a Vietnamese reader.
    You receive a JSON array of Markdown fragments from one article, in order. Translate each fragment \
    and return exactly one translation per fragment, in the same order, in the "translations" array.
    Keep all Markdown syntax exactly: emphasis marks, inline code in backticks, and links. In a link \
    [text](url), translate only the text and copy the url unchanged. Never translate code, URLs, file \
    paths, or product and person names. Keep line breaks inside a fragment. Do not add notes or explanations.
    """

    func translate(_ texts: [String]) async throws -> [String] {
        let chunks = Self.chunks(texts.indices, sizes: texts.map(\.count), limit: chunkCharacters)
        var results = Array(repeating: "", count: texts.count)
        for start in stride(from: 0, to: chunks.count, by: parallelRequests) {
            let wave = chunks[start..<min(start + parallelRequests, chunks.count)]
            try await withThrowingTaskGroup(of: (Range<Int>, [String]).self) { group in
                for range in wave {
                    group.addTask { (range, try await self.translateChunk(Array(texts[range]))) }
                }
                for try await (range, translated) in group {
                    results.replaceSubrange(range, with: translated)
                }
            }
        }
        return results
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

    func request(for texts: [String]) throws -> URLRequest {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        let fragments = String(decoding: try JSONSerialization.data(withJSONObject: texts), as: UTF8.self)
        let body: [String: Any] = [
            "model": model,
            "max_tokens": Self.maxTokens,
            "system": Self.systemPrompt,
            "messages": [["role": "user", "content": fragments]],
            "output_config": [
                "effort": "low",
                "format": [
                    "type": "json_schema",
                    "schema": [
                        "type": "object",
                        "properties": ["translations": ["type": "array", "items": ["type": "string"]]],
                        "required": ["translations"],
                        "additionalProperties": false
                    ]
                ]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func translateChunk(_ texts: [String]) async throws -> [String] {
        let request = try request(for: texts)
        var attempt = 0
        while true {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // Overloaded or rate limited: wait and try again, twice.
            if [429, 500, 502, 503, 504, 529].contains(status), attempt < 2 {
                attempt += 1
                try await Task.sleep(for: .seconds(2 * attempt))
                continue
            }
            return try Self.translations(from: data, status: status, count: texts.count)
        }
    }

    static func translations(from data: Data, status: Int, count: Int) throws -> [String] {
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200 else {
            let message = (object?["error"] as? [String: Any])?["message"] as? String ?? "request failed"
            throw NoteTranslationError.api(status: status, message: message)
        }
        guard let object else { throw NoteTranslationError.badResponse }
        switch object["stop_reason"] as? String {
        case "refusal": throw NoteTranslationError.refused
        case "max_tokens": throw NoteTranslationError.truncated
        default: break
        }
        let text = (object["content"] as? [[String: Any]] ?? [])
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        guard let reply = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let translations = reply["translations"] as? [String],
              translations.count == count else { throw NoteTranslationError.badResponse }
        return translations
    }
}

/// English to Vietnamese through vaaya.ai's free, OpenAI-compatible API.
/// Limits: 30 requests a minute and 200,000 tokens a day.
struct VaayaTranslator: Sendable {
    let apiKey: String
    var model = "vaaya/free"
    var session: URLSession = .shared
    var chunkCharacters = 6000
    var parallelRequests = 2

    static let endpoint = URL(string: "https://vaaya.ai/api/llm/v1/chat/completions")!

    static let systemPrompt = ClaudeTranslator.systemPrompt + """

    Reply with only a JSON object of the form {"translations": ["...", "..."]}, nothing before or after it.
    """

    func translate(_ texts: [String]) async throws -> [String] {
        let chunks = ClaudeTranslator.chunks(texts.indices, sizes: texts.map(\.count), limit: chunkCharacters)
        var results = Array(repeating: "", count: texts.count)
        for start in stride(from: 0, to: chunks.count, by: parallelRequests) {
            let wave = chunks[start..<min(start + parallelRequests, chunks.count)]
            try await withThrowingTaskGroup(of: (Range<Int>, [String]).self) { group in
                for range in wave {
                    group.addTask { (range, try await self.translateChunk(Array(texts[range]))) }
                }
                for try await (range, translated) in group { results.replaceSubrange(range, with: translated) }
            }
        }
        return results
    }

    func request(for texts: [String]) throws -> URLRequest {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 240)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization")
        let fragments = String(decoding: try JSONSerialization.data(withJSONObject: texts), as: UTF8.self)
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": Self.systemPrompt],
                ["role": "user", "content": fragments]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func translateChunk(_ texts: [String]) async throws -> [String] {
        let request = try request(for: texts)
        var attempt = 0
        while true {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if [429, 500, 502, 503, 504].contains(status), attempt < 2 {
                attempt += 1
                try await Task.sleep(for: .seconds(5 * attempt))
                continue
            }
            return try Self.translations(from: data, status: status, count: texts.count)
        }
    }

    static func translations(from data: Data, status: Int, count: Int) throws -> [String] {
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200 else {
            let error = object?["error"]
            let message = (error as? [String: Any])?["message"] as? String ?? error as? String ?? "request failed"
            throw NoteTranslationError.api(status: status, message: "vaaya: \(message)")
        }
        let choice = (object?["choices"] as? [[String: Any]])?.first
        if choice?["finish_reason"] as? String == "length" { throw NoteTranslationError.truncated }
        guard let text = (choice?["message"] as? [String: Any])?["content"] as? String,
              let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"),
              let reply = try? JSONSerialization.jsonObject(with: Data(text[open...close].utf8)) as? [String: Any],
              let translations = reply["translations"] as? [String],
              translations.count == count else { throw NoteTranslationError.badResponse }
        return translations
    }
}

/// English to Vietnamese through Claude Code, so the translation runs on
/// the user's Claude plan instead of a paid API key. Claude Code has to be
/// installed and signed in (`claude auth login`) once.
struct ClaudeCodeTranslator: Sendable {
    var chunkCharacters = 6000
    var parallelRuns = 4
    var timeout: Duration = .seconds(240)

    /// Each piece carries its number, so a piece Claude splits or skips is
    /// seen for what it is. Matching by position alone lost the whole
    /// article whenever one reply had a piece too many.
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

    static var executable: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"]
            .map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func arguments() -> [String] {
        // No MCP servers, skills or settings: without these Claude Code sent
        // about 88,000 tokens of its own context with every request, against
        // about 2,500 for the article text itself.
        ["-p", "--model", "haiku", "--tools", "", "--no-session-persistence", "--output-format", "json",
         "--strict-mcp-config", "--disable-slash-commands", "--setting-sources", "",
         "--system-prompt", systemPrompt, "--json-schema", schema]
    }

    /// The translations in order. A piece that could not be translated comes
    /// back empty; only when nothing works does the whole article fail.
    func translate(_ texts: [String]) async throws -> [String] {
        guard let executable = Self.executable else { throw NoteTranslationError.claudeCodeMissing }
        return try await translate(texts) { try await Self.run(executable, input: $0, timeout: timeout) }
    }

    func translate(
        _ texts: [String], run: @escaping @Sendable (Data) async throws -> Data
    ) async throws -> [String] {
        let chunks = ClaudeTranslator.chunks(texts.indices, sizes: texts.map(\.count), limit: chunkCharacters)
        var results = Array(repeating: "", count: texts.count)
        for start in stride(from: 0, to: chunks.count, by: parallelRuns) {
            let wave = chunks[start..<min(start + parallelRuns, chunks.count)]
            var failure: Error?
            var succeeded = false
            await withTaskGroup(of: Result<[Int: String], Error>.self) { group in
                for range in wave {
                    group.addTask {
                        do {
                            return .success(try await Self.translateChunk(texts, range, run: run))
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
    private static func translateChunk(
        _ texts: [String], _ range: Range<Int>, run: @Sendable (Data) async throws -> Data
    ) async throws -> [Int: String] {
        var found: [Int: String] = [:]
        var lastError: Error?
        for attempt in 1...2 {
            let wanted = range.filter { found[$0] == nil }
            guard !wanted.isEmpty else { break }
            var output = Data()
            do {
                output = try await run(try input(texts, wanted))
                let reply = try translations(from: output, ids: Set(wanted))
                found.merge(reply) { old, _ in old }
                lastError = nil
                if reply.count < wanted.count { throw NoteTranslationError.badResponse }
            } catch {
                lastError = error
                let missing = range.filter { found[$0] == nil }
                NoteTranslationLog.record("Claude Code attempt \(attempt) of 2 failed", details: [
                    ("error", NoteTranslationLog.describe(error)),
                    ("pieces", "\(range.lowerBound)-\(range.upperBound - 1), missing \(missing.map(String.init).joined(separator: ", "))"),
                    ("reply", String(decoding: output, as: UTF8.self))
                ])
            }
        }
        if found.isEmpty, let lastError { throw lastError }
        return found
    }

    static func input(_ texts: [String], _ ids: [Int]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ids.map { ["id": $0, "text": texts[$0]] as [String: Any] })
    }

    private static func run(_ executable: URL, input: Data, timeout: Duration) async throws -> Data {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments()
        // An empty folder: no project instructions are picked up.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        // A key in the environment would bill the API instead of the plan.
        environment["ANTHROPIC_API_KEY"] = nil
        environment["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        process.environment = environment
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let errors = Task.detached { (try? stderr.fileHandleForReading.readToEnd()) ?? Data() }
        let watchdog = Task {
            try await Task.sleep(for: timeout)
            if process.isRunning { process.terminate() }
        }
        defer { watchdog.cancel() }
        try stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
        let data = try await Task.detached { try stdout.fileHandleForReading.readToEnd() ?? Data() }.value
        process.waitUntilExit()
        if data.isEmpty {
            if process.terminationReason == .uncaughtSignal, process.terminationStatus == SIGTERM {
                throw NoteTranslationError.claudeCode("timed out")
            }
            let message = String(decoding: await errors.value, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw NoteTranslationError.claudeCode(
                "no reply (exit \(process.terminationStatus))" + (message.isEmpty ? "" : ": \(message.prefix(500))")
            )
        }
        return data
    }

    /// The translated pieces by number. Numbers that were not asked for are
    /// dropped, and so is a number given twice: the piece was split, and
    /// half of it would read as the whole.
    static func translations(from output: Data, ids: Set<Int>) throws -> [Int: String] {
        guard let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any] else {
            throw NoteTranslationError.claudeCode("no reply")
        }
        if object["is_error"] as? Bool == true {
            throw NoteTranslationError.claudeCode(object["result"] as? String ?? "failed")
        }
        var reply = object["structured_output"] as? [String: Any]
        if reply == nil, let text = object["result"] as? String {
            reply = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        }
        guard let entries = reply?["translations"] as? [[String: Any]] else {
            throw NoteTranslationError.badResponse
        }
        var byID: [Int: [String]] = [:]
        for entry in entries {
            guard let id = entry["id"] as? Int, ids.contains(id), let text = entry["text"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            byID[id, default: []].append(text)
        }
        return byID.compactMapValues { $0.count == 1 ? $0[0] : nil }
    }
}

/// Translates a saved article's English into Vietnamese, with whichever
/// translator Settings names and Apple as the fallback.
@MainActor
enum NoteArticleTranslation {
    enum Outcome: Equatable {
        /// Not English, nothing to translate, or translation is off.
        case notNeeded
        case translated(by: String, note: String?)
        case failed(String)
    }

    static func translate(
        _ article: NoteArticle,
        in window: NSWindow?,
        translator: NoteTranslator = .current()
    ) async -> (NoteArticle, Outcome) {
        guard translator != .off else { return (article, .notNeeded) }
        let plan = BilingualMarkdown(article.markdown)
        guard !plan.segments.isEmpty, plan.isEnglish else { return (article, .notNeeded) }

        var note: String?
        var lastError: Error?
        if translator == .claudePlan {
            do {
                let texts = try await ClaudeCodeTranslator().translate(plan.segments)
                let missing = texts.count { $0.isEmpty }
                let note = missing == 0 ? nil : "\(missing) of \(texts.count) parts left in English"
                return (bilingual(article, plan, texts), .translated(by: "Claude", note: note))
            } catch {
                lastError = error
                note = error.localizedDescription
            }
        } else if translator == .vaaya {
            if let key = VaayaAPIKeyStore.key() {
                do {
                    let texts = try await VaayaTranslator(apiKey: key).translate(plan.segments)
                    return (bilingual(article, plan, texts), .translated(by: "vaaya", note: nil))
                } catch {
                    lastError = error
                    note = error.localizedDescription
                }
            } else {
                note = NoteTranslationError.noVaayaKey.localizedDescription
            }
        } else if let model = translator.claudeModel {
            if let key = ClaudeAPIKeyStore.key() {
                do {
                    let texts = try await ClaudeTranslator(apiKey: key, model: model).translate(plan.segments)
                    return (bilingual(article, plan, texts), .translated(by: "Claude", note: nil))
                } catch {
                    lastError = error
                    note = error.localizedDescription
                }
            } else {
                note = NoteTranslationError.noAPIKey.localizedDescription
            }
        }
        if let note {
            NoteTranslationLog.record("\(translator.title) failed, trying Apple", details: [
                ("error", lastError.map(NoteTranslationLog.describe) ?? note),
                ("size", "\(plan.segments.count) pieces, \(article.markdown.count) characters")
            ])
        }
        do {
            let texts = try await apple(plan.segments, in: window)
            return (bilingual(article, plan, texts), .translated(by: "Apple", note: note))
        } catch {
            NoteTranslationLog.record("Apple translation failed, article left in English", details: [
                ("error", NoteTranslationLog.describe(error))
            ])
            return (article, .failed((lastError ?? error).localizedDescription))
        }
    }

    private static func bilingual(_ article: NoteArticle, _ plan: BilingualMarkdown, _ texts: [String]) -> NoteArticle {
        NoteArticle(title: article.title, markdown: plan.interleaved(with: texts), byline: article.byline)
    }

    /// Apple's model sees link text without the link: it does not keep
    /// Markdown link syntax intact.
    private static func apple(_ texts: [String], in window: NSWindow?) async throws -> [String] {
        switch await NativeTranslation.availability(from: "en", to: "vi") {
        case .installed, .downloadable: break
        case .unsupported, .needsNewerMacOS: throw NoteTranslationError.appleUnavailable
        }
        let plain = texts.map {
            $0.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        }
        #if canImport(Translation)
        // macOS 26 hands out a session directly once the language pack is on
        // this Mac. The SwiftUI route below never ran its task for a window
        // the article was saved from, and the translation waited forever.
        if #available(macOS 26.0, *), await NativeTranslation.availability(from: "en", to: "vi") == .installed {
            return try await installedApple(plain)
        }
        #endif
        guard let window else { throw NoteTranslationError.appleUnavailable }
        return try await NativeTranslation.translate(plain, from: "en", to: "vi", in: window) { _, _ in }
    }

    #if canImport(Translation)
    @available(macOS 26.0, *)
    private nonisolated static func installedApple(_ texts: [String]) async throws -> [String] {
        let session = TranslationSession(
            installedSource: Locale.Language(identifier: "en"), target: Locale.Language(identifier: "vi")
        )
        var results: [String] = []
        for range in TranslationBatch.ranges(count: texts.count) {
            let requests = range.map { TranslationSession.Request(sourceText: texts[$0], clientIdentifier: String($0)) }
            var byIndex: [Int: String] = [:]
            for response in try await session.translations(from: requests) {
                if let id = response.clientIdentifier, let index = Int(id) { byIndex[index] = response.targetText }
            }
            results += range.map { byIndex[$0] ?? texts[$0] }
        }
        return results
    }
    #endif
}
