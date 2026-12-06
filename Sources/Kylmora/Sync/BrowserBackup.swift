import Foundation

@MainActor
final class BrowserBackup {
    private let session: BrowserSession
    private let settings: Settings

    init(session: BrowserSession, settings: Settings = .shared) {
        self.session = session
        self.settings = settings
    }

    /// Exports the entire browser state as a standalone JSON backup file.
    func exportBackup(to url: URL) async throws {
        let archive = await buildCurrentArchive()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(archive)
        try data.write(to: url, options: [.atomic])
    }

    /// Imports browser state from a JSON backup file.
    func importBackup(from url: URL, mode: SyncMergePolicy.MergeMode) async throws {
        let data = try Data(contentsOf: url)
        let archive = try JSONDecoder().decode(SyncArchive.self, from: data)

        switch mode {
        case .replace:
            try await session.importBackupBookmarks(archive.bookmarks)
            session.replaceWithSnapshot(archive.session)
            restoreSearchSettings(from: archive)
            if let siteSettings = archive.siteSettings {
                SiteSettings.shared.update { state in
                    state = siteSettings
                }
            }
        case .merge:
            let local = await buildCurrentArchive()
            let (merged, _) = SyncMergePolicy.merge(
                local: local,
                remote: archive,
                syncOpenTabs: true,
                syncBookmarks: true,
                syncSiteSettings: true
            )
            try await session.importBackupBookmarks(merged.bookmarks)
            session.mergeSnapshot(merged.session, mergeTabs: true)
            restoreSearchSettings(from: merged)
            if let siteSettings = merged.siteSettings {
                SiteSettings.shared.update { state in
                    state = siteSettings
                }
            }
        }
    }

    private func restoreSearchSettings(from archive: SyncArchive) {
        if let engines = archive.customSearchEngines {
            settings.customSearchEngines = engines
        }
        if let engine = settings.searchEngines.first(where: { $0.id == archive.defaultSearchEngineID }) {
            settings.searchEngine = engine
        }
    }

    private func buildCurrentArchive() async -> SyncArchive {
        let sessionSnapshot = session.snapshot()
        let currentBookmarks = await session.allBookmarks()
        let syncBookmarks = currentBookmarks.map {
            SyncBookmark(url: $0.url, title: $0.title, folder: $0.folder, created: $0.created)
        }
        let siteSettings = SiteSettings.shared.state
        let searchEngines = settings.customSearchEngines

        return SyncArchive(
            version: SyncArchive.currentVersion,
            exportedAt: .now,
            session: sessionSnapshot,
            bookmarks: syncBookmarks,
            siteSettings: siteSettings,
            customSearchEngines: searchEngines,
            defaultSearchEngineID: settings.searchEngine.id
        )
    }
}
