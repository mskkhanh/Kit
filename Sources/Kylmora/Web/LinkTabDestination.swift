import AppKit

/// The tab destination for a modified click on a web link.
enum LinkTabDestination: Equatable {
    case background
    case foreground

    init?(url: URL, modifiers: NSEvent.ModifierFlags) {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        let chord = modifiers.intersection([.command, .shift, .option, .control])
        switch chord {
        case .command:
            self = .background
        case .shift, [.command, .shift]:
            self = .foreground
        default:
            return nil
        }
    }
}
