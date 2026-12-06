# Kit

Kit is a native macOS browser built with Swift, AppKit, and the system WebKit. It is based on [Kylmora](https://github.com/kylmora/kylmora).

- **Compact Tabs** places the address field inside the selected tab. Click anywhere on another tab to switch to it.
- The Downloads button lives at the right end of the toolbar.
- **Dark browsing** keeps a site's own dark theme and applies a fallback to light pages.
- The app icon is a simple K on a charcoal background.

## Contents

- [Install](#install)
- [Features](#features)
- [Requirements](#requirements)
- [Building from source](#building-from-source)
- [Project layout](#project-layout)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Contributing](#contributing)
- [Performance](#performance)
- [Where data lives](#where-data-lives)
- [Updates](#updates)
- [Name and icon](#name-and-icon)
- [License](#license)

## Install

Build Kit from source on macOS 14 or later with a Swift 6 toolchain.

```sh
git clone https://github.com/mskkhanh/Kit.git
cd Kit
make bundle
```

Drag the bundle from `build/Kylmora.app` into Applications and name it `Kit.app`. The bundle displays **Kit** on macOS.

## Features

### Compact toolbar

- Tabs share a single toolbar. The selected tab contains the address field.
  Drag tabs to reorder them.
- Zen mode hides the toolbar. Audio can continue playing when you switch tabs.

### Tabs

- Tabs load when opened. Background tabs sleep after an idle period and under
  memory pressure. Older tabs can be archived on a schedule and restored via
  View → Archive.
- Right-click a tab to pin, mute, lock, reload, duplicate, sleep or archive it.
- Close duplicates, sort by title, domain or last use, and reopen closed tabs.

### Getting around

- The command palette (⌘K or ⌘L) ranks open tabs, history, bookmarks,
  commands and searches together as you type.
- Search engines with keywords and custom engines from any site's search box:
  `g cats`, `!g cats` and `cats !g` all search the engine whose keyword is `g`.
- New tabs open on a native start page: pinned and most visited
  sites as tiles, recently closed tabs and the unread reading list, drawn in
  the window with nothing fetched. The search engine's page or a homepage are
  the other choices.
- History with omnibox completion ranked by how often and how recently you
  visited. Search history by page title or address. Bookmarks with folders and
  tags, a bookmarks bar per Space, and a reading list with offline copies.
- Navigate back and forward with trackpad swipes. Customize keyboard shortcuts,
  including chords such as ⌘K then T, and view them with ⌘/.

### Pages

- Reader mode with a per-site option to open supported articles in Reader.
- Page translation with Apple's on-device model (macOS 15 and later). The text
  never leaves the Mac, and the page updates as each part comes back.
- Open PDFs inline in WebKit or download them automatically on selected sites.
- Print and Page Setup through WebKit's own pagination, Export as PDF, View
  Page Source with line numbers, Copy as Markdown Link, Copy Title and URL.
- Capture screenshots of the visible area or the whole page to a file or the clipboard.
- Boosts: your own CSS and JavaScript per site, and a universal dark mode.
  Picture in Picture and a native player are available for supported videos.
- Find in page with match marks on the scrollbar, zoom per site, JSON
  documents shown formatted, custom fonts and a minimum font size.

### Content blocking and privacy

- Content blocking through WebKit's own content rule lists, fed by EasyList,
  EasyPrivacy, the cookie-banner lists and uBlock Origin's filters, fetched
  anonymously and on by default. Add your own lists and rules, pick an element
  on a page to block, and switch blocking off for one site.
- Cookie banners rejected automatically. Tracking parameters stripped from
  links. Hostile page behaviour undone: text made selectable, the right-click
  menu given back, the clipboard shielded.
- Anti-fingerprinting: canvas, WebGL and audio noise, hardware masking,
  randomised per Space. A custom user agent, globally, per Space or per site.
- Twenty-nine per-site settings, each with a default and per-site exceptions:
  Reader, auto-play, zoom, pop-ups, notifications, downloads, camera,
  microphone, screen sharing, location, content blockers, tracking
  prevention, cookies, JavaScript, web fonts, images, clipboard reading,
  referrer, certificate checks, user agent, compatibility mode, external
  apps, Picture in Picture, tab sleeping, forget when closed, native video
  player, anti-fingerprinting, hostile-behaviour protection, PDF documents.
- Website data manager, clear on quit with an allow-list, scheduled history
  and cookie removal, a RAM-only cache mode, a reset, and local crash reports
  you decide about. Touch ID or a master password can lock the browser.
- Encrypted DNS: Kylmora writes a system configuration profile for
  Cloudflare, Quad9, Google, AdGuard or a custom resolver, because page loads
  use the Mac's own DNS and only a profile can switch that to DNS over HTTPS.
  An HTTP or SOCKS proxy can be set globally or per Space.
- Favicons are fetched anonymously outside every Space, so the request
  carries no cookies and no identity. The address bar shows the page you are
  actually looking at, never a navigation that has not committed.

### Passwords and forms

- Kit stores the logins it saves in the macOS Keychain. It can offer to save
  and fill those logins, submit forms, and require Touch ID before filling.
- Open the macOS Passwords app from Settings ▸ Passwords.
- AutoFill for names, addresses and contact details from saved identities,
  and for payment cards whose numbers live in the Keychain: filled only on
  secure pages, after Touch ID, never submitted, and the security code is
  never stored.

### Site notifications, backup and import

- **Web notifications:** a page that calls `Notification` or a service
  worker's `showNotification` gets a real macOS notification, and clicking it
  comes back to the tab that sent it -- switching Space if need be. WebKit
  defines the API in a `WKWebView` and attaches nothing behind it, so Kylmora
  provides both the API and the delivery. Per-site, from the Websites pane. See
  [docs/web-notifications.md](docs/web-notifications.md).
- Export and import tabs, bookmarks and site rules in a local JSON backup.
- Import supported browser data from Safari, Chrome, Edge, Brave and Firefox.

## Requirements

- macOS 14 (Sonoma) or later, for per-Space `WKWebsiteDataStore`. Page
  translation requires macOS 15.
- To build: a Swift 6 toolchain. **Xcode is not required.** The Command Line
  Tools are enough (`xcode-select --install`).

## Building from source

Everything goes through the `Makefile`:

```sh
make run      # build, bundle and launch build/Kylmora.app
make bundle   # build the app bundle without launching
make pkg      # wrap the bundle in an installer package (after make bundle)
make test     # run the unit test suite
make size     # report the release bundle size
make measure  # launch and report launch time, memory and bundle size
```

There are no dependencies to fetch first; the project links only Apple system
frameworks. Releases are cut by CI from a `vX.Y.Z` tag, which becomes the
app's version.

## Project layout

```
Sources/Kylmora/
├── Application/      App delegate, menus, launch and updates
├── Window/           The single main window and its chrome
├── UI/               Chrome views: command bar, rows, tab bar, toolbar layout, styling
├── Tabs/             Tab model, lazy web views, suspension, archiving
├── Spaces/           Spaces, looks, window borders, theme files
├── StartPage/        The native new-tab page
├── Session/          The in-memory browser model and change notifications
├── Storage/          Session JSON, SQLite history/bookmarks, app paths
├── Web/              WebKit environment, navigation, error pages, printing
├── Passwords/        Keychain logins, identity and card autofill
├── Downloads/        Download manager, list, destinations
├── Folders/          Tab groups
├── ContentBlocking/  Filter lists compiled to WebKit content rules, element picker
├── Sites/            Per-site settings and the scripts that enforce them
├── Sync/             Local backups and merge
├── Screenshot/       Page screenshot capture
├── Translation/      Apple's on-device translation, driven from AppKit
├── Shortcuts/        Customisable shortcuts, chords, the cheat sheet
├── Settings/         The Settings window and its panes
└── ...               Reader, Boosts, Security, Network and Gestures
Tests/KylmoraTests/   The swift-testing suite
Tools/                make-icon.py, measure.sh and notarize.sh
```

## Keyboard shortcuts

The defaults. Every one can be changed in Settings ▸ Shortcuts, and ⌘/ lists
them all.

| Shortcut | Action |
|---|---|
| Cmd-K or Cmd-L | Command palette |
| Cmd-T | New tab |
| Cmd-W | Close tab |
| Cmd-Shift-T | Reopen closed tab |
| Cmd-R | Reload |
| Cmd-. | Stop loading |
| Cmd-F | Find in page |
| Cmd-G / Cmd-Shift-G | Find next / previous |
| Cmd-P | Print |
| Cmd-D | Add or remove a bookmark |
| Cmd-Shift-D | Add to reading list |
| Cmd-Shift-R | Reader mode |
| Cmd-Opt-T | Translate page |
| Cmd-Opt-L | Downloads |
| Cmd-[ / Cmd-] | Back / forward |
| Cmd-Opt-Right / Left | Next / previous tab |
| Cmd-Opt-Down / Up | Next / previous Space |
| Cmd-1 … Cmd-9 | Select tab by position, 9 being the last |
| Ctrl-Cmd-Z | Zen mode |
| Ctrl-Cmd-F | Full screen |
| Cmd-Opt-Shift-3 / 4 | Capture visible area / full page |
| Cmd-Opt-Shift-U | View page source |
| Cmd-/ | Keyboard shortcuts cheat sheet |
| Cmd-, | Settings |

## Contributing

Contributions of every kind are welcome: bug reports, feature ideas,
documentation, tests and code. The short version:

1. Read the [Contributing guide](CONTRIBUTING.md) and the
   [Code of Conduct](CODE_OF_CONDUCT.md).
2. For anything non-trivial, open an issue first to agree on the approach.
3. Fork, branch off `main`, make your change, and keep `make test` green.
4. Open a pull request describing what you changed and why.

New here? Issues labelled **`good first issue`** are a friendly starting point.
The full guide covers setup, the project's code-style principles (Swift 6 strict
concurrency, system frameworks only, no "fake" UI), and the review process.
What is not built yet is in [docs/roadmap.md](docs/roadmap.md), and where
Kylmora stands against the nearest comparable browser -- what has been
closed, and what this engine simply cannot do -- is in
[docs/competitive-gap-status.md](docs/competitive-gap-status.md).

## Performance

Measured with `make measure` on 2026-09-19 against v0.1.63, Apple silicon,
macOS 26.6. Memory is physical footprint, the number Activity Monitor shows.

**Memory here is the whole browser**, not Kylmora's process: the UI process plus
every WebKit process working for it. Pages render in WebKit content, network and
GPU processes that are XPC services parented to launchd, so quoting Kylmora's own
process reports a fraction of what the browser costs. It is a true number that
gives a false impression, and a reader with Activity Monitor open will say so.
`make measure` attributes those services by the client bundle id each one writes
into its own cache and temp directory, which is exact rather than inferred.

| Metric | Value |
|---|---|
| Universal download | 6.1 MB, installs to 12.2 MB |
| Apple-silicon-only download | 3.1 MB, installs to 5.8 MB |
| Bundled frameworks, package dependencies | 0, 0 |
| Window on screen, warm | 0.62 s |
| Whole browser, one tab | 99 MB |
| Whole browser, 31 tabs restored, one shown | 502 MB |
| Kylmora's own process in that state | 66 MB |
| Whole browser, 5 Reddit tabs all opened | 1,783 MB |
| The same 5 tabs after a restart, one shown | 479 MB |

The last two rows are the point. A live page costs about what it costs in Safari,
because it is the same engine; Kylmora cannot make a page cheaper. What it does
is decline to pay for tabs nobody has looked at: a restored tab has no web view
until it is shown, which is the whole difference between 1,783 MB and 479 MB.
The app's own log states it directly, `tabs=31 loaded=1`.

Most of the time before the window is the system loading the binary and the
frameworks it links. Sync, live folders, timers, housekeeping and the update
check start only after the window has drawn.

An earlier version of this table quoted a 5.2 MB bundle, which was the
Apple-silicon slice rather than the build the download button hands you, and
38 MB and 58 MB for the browser process, which excluded the pages. Both are
corrected above rather than quietly restated. Figures not re-measured on
2026-09-19 have been dropped instead of carried forward.

## Where data lives

Everything is keyed by the bundle identifier, `com.kylmora.Kylmora`, under
`~/Library/Application Support/com.kylmora.Kylmora/`:

- `session.json` — tabs and each tab's saved interaction state
- `browser.sqlite` — history and bookmarks
- `downloads.json` — the downloads list, capped at 100 rows
- `site-settings.json`,
  `shortcuts.json`, `boosts.json`, `autofill.json` — settings in JSON format
- `filter-lists/`, `Favicons/`, `Updates/`, `CrashReports/` — caches and packages

Logins and card numbers are in the login Keychain, not in any file here.
Every Space after the first keeps its website data in
`~/Library/WebKit/com.kylmora.Kylmora/WebsiteData/<uuid>/`, managed by WebKit;
the first Space uses WebKit's default store. Downloaded files go to
`~/Downloads` or the folder a Space chooses. Preferences live in `UserDefaults`
under `com.kylmora.Kylmora`.

## Updates

Kit checks [its own releases](https://github.com/mskkhanh/Kit/releases). To update a source build, pull the latest code and build the bundle again.

## Name and icon

`Tools/make-icon.py` renders the K mark on a charcoal rounded square and builds the macOS icon.

## License

Licensed under the [Apache License 2.0](LICENSE). By contributing, you agree that
your contributions will be licensed under it as well.
