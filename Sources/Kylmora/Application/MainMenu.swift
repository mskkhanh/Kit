import AppKit

/// Builds the application menu bar in code.
///
/// Without an Xcode project there is no MainMenu.nib. Building it here also
/// keeps it honest: an item exists only when something is wired behind it.
@MainActor
enum MainMenu {
    /// The Bookmarks and History submenus are filled by their delegates when
    /// they open, so their contents are never stale.
    static func build(
        bookmarks: NSMenuDelegate,
        history: NSMenuDelegate,
        tabs: NSMenuDelegate,
        pinnedSites: NSMenuDelegate,
        spaces _: NSMenuDelegate? = nil
    ) -> NSMenu {
        let root = NSMenu()
        root.addItem(appMenuItem())
        root.addItem(fileMenuItem())
        root.addItem(editMenuItem())
        root.addItem(viewMenuItem(tabs: tabs, pinnedSites: pinnedSites))
        if Settings.shared.showDevelopMenu {
            root.addItem(developMenuItem())
        }
        root.addItem(dynamicMenuItem(titled: "Bookmarks", delegate: bookmarks))
        root.addItem(dynamicMenuItem(titled: "History", delegate: history))
        root.addItem(windowMenuItem())
        root.addItem(submenu("Help", [
            item("Keyboard Shortcuts", #selector(BrowserWindowController.showShortcutCheatSheet(_:)), "/"),
            .separator(),
            // Kylmora sends nothing on its own, so these are the whole of how
            // we ever hear that something is wrong. They belong in the menu
            // macOS has taught people to open when they are stuck.
            item("Report a Problem\u{2026}", #selector(AppDelegate.reportAProblem(_:))),
            item("Suggest a Feature\u{2026}", #selector(AppDelegate.suggestAFeature(_:))),
            item("Contact Support\u{2026}", #selector(AppDelegate.contactSupport(_:))),
            .separator(),
            item("Issues on GitHub", #selector(AppDelegate.openIssues(_:))),
            item("Report a Security Issue\u{2026}", #selector(AppDelegate.reportSecurityIssue(_:))),
            .separator(),
            item("\(appName) Website", #selector(AppDelegate.openWebsite(_:)))
        ]))
        ShortcutManager.shared.apply(to: root)
        return root
    }

    private static func dynamicMenuItem(titled title: String, delegate: NSMenuDelegate) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        menu.delegate = delegate
        if let storedItems = delegate as? StoredItemsMenu {
            // Install shortcuts before the first opening of the submenu.
            storedItems.addCommands(to: menu)
        } else {
            menu.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
        }
        item.submenu = menu
        return item
    }

    private static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Kit"
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        items.forEach { menu.addItem($0) }
        item.submenu = menu
        return item
    }

    private static func item(
        _ title: String,
        _ action: Selector?,
        _ key: String = "",
        modifiers: NSEvent.ModifierFlags = .command,
        hidden: Bool = false
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.isHidden = hidden
        return item
    }

    private static func representedItem(
        _ title: String,
        _ action: Selector?,
        _ representedObject: Any?,
        _ key: String = "",
        modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let it = item(title, action, key, modifiers: modifiers)
        it.representedObject = representedObject
        return it
    }

    private static func appMenuItem() -> NSMenuItem {
        submenu(appName, [
            item("About \(appName)", #selector(AppDelegate.showAbout(_:))),
            item("Check for Updates\u{2026}", #selector(AppDelegate.checkForUpdates(_:))),
            .separator(),
            item("Settings\u{2026}", #selector(AppDelegate.showSettings(_:)), ","),
            .separator(),
            item("Lock \(appName)", #selector(AppDelegate.lockBrowser(_:)), "l",
                 modifiers: [.command, .control]),
            .separator(),
            item("Hide Kit", #selector(AppDelegate.quoteSelectionOrHide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h",
                 modifiers: [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q")
        ])
    }

    private static func fileMenuItem() -> NSMenuItem {
        submenu("File", [
            item("New Tab", #selector(BrowserWindowController.newTab(_:)), "t"),
            item("Pin / Unpin Tab", #selector(BrowserWindowController.togglePinActiveTab(_:)), "p",
                 modifiers: [.command, .shift]),
            item("Duplicate Tab", #selector(BrowserWindowController.duplicateActiveTab(_:)), "d",
                 modifiers: [.command, .shift, .option]),
            item("Reopen Closed Tab", #selector(BrowserWindowController.reopenClosedTab(_:)), "t",
                 modifiers: [.command, .shift]),
            item("Close Tab", #selector(BrowserWindowController.closeTab(_:)), "w"),
            item("Close All Tabs", #selector(BrowserWindowController.closeAllTabsInCurrentSpace(_:)), "w",
                 modifiers: [.command, .shift, .option]),
            item("Close Duplicate Tabs", #selector(BrowserWindowController.closeDuplicateTabs(_:))),
            submenu("Sort Tabs By", [
                item("Title", #selector(BrowserWindowController.sortTabsByTitle(_:))),
                item("Domain", #selector(BrowserWindowController.sortTabsByDomain(_:))),
                item("Last Used", #selector(BrowserWindowController.sortTabsByLastUsed(_:)))
            ]),
            .separator(),
            item("Page Setup\u{2026}", #selector(BrowserWindowController.runPageSetup(_:))),
            item("Print\u{2026}", #selector(BrowserWindowController.printPage(_:)), "p"),
            item("Export as PDF\u{2026}", #selector(BrowserWindowController.exportPageAsPDF(_:))),
            .separator(),
            .separator(),
            submenu("Capture Screenshot", [
                item("Capture Visible Area", #selector(BrowserWindowController.captureVisibleArea(_:)), "3",
                     modifiers: [.command, .shift, .option]),
                item("Copy Visible Area to Clipboard", #selector(BrowserWindowController.copyVisibleAreaToClipboard(_:)), "3",
                     modifiers: [.command, .shift, .control]),
                .separator(),
                item("Capture Full Page", #selector(BrowserWindowController.captureFullPage(_:)), "4",
                     modifiers: [.command, .shift, .option]),
                item("Copy Full Page to Clipboard", #selector(BrowserWindowController.copyFullPageToClipboard(_:)), "4",
                     modifiers: [.command, .shift, .control]),
                .separator(),
            ]),
            .separator(),
            item("Export Browser Data\u{2026}", #selector(AppDelegate.exportBackup(_:))),
            item("Import Browser Data\u{2026}", #selector(AppDelegate.importBackup(_:))),
            item("Import From Browser\u{2026}", #selector(AppDelegate.importFromBrowser(_:))),
            .separator(),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w", modifiers: [.command, .shift])
        ])
    }

    private static func editMenuItem() -> NSMenuItem {
        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", modifiers: [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Copy URL", #selector(BrowserWindowController.copyCurrentURL(_:)), "c",
                 modifiers: [.command, .shift]),
            item("Copy as Markdown Link", #selector(BrowserWindowController.copyMarkdownLink(_:))),
            item("Copy Title and URL", #selector(BrowserWindowController.copyTitleAndURL(_:))),
            item("Add Quote to Note", #selector(AppDelegate.addQuoteToNote(_:))),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            spellingMenuItem(),
            .separator(),
            item("Find\u{2026}", #selector(BrowserWindowController.performFind(_:)), "f"),
            item("Find Next", #selector(BrowserWindowController.findNext(_:)), "g"),
            item("Find Previous", #selector(BrowserWindowController.findPrevious(_:)), "g",
                 modifiers: [.command, .shift])
        ])
    }

    /// The standard Spelling and Grammar submenu. These selectors are the ones
    /// AppKit's text system and WKWebView already answer on the responder chain,
    /// and AppKit ticks the toggles itself from the spell checker's state -- so
    /// this is the real, working control for spell checking in editable web
    /// content (a Settings toggle cannot drive WKWebView's per-field checking).
    private static func spellingMenuItem() -> NSMenuItem {
        submenu("Spelling and Grammar", [
            item("Show Spelling and Grammar", Selector(("showGuessPanel:")), ":"),
            item("Check Document Now", Selector(("checkSpelling:")), ";"),
            .separator(),
            item("Check Spelling While Typing", Selector(("toggleContinuousSpellChecking:")), ""),
            item("Check Grammar With Spelling", Selector(("toggleGrammarChecking:")), ""),
            item("Correct Spelling Automatically", Selector(("toggleAutomaticSpellingCorrection:")), "")
        ])
    }

    private static func viewMenuItem(
        tabs: NSMenuDelegate,
        pinnedSites: NSMenuDelegate
    ) -> NSMenuItem {
        var items: [NSMenuItem] = [
            item("Command Palette\u{2026}", #selector(BrowserWindowController.openCommandBar(_:)), "k"),
            item("Open Location\u{2026}", #selector(BrowserWindowController.openLocation(_:)), "l"),
            item("Reload Page", #selector(BrowserWindowController.reloadPage(_:)), "r"),
            item("Stop Loading", #selector(BrowserWindowController.stopLoading(_:)), "."),
            .separator(),
            item("Back", #selector(BrowserWindowController.goBack(_:)), "["),
            item("Forward", #selector(BrowserWindowController.goForward(_:)), "]"),
            .separator(),
            .separator(),
            .separator(),
            item("Next Tab", #selector(BrowserWindowController.selectNextTab(_:)), "\u{F703}",
                 modifiers: [.command, .option]),
            item("Previous Tab", #selector(BrowserWindowController.selectPreviousTab(_:)), "\u{F702}",
                 modifiers: [.command, .option]),
            .separator()
        ]

        items += [
            dynamicMenuItem(titled: "Tabs", delegate: tabs),
            dynamicMenuItem(titled: "Pinned Sites", delegate: pinnedSites)
        ]

        items += [
            .separator(),
            .separator(),
            item("Downloads", #selector(AppDelegate.showDownloads(_:)), "l",
                 modifiers: [.command, .option]),
            item("Archive", #selector(BrowserWindowController.toggleArchive(_:)), "a",
                 modifiers: [.command, .option, .shift]),
            item("Zen Mode (Hide All UI)",
                 #selector(BrowserWindowController.toggleZenMode(_:)), "z",
                 modifiers: [.command, .control]),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f",
                 modifiers: [.command, .control]),
            .separator(),
            item("Block Element on Page\u{2026}",
                 #selector(BrowserWindowController.startElementPickerFromMenu(_:)), "b",
                 modifiers: [.command, .option]),
            item("Toggle Content Blocking on This Site",
                 #selector(BrowserWindowController.toggleContentBlockingFromMenu(_:)), ""),
            .separator(),
            item("Boost This Site\u{2026}",
                 #selector(BrowserWindowController.openBoostEditorFromMenu(_:)), "e",
                 modifiers: [.command, .option]),
            item("Toggle Dark Mode for This Website",
                 #selector(BrowserWindowController.toggleDarkModeFromMenu(_:)), "d",
                 modifiers: [.command, .option]),
            .separator(),
            item("Translate Page\u{2026}",
                 #selector(BrowserWindowController.toggleTranslationPopover(_:)), "t",
                 modifiers: [.command, .option]),
            item("Show Original Page",
                 #selector(BrowserWindowController.restoreOriginalActivePage(_:)), ""),
            item("View Page Source", #selector(BrowserWindowController.viewPageSource(_:)), "u",
                 modifiers: [.command, .option, .shift]),
            item("Picture in Picture",
                 #selector(BrowserWindowController.togglePictureInPicture(_:)), "p",
                 modifiers: [.command, .option]),
            item("Mute Tab",
                 #selector(BrowserWindowController.toggleMuteActiveTab(_:)), "m",
                 modifiers: [.command, .option]),
            .separator(),
            item("Enter / Exit Reader Mode",
                 #selector(BrowserWindowController.toggleReaderMode(_:)), "r",
                 modifiers: [.command, .shift]),
            item("Add to Reading List",
                 #selector(BrowserWindowController.addToReadingList(_:)), "d",
                 modifiers: [.command, .shift]),
            item("Show Reading List\u{2026}",
                 #selector(BrowserWindowController.toggleReadingListPopover(_:)), "l",
                 modifiers: [.command, .shift, .option]),
        ]

        return submenu("View", items)
    }

    private static func developMenuItem() -> NSMenuItem {
        let items: [NSMenuItem] = [
            item("Show Web Inspector",
                 #selector(BrowserWindowController.showWebInspector(_:)), "i",
                 modifiers: [.command, .option]),
            item("Show JavaScript Console",
                 #selector(BrowserWindowController.showJavaScriptConsole(_:)), "c",
                 modifiers: [.command, .option]),
            item("Inspect Element",
                 #selector(BrowserWindowController.inspectElement(_:)), ""),
            .separator(),
            item("Empty Caches\u{2026}",
                 #selector(BrowserWindowController.emptyCaches(_:)), "e",
                 modifiers: [.command, .option, .shift]),
        ]
        return submenu("Develop", items)
    }

    private static func windowMenuItem() -> NSMenuItem {
        let menuItem = submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            .separator(),
            // Shift, not Option: Option-Command-U is Unsplit, and two items on
            // one key means the second never fires.
        ])
        NSApp.windowsMenu = menuItem.submenu
        return menuItem
    }
}
