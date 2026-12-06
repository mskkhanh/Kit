import AppKit

@MainActor
enum BookmarkEditor {
    static func present(for url: URL, title: String, in window: NSWindow, session: BrowserSession) {
        let bookmark = session.bookmarks.first { $0.url == url }
        let initialTitle = bookmark?.title ?? title
        let name = NSTextField(string: initialTitle)
        name.placeholderString = "Bookmark name"
        name.setAccessibilityLabel("Bookmark name")

        let destination = NSPopUpButton(frame: .zero, pullsDown: false)
        destination.setAccessibilityLabel("Bookmark folder")
        fill(destination, folders: session.bookmarkFolders, selection: bookmark?.folder ?? "")

        let stack = NSStackView(views: [NSTextField(labelWithString: "Save to:"), destination, name])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: 85)
        NSLayoutConstraint.activate([
            destination.widthAnchor.constraint(equalTo: stack.widthAnchor),
            name.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])

        let alert = NSAlert()
        alert.messageText = bookmark == nil ? "Add Bookmark" : "Edit Bookmark"
        alert.addButton(withTitle: bookmark == nil ? "Add" : "Save")
        alert.addButton(withTitle: "Cancel")
        alert.accessoryView = stack
        alert.window.initialFirstResponder = name
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let editedName = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let folder = destination.selectedItem?.representedObject as? String ?? ""
            Task {
                do {
                    try await session.saveBookmark(url: url, title: editedName.isEmpty ? title : editedName, folder: folder)
                } catch {
                    let failure = NSAlert()
                    failure.messageText = "Could not save the bookmark"
                    failure.informativeText = "Please try saving this bookmark again."
                    failure.beginSheetModal(for: window, completionHandler: nil)
                }
            }
        }
    }

    static func fill(_ popup: NSPopUpButton, folders: [String], selection: String?, includeAll: Bool = false) {
        let menu = NSMenu()
        if includeAll {
            menu.addItem(NSMenuItem(title: "All Folders", action: nil, keyEquivalent: ""))
        }
        menu.addItem(folderItem(""))
        for path in folders {
            menu.addItem(folderItem(path))
        }
        popup.menu = menu
        popup.select(menu.items.first { ($0.representedObject as? String) == selection } ?? menu.items.first)
    }

    static func folderItem(_ path: String) -> NSMenuItem {
        let label = path.isEmpty ? "Bookmarks (Top Level)" : path.replacingOccurrences(of: "/", with: " / ")
        let item = NSMenuItem(title: label, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        item.representedObject = path
        return item
    }
}
