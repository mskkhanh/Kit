# Kit

Kit is a native macOS browser built with Swift, AppKit, and the system WebKit. It keeps the address field in the active tab and uses a single main window. [Kylmora upstream](https://github.com/kylmora/kylmora)

## Install and update

Kit requires macOS 14 or later. To build it from source, install the Swift 6 command-line tools.

```sh
git clone https://github.com/mskkhanh/Kit.git
cd Kit
make bundle
```

Copy `build/Kylmora.app` to Applications and name it `Kit.app`. To update a source build, rebuild it from the latest checkout. Settings ▸ About links to the published releases. [Kit Releases](https://github.com/mskkhanh/Kit/releases)

## Browse and take notes

- Press ⌘T for the native start page. Drag bookmark icons to reorder them or open a recent visit from History.
- Press ⌘K or ⌘L to search, open an address, or find a tab, bookmark or browser command. Press ⌘/ for shortcuts.
- Use Reader mode for articles, ⌘F to find text, and ⌘= or ⌘− to zoom. Kit supports inline PDFs, page translation on macOS 15 and later, and per-site dark mode and blocking controls.
- Press ⌘⇧N for **Add to Note** to save an article or a PDF with selectable text as Markdown. Select text and press ⌘H to add a quote. Configure Vietnamese translation under **Settings ▸ Browsing ▸ Add to Note**.
- Kit restores tabs on launch and loads restored pages when you select their tabs. Inactive tabs can sleep to free memory. Content-blocking filters update independently of the app.

## Data

Kit retains its bundle identifier, `com.kylmora.Kylmora`. Its Application Support directory holds the session, history, bookmarks, download list and site settings. WebKit manages website data, and saved passwords use the macOS Keychain. Use **File ▸ Export Browser Data** to save tabs, bookmarks and site rules to a local JSON file.

Add to Note saves Markdown in the folder you choose under `~/Documents/khanh`.

## Development

```sh
make run       # Build and open Kit
make test      # Run the test suite
make size      # Report the release bundle size
```

The Swift package links Apple system frameworks and has no package dependencies. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Kit is licensed under [Apache 2.0](LICENSE). See [NOTICE](NOTICE) for upstream attribution.
