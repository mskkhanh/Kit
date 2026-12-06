import AppKit
import Foundation
import Testing
@testable import Kylmora

private func temporaryDirectory() -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appending(path: "kylmora-sync-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite("Cross-Device Sync Models and Archiving")
struct SyncArchiveTests {
    @Test("SyncArchive serialises and deserialises without loss")
    func archiveRoundTrip() throws {
        let space = SessionSnapshot.Space(
            name: "Work",
            tabs: [
                SessionSnapshot.Tab(url: URL(string: "https://github.com")!, title: "GitHub"),
                SessionSnapshot.Tab(url: URL(string: "https://apple.com")!, title: "Apple")
            ],
            groups: [
                SessionSnapshot.Group(
                    id: UUID(),
                    name: "Projects",
                    tint: "#ff5500",
                    isCollapsed: false
                )
            ],
            pinnedSites: [
                SessionSnapshot.Pinned(id: UUID(), url: URL(string: "https://mail.google.com")!, title: "Mail")
            ]
        )
        let snapshot = SessionSnapshot(spaces: [space], activeSpaceIndex: 0)
        let bookmark = SyncBookmark(url: URL(string: "https://swift.org")!, title: "Swift", folder: "Dev")

        let archive = SyncArchive(
            version: 1,
            deviceID: UUID(),
            deviceName: "MacBook Pro",
            exportedAt: .now,
            session: snapshot,
            bookmarks: [bookmark]
        )

        let encoder = JSONEncoder()
        let data = try encoder.encode(archive)
        let decoded = try JSONDecoder().decode(SyncArchive.self, from: data)

        #expect(decoded.version == archive.version)
        #expect(decoded.deviceID == archive.deviceID)
        #expect(decoded.deviceName == archive.deviceName)
        #expect(decoded.session.spaces.count == 1)
        #expect(decoded.session.spaces.first?.name == "Work")
        #expect(decoded.session.spaces.first?.tabs.count == 2)
        #expect(decoded.session.spaces.first?.groups?.count == 1)
        #expect(decoded.session.spaces.first?.pinnedSites?.count == 1)
        #expect(decoded.bookmarks.count == 1)
        #expect(decoded.bookmarks.first?.url == URL(string: "https://swift.org")!)
    }
}

@Suite("Kit backup import")
@MainActor
struct BrowserBackupTests {
    @Test("Backup restores custom search with Replace and adds it with Merge",
          arguments: [SyncMergePolicy.MergeMode.replace, .merge])
    func restoresCustomSearch(mode: SyncMergePolicy.MergeMode) async throws {
        let session = TestSession.make().0
        let suite = "kylmora.backup.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        settings.searchEngine = .google
        let url = try #require(URL(string: "https://search.example/"))
        let engine = SearchEngine(id: "test-custom", name: "Search", queryTemplate: "https://search.example/?q={query}", homeURL: url)
        let archive = SyncArchive(session: session.snapshot(), customSearchEngines: [engine], defaultSearchEngineID: engine.id)
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let backupURL = directory.appending(path: "backup.json")
        try JSONEncoder().encode(archive).write(to: backupURL)

        try await BrowserBackup(session: session, settings: settings).importBackup(from: backupURL, mode: mode)

        #expect(settings.customSearchEngines == [engine])
        let expectedDefault = mode == .replace ? engine : .google
        #expect(settings.searchEngine == expectedDefault)
    }
}

@Suite("Sync Merging Policy")
struct SyncMergePolicyTests {
    @Test("Merging adds missing spaces and unifies pinned sites and folders")
    func mergeSpacesAndFolders() {
        let localSpace = SessionSnapshot.Space(
            name: "Personal",
            tabs: [SessionSnapshot.Tab(url: URL(string: "https://news.ycombinator.com")!, title: "HN")],
            pinnedSites: [SessionSnapshot.Pinned(id: UUID(), url: URL(string: "https://duckduckgo.com")!, title: "DDG")]
        )
        let localArchive = SyncArchive(
            session: SessionSnapshot(spaces: [localSpace], activeSpaceIndex: 0),
            bookmarks: [SyncBookmark(url: URL(string: "https://apple.com")!, title: "Apple")]
        )

        let remoteGroupID = UUID()
        let remoteSpacePersonal = SessionSnapshot.Space(
            name: "Personal",
            tabs: [SessionSnapshot.Tab(url: URL(string: "https://lobste.rs")!, title: "Lobsters")],
            groups: [SessionSnapshot.Group(id: remoteGroupID, name: "Reading", tint: "#007aff", isCollapsed: false)],
            pinnedSites: [SessionSnapshot.Pinned(id: UUID(), url: URL(string: "https://kagi.com")!, title: "Kagi")]
        )
        let remoteSpaceWork = SessionSnapshot.Space(
            name: "Work",
            tabs: [SessionSnapshot.Tab(url: URL(string: "https://github.com")!, title: "GitHub")]
        )
        let remoteArchive = SyncArchive(
            session: SessionSnapshot(spaces: [remoteSpacePersonal, remoteSpaceWork], activeSpaceIndex: 0),
            bookmarks: [SyncBookmark(url: URL(string: "https://github.com")!, title: "GitHub")]
        )

        let (merged, summary) = SyncMergePolicy.merge(
            local: localArchive,
            remote: remoteArchive,
            syncOpenTabs: true,
            syncBookmarks: true,
            syncSiteSettings: true
        )

        #expect(summary.addedSpaces == 1) // Work
        #expect(summary.addedGroups == 1) // Reading
        #expect(summary.addedPinnedSites == 1) // Kagi
        #expect(summary.addedTabs == 2) // Lobsters in Personal, GitHub in Work
        #expect(summary.addedBookmarks == 1) // GitHub bookmark

        #expect(merged.session.spaces.count == 2)
        let mergedPersonal = merged.session.spaces.first { $0.name == "Personal" }!
        #expect(mergedPersonal.tabs.count == 2)
        #expect(mergedPersonal.groups?.count == 1)
        #expect(mergedPersonal.pinnedSites?.count == 2)
        #expect(merged.bookmarks.count == 2)
    }

    @Test("When open tabs sync is disabled, only spaces, pins, and groups are synced")
    func mergeWithoutOpenTabs() {
        let localSpace = SessionSnapshot.Space(name: "Personal", tabs: [
            SessionSnapshot.Tab(url: URL(string: "https://example.com/1")!, title: "1")
        ])
        let localArchive = SyncArchive(session: SessionSnapshot(spaces: [localSpace], activeSpaceIndex: 0))

        let remoteSpace = SessionSnapshot.Space(
            name: "Personal",
            tabs: [SessionSnapshot.Tab(url: URL(string: "https://example.com/2")!, title: "2")],
            pinnedSites: [SessionSnapshot.Pinned(id: UUID(), url: URL(string: "https://pinned.com")!, title: "Pin")]
        )
        let remoteNewSpace = SessionSnapshot.Space(
            name: "Research",
            tabs: [SessionSnapshot.Tab(url: URL(string: "https://example.com/3")!, title: "3")]
        )
        let remoteArchive = SyncArchive(session: SessionSnapshot(spaces: [remoteSpace, remoteNewSpace], activeSpaceIndex: 0))

        let (merged, summary) = SyncMergePolicy.merge(
            local: localArchive,
            remote: remoteArchive,
            syncOpenTabs: false,
            syncBookmarks: true,
            syncSiteSettings: true
        )

        #expect(summary.addedSpaces == 1)
        #expect(summary.addedTabs == 0) // No open tabs added
        #expect(summary.addedPinnedSites == 1)

        let personal = merged.session.spaces.first { $0.name == "Personal" }!
        #expect(personal.tabs.count == 1)
        #expect(personal.tabs.first?.url == URL(string: "https://example.com/1")!)
        #expect(personal.pinnedSites?.count == 1)

        let research = merged.session.spaces.first { $0.name == "Research" }!
        #expect(research.tabs.isEmpty)
    }
}
