enum QuitWarning {
    static func message(tabs: Int) -> String? {
        guard tabs > 1 else { return nil }
        return "\(tabs) tabs are open. They come back next time if restoring is on."
    }
}
