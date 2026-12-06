import Combine
import Foundation

@MainActor
final class WebsiteBlocks {
    static let shared = WebsiteBlocks()

    private static let preferenceKey = "blockedWebsiteHosts"
    private let defaults: UserDefaults
    private(set) var hosts: Set<String>
    let changes = PassthroughSubject<Set<String>, Never>()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hosts = Set(defaults.stringArray(forKey: Self.preferenceKey) ?? [])
    }

    nonisolated static func host(for url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
              !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    nonisolated static func isBlocked(_ url: URL, by hosts: Set<String>) -> Bool {
        guard !hosts.isEmpty, let host = host(for: url) else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func contains(_ url: URL) -> Bool { Self.isBlocked(url, by: hosts) }

    func toggle(_ url: URL) {
        guard let host = Self.host(for: url) else { return }
        let previous = hosts
        if contains(url) {
            hosts = hosts.filter { host != $0 && !host.hasSuffix("." + $0) }
        } else {
            hosts.insert(host)
        }
        defaults.set(hosts.sorted(), forKey: Self.preferenceKey)
        changes.send(previous)
    }
}
