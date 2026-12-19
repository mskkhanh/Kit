import Foundation
import Testing
@testable import Kylmora

@Suite("Bookmark order")
@MainActor
struct BookmarkOrderTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("kit-bookmark-order-\(UUID().uuidString).sqlite")
    }

    private func hosts(_ bookmarks: [Bookmark]) -> [String] {
        bookmarks.map { $0.url.host() ?? "" }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    @Test("A moved bookmark keeps its place after a relaunch, and new ones go to the end")
    func moveSurvivesRelaunch() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let database = try BrowserDatabase(path: file)
        for name in ["a", "b", "c", "d"] {
            try await database.addBookmark(url: URL(string: "https://\(name).example/")!, title: name)
        }
        #expect(hosts(try await database.bookmarks()) == ["a.example", "b.example", "c.example", "d.example"])

        try await database.moveBookmark(url: URL(string: "https://d.example/")!, toIndex: 0)
        try await database.moveBookmark(url: URL(string: "https://a.example/")!, toIndex: 2)
        let expected = ["d.example", "b.example", "a.example", "c.example"]
        #expect(hosts(try await database.bookmarks()) == expected)
        #expect(hosts(try await database.bookmarkLibrary().bookmarks) == expected)

        // Clamped to the ends of the list, and a bookmark that is not there is left alone.
        try await database.moveBookmark(url: URL(string: "https://c.example/")!, toIndex: 99)
        try await database.moveBookmark(url: URL(string: "https://missing.example/")!, toIndex: 0)
        #expect(hosts(try await database.bookmarks()) == ["d.example", "b.example", "a.example", "c.example"])

        // A new bookmark, and one saved again, follow the rest.
        try await database.addBookmark(url: URL(string: "https://e.example/")!, title: "e")
        try await database.saveBookmark(url: URL(string: "https://b.example/")!, title: "b", folder: "")
        #expect(hosts(try await database.bookmarks()) == ["d.example", "b.example", "a.example", "c.example", "e.example"])

        let reopened = try BrowserDatabase(path: file)
        #expect(hosts(try await reopened.bookmarks()) == ["d.example", "b.example", "a.example", "c.example", "e.example"])
    }

    @Test("Moving a bookmark in the session updates its list and what is saved")
    func sessionMove() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let database = try BrowserDatabase(path: file)
        for name in ["a", "b", "c"] {
            try await database.addBookmark(url: URL(string: "https://\(name).example/")!, title: name)
        }
        let defaults = try #require(UserDefaults(suiteName: "kit-bookmark-order-\(UUID())"))
        let session = BrowserSession(database: database, sessionStore: TestSession.make().1, settings: Settings(defaults: defaults))
        try await waitUntil { session.bookmarks.count == 3 }
        #expect(hosts(session.bookmarks) == ["a.example", "b.example", "c.example"])

        try await session.moveBookmark(session.bookmarks[2], toIndex: 0)
        #expect(hosts(session.bookmarks) == ["c.example", "a.example", "b.example"])
        #expect(hosts(try await BrowserDatabase(path: file).bookmarks()) == ["c.example", "a.example", "b.example"])
    }

    @Test("A database from before positions lists its bookmarks newest first, as it did")
    func migratesExistingOrder() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            let legacy = try SQLiteDatabase(path: file.path(percentEncoded: false))
            try legacy.execute("""
                CREATE TABLE bookmarks (
                    id         INTEGER PRIMARY KEY AUTOINCREMENT,
                    url        TEXT NOT NULL UNIQUE,
                    title      TEXT NOT NULL DEFAULT '',
                    created_at REAL NOT NULL,
                    folder     TEXT NOT NULL DEFAULT '',
                    tags       TEXT NOT NULL DEFAULT ''
                );
                INSERT INTO bookmarks (url, title, created_at) VALUES
                    ('https://old1.example/', 'Old 1', 100),
                    ('https://old2.example/', 'Old 2', 300),
                    ('https://old3.example/', 'Old 3', 200);
                """)
        }

        let database = try BrowserDatabase(path: file)
        #expect(hosts(try await database.bookmarks()) == ["old2.example", "old3.example", "old1.example"])

        try await database.addBookmark(url: URL(string: "https://new.example/")!, title: "New")
        #expect(hosts(try await database.bookmarks()) == ["old2.example", "old3.example", "old1.example", "new.example"])
    }
}
