/// Appearance values kept for decoding saved space layouts.
enum AppearancePreference: String, Sendable {
    case system
    case light
    case dark

    init(storedValue: String?) {
        self = AppearancePreference(rawValue: storedValue ?? "") ?? .system
    }
}
