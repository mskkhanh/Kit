import Combine
import Foundation

@MainActor
final class WebsiteBlocks {
    static let shared = WebsiteBlocks()

    enum Delay: Int, CaseIterable {
        case three = 3, five = 5, ten = 10, fifteen = 15

        var seconds: TimeInterval { TimeInterval(rawValue * 60) }
        var title: String { "\(rawValue) min" }
    }

    private static let preferenceKey = "blockedWebsiteHosts"
    private static let delayKey = "websiteBlockDelays"
    private static let noteKey = "blockedWebsiteNote"
    private static let legacyNotesKey = "blockedWebsiteNotes"
    private let defaults: UserDefaults
    private(set) var hosts: Set<String>
    private var delays: [String: Delay]
    @Published private(set) var note: String
    private var deadlines: [String: Date] = [:]
    private var expiryTimer: Timer?
    let changes = PassthroughSubject<Set<String>, Never>()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hosts = Set(defaults.stringArray(forKey: Self.preferenceKey) ?? [])
        let saved = defaults.dictionary(forKey: Self.delayKey) as? [String: Int] ?? [:]
        delays = saved.compactMapValues(Delay.init(rawValue:))
        if let sharedNote = defaults.string(forKey: Self.noteKey) {
            note = sharedNote
        } else {
            let legacyNotes = defaults.dictionary(forKey: Self.legacyNotesKey) as? [String: String] ?? [:]
            var seen: Set<String> = []
            note = legacyNotes.sorted { $0.key < $1.key }.map(\.value).filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted
            }.joined(separator: "\n\n")
            defaults.set(note, forKey: Self.noteKey)
        }
    }

    nonisolated static func host(for url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
              !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    nonisolated static func isBlocked(_ url: URL, by hosts: Set<String>) -> Bool {
        guard !hosts.isEmpty, let host = host(for: url) else { return false }
        return hosts.contains { matches(host, rule: $0) }
    }

    func contains(_ url: URL) -> Bool { Self.isBlocked(url, by: hosts) }

    func setNote(_ text: String) {
        let updated = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : text
        guard updated != note else { return }
        defaults.set(updated, forKey: Self.noteKey)
        note = updated
    }

    func delay(for url: URL) -> Delay? {
        Self.host(for: url).flatMap { delays[$0] }
    }

    func setDelay(_ delay: Delay?, for url: URL) {
        guard let host = Self.host(for: url), delays[host] != delay else { return }
        delays[host] = delay
        defaults.set(delays.mapValues(\.rawValue), forKey: Self.delayKey)
        if deadlines.removeValue(forKey: host) != nil { scheduleExpiry() }
    }

    /// The allowance begins on the first visit. Reloading the page or opening
    /// another tab for the same host shares the existing deadline.
    func startCountdown(for url: URL, at now: Date = .now) -> Date? {
        guard let host = Self.host(for: url), let delay = delays[host], !contains(url) else { return nil }
        if let deadline = deadlines[host] { return deadline }
        let deadline = now.addingTimeInterval(delay.seconds)
        deadlines[host] = deadline
        scheduleExpiry()
        return deadline
    }

    func expireCountdowns(at now: Date = .now) {
        let expired = deadlines.filter { $0.value <= now }.keys
        if expired.isEmpty {
            scheduleExpiry()
        } else {
            updateHosts(hosts.union(expired))
        }
    }

    @discardableResult
    func block(_ url: URL) -> Bool {
        guard let host = Self.host(for: url), !contains(url) else { return false }
        updateHosts(hosts.union([host]))
        return true
    }

    func toggle(_ url: URL) {
        guard let host = Self.host(for: url) else { return }
        if contains(url) {
            updateHosts(hosts.filter { !Self.matches(host, rule: $0) })
        } else { block(url) }
    }

    private func updateHosts(_ next: Set<String>) {
        let previous = hosts
        hosts = next
        deadlines = deadlines.filter { host, _ in !next.contains { Self.matches(host, rule: $0) } }
        scheduleExpiry()
        defaults.set(hosts.sorted(), forKey: Self.preferenceKey)
        changes.send(previous)
    }

    private static nonisolated func matches(_ host: String, rule: String) -> Bool {
        host == rule || host.hasSuffix("." + rule)
    }

    private func scheduleExpiry() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        guard let next = deadlines.values.min() else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.expireCountdowns() }
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }
}
