import Foundation
import Security

/// Who translates English articles saved with Add to Note.
enum NoteTranslator: String, CaseIterable, Sendable {
    case claudePlan
    case claudeHaiku
    case claudeSonnet
    case claudeOpus
    case vaaya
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
        case .off: return "Don't translate"
        }
    }

    /// The service's name in messages.
    var service: String { self == .vaaya ? "vaaya" : "Claude" }

    /// Whether this one could translate now: installed, or with a key saved.
    @MainActor var isSetUp: Bool {
        switch self {
        case .claudePlan: return ClaudeCodeTranslator.executable != nil
        case .vaaya: return VaayaAPIKeyStore.key() != nil
        case .claudeHaiku, .claudeSonnet, .claudeOpus: return ClaudeAPIKeyStore.key() != nil
        case .off: return false
        }
    }

    /// Who to ask, in turn: the one chosen in Settings, then the others that
    /// are set up, better translations first. The API is left out after itself:
    /// the same key would fail again.
    func order(isSetUp: (NoteTranslator) -> Bool) -> [NoteTranslator] {
        guard self != .off else { return [] }
        let others: [NoteTranslator] = [.claudePlan, .claudeHaiku, .vaaya]
        return [self] + others.filter {
            $0 != self && !($0.claudeModel != nil && claudeModel != nil) && isSetUp($0)
        }
    }

    var claudeModel: String? {
        switch self {
        case .claudeHaiku: return "claude-haiku-5-5"
        case .claudeSonnet: return "claude-sonnet-5-5"
        case .claudeOpus: return "claude-opus-5-5"
        case .claudePlan, .vaaya, .off: return nil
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
    case claudeCodeMissing
    case claudeCode(String)
    case timedOut

    /// Not after a refused key, a spent quota or a full wait: asking the
    /// same service again would only keep the next one waiting.
    var isWorthRetrying: Bool {
        switch self {
        case .noAPIKey, .noVaayaKey, .claudeCodeMissing, .timedOut: return false
        case .api(let status, _): return ![401, 402, 403, 429].contains(status)
        case .refused, .truncated, .badResponse, .claudeCode: return true
        }
    }

    var errorDescription: String? {
        switch self {
        case .noAPIKey: return "No Claude API key"
        case .noVaayaKey: return "No vaaya.ai API key"
        case .api(let status, let message): return "\(message) (\(status))"
        case .refused: return "The translator declined"
        case .truncated: return "The translation was cut off"
        case .badResponse: return "Unexpected reply"
        case .claudeCodeMissing: return "Claude Code is not installed"
        case .claudeCode(let message): return "Claude Code: \(message)"
        case .timedOut: return "The translator took too long"
        }
    }
}

/// English to Vietnamese through the Claude Messages API.
struct ClaudeTranslator: Sendable {
    let apiKey: String
    let model: String
    var session: URLSession = .shared
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let apiVersion = "2026-10-21"
    static let maxTokens = 16000

    func translate(_ texts: [String]) async throws -> [String] {
        try await PieceTranslation(name: "Claude API").translate(
            texts, send: { try await send($0) }, read: { try Self.reply(from: $0) }
        )
    }

    func request(for input: Data) throws -> URLRequest {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": Self.maxTokens,
            "system": PieceTranslation.systemPrompt,
            "messages": [["role": "user", "content": String(decoding: input, as: UTF8.self)]],
            "output_config": [
                "effort": "low",
                "format": [
                    "type": "json_schema",
                    "schema": try JSONSerialization.jsonObject(with: Data(PieceTranslation.schema.utf8))
                ]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func send(_ input: Data) async throws -> Data {
        try await Self.send(try request(for: input), over: session, pause: 2)
    }

    /// The body of a successful reply. Overloaded or rate limited: waits and
    /// tries again, twice.
    static func send(_ request: URLRequest, over session: URLSession, pause: Int) async throws -> Data {
        var attempt = 0
        while true {
            let data: Data, response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch let error as URLError where error.code == .timedOut {
                throw NoteTranslationError.timedOut
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if [429, 500, 502, 503, 504, 529].contains(status), attempt < 2 {
                attempt += 1
                try await Task.sleep(for: .seconds(pause * attempt))
                continue
            }
            guard status == 200 else { throw failure(from: data, status: status) }
            return data
        }
    }

    static func failure(from data: Data, status: Int) -> NoteTranslationError {
        let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"]
        let message = (error as? [String: Any])?["message"] as? String ?? error as? String ?? "Request failed"
        return .api(status: status, message: message)
    }

    static func reply(from data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NoteTranslationError.badResponse
        }
        switch object["stop_reason"] as? String {
        case "refusal": throw NoteTranslationError.refused
        case "max_tokens": throw NoteTranslationError.truncated
        default: break
        }
        let text = (object["content"] as? [[String: Any]] ?? [])
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        return try PieceTranslation.object(in: text)
    }
}

/// English to Vietnamese through vaaya.ai's free, OpenAI-compatible API.
/// Limits: 30 requests a minute and 200,000 tokens a day.
struct VaayaTranslator: Sendable {
    let apiKey: String
    var model = "vaaya/free"
    var session: URLSession = .shared

    static let endpoint = URL(string: "https://vaaya.ai/api/llm/v1/chat/completions")!

    static let systemPrompt = PieceTranslation.systemPrompt + """

    Reply with only a JSON object of the form {"translations": [{"id": 0, "text": "..."}]}, nothing before or after it.
    """

    func translate(_ texts: [String]) async throws -> [String] {
        try await PieceTranslation(name: "vaaya", parallelRequests: 2).translate(
            texts,
            send: { try await ClaudeTranslator.send(try request(for: $0), over: session, pause: 5) },
            read: { try Self.reply(from: $0) }
        )
    }

    func request(for input: Data) throws -> URLRequest {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": Self.systemPrompt],
                ["role": "user", "content": String(decoding: input, as: UTF8.self)]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func reply(from data: Data) throws -> [String: Any] {
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let choice = (object?["choices"] as? [[String: Any]])?.first
        if choice?["finish_reason"] as? String == "length" { throw NoteTranslationError.truncated }
        guard let text = (choice?["message"] as? [String: Any])?["content"] as? String else {
            throw NoteTranslationError.badResponse
        }
        return try PieceTranslation.object(in: text)
    }
}

/// English to Vietnamese through Claude Code, so the translation runs on
/// the user's Claude plan instead of a paid API key. Claude Code has to be
/// installed and signed in (`claude auth login`) once.
struct ClaudeCodeTranslator: Sendable {
    var timeout: Duration = .seconds(120)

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
         "--system-prompt", PieceTranslation.systemPrompt, "--json-schema", PieceTranslation.schema]
    }

    func translate(_ texts: [String]) async throws -> [String] {
        guard let executable = Self.executable else { throw NoteTranslationError.claudeCodeMissing }
        return try await PieceTranslation(name: "Claude Code").translate(
            texts,
            send: { try await Self.run(executable, input: $0, timeout: timeout) },
            read: { try Self.reply(from: $0) }
        )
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
        // Not waitUntilExit(): on a background thread it can miss the exit
        // and wait for ever, which a long text with many runs ran into.
        let (exit, exited) = AsyncStream.makeStream(of: Void.self)
        process.terminationHandler = { _ in exited.finish() }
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
        if data.isEmpty {
            for await _ in exit {}
            try Task.checkCancellation()
            if process.terminationReason == .uncaughtSignal, process.terminationStatus == SIGTERM {
                throw NoteTranslationError.timedOut
            }
            let message = String(decoding: await errors.value, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw NoteTranslationError.claudeCode(
                "no reply (exit \(process.terminationStatus))" + (message.isEmpty ? "" : ": \(message.prefix(500))")
            )
        }
        return data
    }

    static func reply(from output: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any] else {
            throw NoteTranslationError.claudeCode("no reply")
        }
        if object["is_error"] as? Bool == true {
            throw NoteTranslationError.claudeCode(object["result"] as? String ?? "failed")
        }
        if let reply = object["structured_output"] as? [String: Any] { return reply }
        return try PieceTranslation.object(in: object["result"] as? String ?? "")
    }
}

/// Translates a saved article's English into Vietnamese, with whichever
/// translator Settings names. When that one is out of quota or fails, the
/// next one that is set up takes over; if all fail the article stays English.
@MainActor
enum NoteArticleTranslation {
    enum Outcome: Equatable {
        /// Not English, nothing to translate, or translation is off.
        case notNeeded
        case translated(by: String, note: String?)
        case failed(String)
    }

    typealias Run = @MainActor (NoteTranslator, [String]) async throws -> [String]

    static func translate(
        _ article: NoteArticle,
        translator: NoteTranslator = .current(),
        isSetUp: (NoteTranslator) -> Bool = { $0.isSetUp },
        run: Run = NoteArticleTranslation.run,
        onSwitch: (NoteTranslator) -> Void = { _ in }
    ) async -> (NoteArticle, Outcome) {
        let order = translator.order(isSetUp: isSetUp)
        let plan = BilingualMarkdown(article.markdown)
        guard !order.isEmpty, !plan.segments.isEmpty, plan.isEnglish else { return (article, .notNeeded) }

        var results = Array(repeating: "", count: plan.segments.count)
        var services: [String] = []
        var firstError: Error?
        for (turn, current) in order.enumerated() {
            // What an earlier translator finished is kept; only the gaps
            // go to the next one.
            let missing = results.indices.filter { results[$0].isEmpty }
            guard !missing.isEmpty else { break }
            if turn > 0 { onSwitch(current) }
            do {
                let texts = try await run(current, missing.map { plan.segments[$0] })
                for (index, text) in zip(missing, texts) { results[index] = text }
                if texts.contains(where: { !$0.isEmpty }), !services.contains(current.service) {
                    services.append(current.service)
                }
            } catch {
                firstError = firstError ?? error
                let next = turn + 1 < order.count ? "trying \(order[turn + 1].title)" : "no other translator left"
                NoteTranslationLog.record("\(current.title) failed, \(next)", details: [
                    ("error", NoteTranslationLog.describe(error)),
                    ("size", "\(missing.count) of \(plan.segments.count) pieces, \(article.markdown.count) characters")
                ])
            }
        }
        guard !services.isEmpty else {
            return (article, .failed((firstError ?? NoteTranslationError.badResponse).localizedDescription))
        }
        let left = results.count { $0.isEmpty }
        let notes = [
            firstError?.localizedDescription,
            left == 0 ? nil : "\(left) of \(results.count) parts left in English"
        ].compactMap { $0 }
        return (bilingual(article, plan, results), .translated(
            by: services.joined(separator: " and "), note: notes.isEmpty ? nil : notes.joined(separator: "; ")
        ))
    }

    static func run(_ translator: NoteTranslator, _ texts: [String]) async throws -> [String] {
        if translator == .claudePlan { return try await ClaudeCodeTranslator().translate(texts) }
        if let model = translator.claudeModel {
            guard let key = ClaudeAPIKeyStore.key() else { throw NoteTranslationError.noAPIKey }
            return try await ClaudeTranslator(apiKey: key, model: model).translate(texts)
        }
        guard let key = VaayaAPIKeyStore.key() else { throw NoteTranslationError.noVaayaKey }
        return try await VaayaTranslator(apiKey: key).translate(texts)
    }

    private static func bilingual(_ article: NoteArticle, _ plan: BilingualMarkdown, _ texts: [String]) -> NoteArticle {
        NoteArticle(title: article.title, markdown: plan.interleaved(with: texts), byline: article.byline)
    }
}
