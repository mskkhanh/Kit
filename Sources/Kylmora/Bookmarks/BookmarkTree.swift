import Foundation

/// A bookmark, or a folder of bookmarks and sub-folders.
///
/// The database hands back a flat `[Bookmark]`, each carrying its `/`-joined
/// folder path. This rebuilds the tree from that flat list so the
/// Bookmarks menu and the bookmarks bar can both show folders.
enum BookmarkTree: Equatable {
    case bookmark(Bookmark)
    case folder(name: String, items: [BookmarkTree])

    /// Groups bookmarks into a tree by their folder path, keeping the order
    /// they arrive in: a folder takes the place of its first child, and leaves
    /// stay in list order. An empty path is a top-level bookmark; "News/Tech"
    /// nests a Tech folder inside a News folder.
    static func build(from bookmarks: [Bookmark], folders: [String] = []) -> [BookmarkTree] {
        let root = Node()
        for bookmark in bookmarks {
            let path = bookmark.folder.split(separator: "/").map(String.init)
            root.folder(at: path[...]).slots.append(.leaf(bookmark))
        }
        for folder in folders {
            let path = folder.split(separator: "/").map(String.init)
            _ = root.folder(at: path[...])
        }
        return root.tree()
    }

    /// A mutable builder: enums are awkward to grow in place, so the tree is
    /// assembled here and frozen into `BookmarkTree` at the end.
    private final class Node {
        enum Slot { case leaf(Bookmark); case folder(String) }
        var slots: [Slot] = []
        private var children: [String: Node] = [:]

        func folder(at path: ArraySlice<String>) -> Node {
            guard let name = path.first else { return self }
            if let child = children[name] { return child.folder(at: path.dropFirst()) }
            let child = Node()
            children[name] = child
            slots.append(.folder(name))
            return child.folder(at: path.dropFirst())
        }

        func tree() -> [BookmarkTree] {
            slots.map { slot in
                switch slot {
                case .leaf(let bookmark): return .bookmark(bookmark)
                case .folder(let name): return .folder(name: name, items: children[name]?.tree() ?? [])
                }
            }
        }
    }
}
