import Foundation

/// Catalog of actions and commands executable from the Command Palette (Cmd-K).
@MainActor
enum CommandCatalog {
    static let all: [CommandCandidate] = [
        // Tabs
        CommandCandidate(
            id: "new-tab",
            title: "New Tab",
            subtitle: "Open a new tab",
            symbolName: "plus",
            shortcut: "⌘T",
            keywords: ["new", "tab", "open", "create"]
        ),
        CommandCandidate(
            id: "close-tab",
            title: "Close Tab",
            subtitle: "Close current tab",
            symbolName: "xmark",
            shortcut: "⌘W",
            keywords: ["close", "tab", "remove", "dismiss"]
        ),
        CommandCandidate(
            id: "close-all-tabs-in-space",
            title: "Close All Tabs",
            subtitle: "Close all unpinned tabs",
            symbolName: "xmark.square",
            shortcut: "⇧⌥⌘W",
            keywords: ["close", "all", "tabs", "space", "clear", "purge"]
        ),
        CommandCandidate(
            id: "reopen-closed-tab",
            title: "Reopen Closed Tab",
            subtitle: "Restore last closed tab",
            symbolName: "arrow.uturn.backward",
            shortcut: "⇧⌘T",
            keywords: ["reopen", "closed", "restore", "undo", "last tab"]
        ),
        CommandCandidate(
            id: "reopen-all-closed-tabs",
            title: "Reopen All Closed Tabs",
            subtitle: "Restore all recently closed tabs and windows",
            symbolName: "arrow.uturn.backward.circle",
            shortcut: nil,
            keywords: ["reopen", "closed", "restore", "undo", "all tabs", "windows"]
        ),
        CommandCandidate(
            id: "clear-recently-closed",
            title: "Clear Recently Closed",
            subtitle: "Clear recently closed tabs and windows history",
            symbolName: "trash",
            shortcut: nil,
            keywords: ["clear", "recently", "closed", "history", "tabs", "windows", "purge"]
        ),
        CommandCandidate(
            id: "duplicate-tab",
            title: "Duplicate Tab",
            subtitle: "Clone current tab",
            symbolName: "plus.square.on.square",
            shortcut: "⌥⇧⌘D",
            keywords: ["duplicate", "copy", "tab", "clone"]
        ),
        CommandCandidate(
            id: "pin-tab",
            title: "Pin / Unpin Tab",
            subtitle: "Toggle pinned shortcut",
            symbolName: "pin",
            shortcut: "⇧⌘P",
            keywords: ["pin", "unpin", "favorite", "favourite", "tile"]
        ),
        CommandCandidate(
            id: "next-tab",
            title: "Next Tab",
            subtitle: "Switch to next tab",
            symbolName: "arrow.right",
            shortcut: "⌥⌘→",
            keywords: ["next", "tab", "cycle"]
        ),
        CommandCandidate(
            id: "previous-tab",
            title: "Previous Tab",
            subtitle: "Switch to previous tab",
            symbolName: "arrow.left",
            shortcut: "⌥⌘←",
            keywords: ["previous", "tab", "prev", "cycle"]
        ),
        CommandCandidate(
            id: "pip-video",
            title: "Picture in Picture",
            subtitle: "Float video on screen or PiP any video",
            symbolName: "pip.enter",
            shortcut: "⌥⌘P",
            keywords: ["pip", "picture in picture", "video", "float", "media", "player"]
        ),
        CommandCandidate(
            id: "toggle-mute-tab",
            title: "Mute / Unmute Tab",
            subtitle: "Toggle audio output for the active tab",
            symbolName: "speaker.wave.2.fill",
            shortcut: nil,
            keywords: ["mute", "unmute", "audio", "sound", "volume", "tab"]
        ),
        CommandCandidate(
            id: "toggle-native-video",
            title: "Toggle Native HTML5 Video Player",
            subtitle: "Toggle Vinegar-style native controls, PiP, and background playback for site",
            symbolName: "play.rectangle",
            shortcut: nil,
            keywords: ["native", "video", "youtube", "html5", "vinegar", "player", "pip", "background"]
        ),
        CommandCandidate(
            id: "toggle-anti-fingerprinting",
            title: "Toggle Anti-Fingerprinting Protection",
            subtitle: "Randomize Canvas, WebGL, and AudioContext signatures",
            symbolName: "shield.lefthalf.filled",
            shortcut: nil,
            keywords: ["anti-fingerprinting", "fingerprint", "canvas", "privacy", "tracking", "noise", "webgl", "audio"]
        ),

        // Navigation
        CommandCandidate(
            id: "copy-url",
            title: "Copy URL",
            subtitle: "Copy current page web address to clipboard",
            symbolName: "doc.on.doc",
            shortcut: "⇧⌘C",
            keywords: ["copy", "url", "link", "address", "share", "clipboard"]
        ),
        CommandCandidate(
            id: "reload-page",
            title: "Reload Page",
            subtitle: "Reload current page",
            symbolName: "arrow.clockwise",
            shortcut: "⌘R",
            keywords: ["reload", "refresh", "page"]
        ),
        CommandCandidate(
            id: "stop-loading",
            title: "Stop Loading",
            subtitle: "Stop loading page",
            symbolName: "xmark",
            shortcut: "⌘.",
            keywords: ["stop", "cancel", "halt"]
        ),
        CommandCandidate(
            id: "go-back",
            title: "Back",
            subtitle: "Navigate back in history",
            symbolName: "chevron.left",
            shortcut: "⌘[",
            keywords: ["back", "history", "previous page"]
        ),
        CommandCandidate(
            id: "go-forward",
            title: "Forward",
            subtitle: "Navigate forward in history",
            symbolName: "chevron.right",
            shortcut: "⌘]",
            keywords: ["forward", "history", "next page"]
        ),
        CommandCandidate(
            id: "find-in-page",
            title: "Find in Page",
            subtitle: "Search text on the current page",
            symbolName: "magnifyingglass",
            shortcut: "⌘F",
            keywords: ["find", "search", "page", "text"]
        ),

        // Reader Mode & Zoom
        CommandCandidate(
            id: "reader-mode",
            title: "Toggle Reader Mode",
            subtitle: "Clean distraction-free article view",
            symbolName: "doc.plaintext",
            shortcut: "⇧⌘R",
            keywords: ["reader", "reading", "clean", "article", "distraction"]
        ),
        CommandCandidate(
            id: "always-use-reader-on-domain",
            title: "Always Use Reader Mode on This Domain",
            subtitle: "Automatically open pages from this website in Reader",
            symbolName: "doc.badge.gearshape",
            shortcut: nil,
            keywords: ["reader", "domain", "automatic", "always", "site"]
        ),
        CommandCandidate(
            id: "add-to-reading-list",
            title: "Add to Reading List",
            subtitle: "Save article for offline reading later",
            symbolName: "eyeglasses",
            shortcut: "⇧⌘D",
            keywords: ["reading", "list", "later", "save", "offline"]
        ),
        CommandCandidate(
            id: "show-reading-list",
            title: "Show Reading List",
            subtitle: "Browse and search saved offline articles",
            symbolName: "eyeglasses",
            shortcut: "⌥⇧⌘L",
            keywords: ["reading", "list", "saved", "articles", "offline"]
        ),
        CommandCandidate(
            id: "zoom-in",
            title: "Zoom In",
            subtitle: "Enlarge page contents",
            symbolName: "plus.magnifyingglass",
            shortcut: "⌘+",
            keywords: ["zoom", "in", "enlarge", "bigger", "scale"]
        ),
        CommandCandidate(
            id: "zoom-out",
            title: "Zoom Out",
            subtitle: "Shrink page contents",
            symbolName: "minus.magnifyingglass",
            shortcut: "⌘-",
            keywords: ["zoom", "out", "shrink", "smaller"]
        ),
        CommandCandidate(
            id: "zoom-reset",
            title: "Reset Zoom",
            subtitle: "Restore actual size (100%)",
            symbolName: "equal.square",
            shortcut: "⌘0",
            keywords: ["zoom", "reset", "actual", "100%", "normal"]
        ),

        // Appearance
        CommandCandidate(
            id: "toggle-zen-mode",
            title: "Toggle Zen Mode",
            subtitle: "Hide all UI for completely distraction-free browsing",
            symbolName: "sparkles",
            shortcut: "⌃⌘Z",
            keywords: ["zen", "distraction free", "hide all", "minimal", "fullscreen", "clean"]
        ),
        CommandCandidate(
            id: "toggle-archive",
            title: "Toggle Archive",
            subtitle: "View auto-archived closed tabs",
            symbolName: "archivebox",
            shortcut: "⌥⇧⌘A",
            keywords: ["archive", "library", "history", "closed tabs"]
        ),
        CommandCandidate(
            id: "full-screen",
            title: "Toggle Full Screen",
            subtitle: "Enter or exit macOS full screen",
            symbolName: "arrow.up.left.and.arrow.down.right",
            shortcut: "⌃⌘F",
            keywords: ["full", "screen", "maximize"]
        ),

        // Downloads & Tools
        CommandCandidate(
            id: "downloads",
            title: "Downloads",
            subtitle: "Show active and completed downloads",
            symbolName: "arrow.down.circle",
            shortcut: "⌥⌘L",
            keywords: ["downloads", "files", "downloaded"]
        ),
        CommandCandidate(
            id: "settings",
            title: "Settings",
            subtitle: "Open Kit preferences",
            symbolName: "gearshape",
            shortcut: "⌘,",
            keywords: ["settings", "preferences", "config", "options"]
        ),
        CommandCandidate(
            id: "export-backup",
            title: "Export Backup",
            subtitle: "Export all spaces and tabs to a JSON file",
            symbolName: "square.and.arrow.up",
            shortcut: nil,
            keywords: ["export", "backup", "save", "json"]
        ),
        CommandCandidate(
            id: "import-backup",
            title: "Import Backup",
            subtitle: "Import spaces and tabs from a JSON backup",
            symbolName: "square.and.arrow.down",
            shortcut: nil,
            keywords: ["import", "backup", "restore", "json"]
        ),
        CommandCandidate(
            id: "clear-history",
            title: "Clear Browsing History",
            subtitle: "Erase history database and visit counts",
            symbolName: "trash",
            shortcut: nil,
            keywords: ["clear", "history", "erase", "delete", "privacy", "wipe"]
        ),
        CommandCandidate(
            id: "search-bookmarks",
            title: "Search Bookmarks & Tags",
            subtitle: "Find bookmarks by title, URL, folder, or #tags",
            symbolName: "bookmark",
            shortcut: "⇧⌘B",
            keywords: ["bookmark", "bookmarks", "tags", "tag", "manager", "favorite"]
        ),
        CommandCandidate(
            id: "cleanup-duplicate-bookmarks",
            title: "Clean Up Duplicate Bookmarks",
            subtitle: "Find and remove redundant bookmark duplicates",
            symbolName: "sparkles",
            shortcut: nil,
            keywords: ["duplicate", "cleanup", "bookmarks", "clean", "dedupe", "merge"]
        ),
        CommandCandidate(
            id: "search-history",
            title: "Search History",
            subtitle: "Search contents of all visited web pages locally with FTS5",
            symbolName: "clock.arrow.circlepath",
            shortcut: "⌘Y",
            keywords: ["history", "search", "full-text", "content", "fts", "find", "pages"]
        ),

        // Content Blocking
        CommandCandidate(
            id: "block-element",
            title: "Block Element on Page\u{2026}",
            subtitle: "Interactive element zapper to hide annoying page elements",
            symbolName: "target",
            shortcut: "⌥⌘B",
            keywords: ["block", "element", "zap", "hide", "ad", "picker", "ublock"]
        ),
        CommandCandidate(
            id: "toggle-content-blocking",
            title: "Toggle Content Blocking on This Site",
            subtitle: "Turn ad and tracker blocking on or off for the active site",
            symbolName: "checkmark.shield",
            shortcut: nil,
            keywords: ["shield", "block", "content", "whitelist", "adblock", "tracker"]
        ),
        CommandCandidate(
            id: "blocking-settings",
            title: "Content Blocking & My Rules\u{2026}",
            subtitle: "Manage filter lists, custom subscriptions, and user rules",
            symbolName: "shield.lefthalf.filled",
            shortcut: nil,
            keywords: ["filter", "rules", "custom", "blocker", "easylist", "ublock"]
        ),
        CommandCandidate(
            id: "toggle-block-hostile-behaviour",
            title: "Toggle Block Hostile Page Behaviour",
            subtitle: "Force selectable text, unblock right-click, and shield clipboard",
            symbolName: "hand.raised.slash",
            shortcut: nil,
            keywords: ["hostile", "copy", "select", "right click", "context menu", "clipboard", "unblock"]
        ),

        // Boosts & Site Customization
        CommandCandidate(
            id: "boost-site",
            title: "Boost This Site\u{2026}",
            subtitle: "Inject custom CSS, JavaScript, or styling tweaks into active site",
            symbolName: "wand.and.stars",
            shortcut: "⌥⌘E",
            keywords: ["boost", "css", "javascript", "js", "style", "inject", "custom", "userscript"]
        ),
        CommandCandidate(
            id: "toggle-dark-mode",
            title: "Toggle Dark Mode for This Website",
            subtitle: "Darken page backgrounds and preserve image colors",
            symbolName: "moon.fill",
            shortcut: "⌥⌘D",
            keywords: ["dark", "mode", "theme", "night", "invert", "black"]
        ),

        CommandCandidate(
            id: "close-duplicate-tabs",
            title: "Close Duplicate Tabs",
            subtitle: "Keep one tab per address",
            symbolName: "rectangle.on.rectangle.slash",
            shortcut: "",
            keywords: ["duplicate", "close", "tabs", "tidy", "dedupe"]
        ),
        CommandCandidate(
            id: "sort-tabs-title",
            title: "Sort Tabs by Title",
            subtitle: "Sort tabs alphabetically",
            symbolName: "arrow.up.arrow.down",
            shortcut: "",
            keywords: ["sort", "tabs", "title", "order", "alphabetical"]
        ),
        CommandCandidate(
            id: "sort-tabs-domain",
            title: "Sort Tabs by Domain",
            subtitle: "Group tabs by site",
            symbolName: "arrow.up.arrow.down",
            shortcut: "",
            keywords: ["sort", "tabs", "domain", "site", "order", "group"]
        ),
        CommandCandidate(
            id: "sort-tabs-last-used",
            title: "Sort Tabs by Last Used",
            subtitle: "Most recently used tabs first",
            symbolName: "arrow.up.arrow.down",
            shortcut: "",
            keywords: ["sort", "tabs", "recent", "last used", "order"]
        ),
        CommandCandidate(
            id: "keyboard-shortcuts",
            title: "Keyboard Shortcuts",
            subtitle: "Every shortcut on one page",
            symbolName: "keyboard",
            shortcut: "⌘/",
            keywords: ["keyboard", "shortcuts", "cheat sheet", "keys", "help"]
        ),
        CommandCandidate(
            id: "print-page",
            title: "Print Page\u{2026}",
            subtitle: "Print the page with the standard print panel",
            symbolName: "printer",
            shortcut: "⌘P",
            keywords: ["print", "printer", "paper", "page setup"]
        ),
        CommandCandidate(
            id: "export-pdf",
            title: "Export Page as PDF\u{2026}",
            subtitle: "Save the whole page as a PDF file",
            symbolName: "doc.richtext",
            shortcut: "",
            keywords: ["pdf", "export", "save", "print", "document"]
        ),
        CommandCandidate(
            id: "view-source",
            title: "View Page Source",
            subtitle: "Open the page's HTML in a new tab, with line numbers",
            symbolName: "chevron.left.forwardslash.chevron.right",
            shortcut: "⌥⇧⌘U",
            keywords: ["source", "html", "markup", "code", "view source", "developer"]
        ),
        CommandCandidate(
            id: "copy-markdown-link",
            title: "Copy as Markdown Link",
            subtitle: "Copy [title](address) to the clipboard",
            symbolName: "text.badge.checkmark",
            shortcut: "",
            keywords: ["copy", "markdown", "link", "md", "clipboard", "share"]
        ),
        CommandCandidate(
            id: "copy-title-url",
            title: "Copy Title and URL",
            subtitle: "Copy the page title on one line and the address on the next",
            symbolName: "doc.on.clipboard",
            shortcut: "",
            keywords: ["copy", "title", "url", "address", "clipboard", "share"]
        ),
        CommandCandidate(
            id: "translate-page",
            title: "Translate Page",
            subtitle: "Translate active web page on-device (Private & Local)",
            symbolName: "translate",
            shortcut: "⌥⌘T",
            keywords: ["translate", "language", "translation", "local", "offline", "english", "french", "spanish"]
        ),
        CommandCandidate(
            id: "show-original-page",
            title: "Show Original Page",
            subtitle: "Restore original language of translated web page",
            symbolName: "arrow.uturn.backward",
            shortcut: nil,
            keywords: ["original", "untranslate", "restore", "source", "language"]
        ),

        // Developer Tools
        CommandCandidate(
            id: "show-web-inspector",
            title: "Show Web Inspector",
            subtitle: "Open developer tools and DOM inspector for active page",
            symbolName: "wrench.and.screwdriver",
            shortcut: "⌥⌘I",
            keywords: ["inspector", "develop", "dev", "devtools", "web inspector", "elements", "debug"]
        ),
        CommandCandidate(
            id: "show-js-console",
            title: "Show JavaScript Console",
            subtitle: "Open the JavaScript console for debugging scripts and errors",
            symbolName: "terminal",
            shortcut: "⌥⌘C",
            keywords: ["console", "javascript", "js", "log", "errors", "terminal", "debug"]
        ),
        CommandCandidate(
            id: "inspect-element",
            title: "Inspect Element",
            subtitle: "Inspect DOM elements and styles on the active page",
            symbolName: "cursorarrow.rays",
            shortcut: nil,
            keywords: ["inspect", "element", "dom", "html", "css", "picker"]
        ),
        CommandCandidate(
            id: "empty-caches",
            title: "Empty Caches",
            subtitle: "Clear web browser cache and reload resources freshly",
            symbolName: "trash",
            shortcut: "⌥⇧⌘E",
            keywords: ["cache", "empty", "clear", "flush", "reload"]
        ),

        // Screenshots & Page Capture
        CommandCandidate(
            id: "capture-visible-area",
            title: "Capture Visible Area",
            subtitle: "Save screenshot of visible page to Downloads",
            symbolName: "camera",
            shortcut: "⌥⇧⌘3",
            keywords: ["screenshot", "capture", "screen", "snapshot", "image", "save", "downloads"]
        ),
        CommandCandidate(
            id: "copy-visible-area",
            title: "Copy Visible Area to Clipboard",
            subtitle: "Copy screenshot of visible page directly to clipboard",
            symbolName: "doc.on.clipboard",
            shortcut: "⌃⇧⌘3",
            keywords: ["screenshot", "capture", "copy", "clipboard", "snapshot", "visible"]
        ),
        CommandCandidate(
            id: "capture-full-page",
            title: "Capture Full Page Screenshot",
            subtitle: "Save entire scrollable webpage as an image to Downloads",
            symbolName: "camera.viewfinder",
            shortcut: "⌥⇧⌘4",
            keywords: ["screenshot", "full page", "scroll", "capture", "whole page", "save", "downloads"]
        ),
        CommandCandidate(
            id: "copy-full-page",
            title: "Copy Full Page to Clipboard",
            subtitle: "Copy entire scrollable webpage image directly to clipboard",
            symbolName: "doc.on.clipboard.fill",
            shortcut: "⌃⇧⌘4",
            keywords: ["screenshot", "full page", "copy", "clipboard", "snapshot", "scroll"]
        ),

        // Mouse Gestures

        // Updates
        CommandCandidate(
            id: "check-for-updates",
            title: "Check for Updates…",
            subtitle: "Check for new versions of Kit",
            symbolName: "arrow.triangle.2.circlepath.circle",
            shortcut: nil,
            keywords: ["update", "version", "upgrade", "sparkle", "new", "check"]
        ),

        // Security / Lock
        CommandCandidate(
            id: "lock-browser",
            title: "Lock Browser",
            subtitle: "Lock Kit and require authentication",
            symbolName: "lock.shield.fill",
            shortcut: "⌃⌘L",
            keywords: ["lock", "protect", "master", "password", "touch id", "security", "privacy"]
        ),

    ]
}
