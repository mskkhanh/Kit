import Foundation
import Testing
import WebKit
@testable import Kylmora

@Suite("Posts from Note")
@MainActor
struct NotePostInboxTests {
    private func request(_ url: String, version: Int = 1, hint: String? = nil) throws -> Data {
        var fields: [String: Any] = ["version": version, "url": url]
        fields["hint"] = hint
        return try JSONSerialization.data(withJSONObject: fields)
    }

    @Test("Only X's own posting page is accepted")
    func acceptsOnlyTheIntentPage() throws {
        let address = "https://x.com/intent/post?text=Ch%C3%A0o%20%26%20h%E1%BB%8Fi%0A%23a"
        let post = try #require(NotePostInbox.post(from: request(address, hint: "Bấm ⌘V để dán hình")))
        #expect(post.url.absoluteString == address)
        #expect(post.hint == "Bấm ⌘V để dán hình")
        #expect(try NotePostInbox.post(from: request("https://x.com/intent/post"))?.hint == nil)
        for refused in [
            "http://x.com/intent/post", "https://x.com/home", "https://x.com/intent/post/../../home",
            "https://x.com.other.test/intent/post", "https://other.test/intent/post",
            "https://user@x.com/intent/post", "https://x.com:8443/intent/post", "javascript:alert(1)",
        ] {
            #expect(try NotePostInbox.post(from: request(refused)) == nil, "\(refused)")
        }
        #expect(try NotePostInbox.post(from: request(address, version: 2)) == nil)
        #expect(NotePostInbox.post(from: Data("{broken".utf8)) == nil)
    }

    @Test("A reel opens Facebook's own page with the film, which only Facebook gets, and once")
    func reelOffersItsFilm() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "kit-reel-\(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let film = folder.appending(path: "Ghi chú.mp4")
        try Data("film".utf8).write(to: film)
        try Data("text".utf8).write(to: folder.appending(path: "notes.txt"))
        func reel(_ path: String, version: Int = 1) throws -> NotePostInbox.Post? {
            NotePostInbox.reel(from: try JSONSerialization.data(withJSONObject: ["version": version, "video": path]))
        }
        #expect(try reel(folder.appending(path: "gone.mp4").path) == nil)
        #expect(try reel(folder.appending(path: "notes.txt").path) == nil)
        #expect(try reel("Ghi chú.mp4") == nil)
        #expect(try reel(film.path, version: 2) == nil)

        let post = try #require(try reel(film.path))
        #expect(post.url.absoluteString == "https://www.facebook.com/reels/create")
        let (session, _) = TestSession.make()
        let tab = session.newTab(url: post.url, select: false, posting: post)
        #expect(tab.hasPostingPass(for: post.url))
        #expect(!tab.hasPostingPass(for: URL(string: "https://x.com/")!))
        let offer = try #require(tab.videoOffer)
        var given: [URL] = []
        for other in ["https://facebook.com.other.test/", "https://other.test/", "http://www.facebook.com/", "https://x.com/"] {
            #expect(!offer.answer(URL(string: other)) { given += $0 ?? [] }, "\(other)")
        }
        #expect(offer.answer(post.url) { given += $0 ?? [] })
        #expect(!offer.answer(post.url) { given += $0 ?? [] })
        #expect(given.map(\.path) == [film.path])
        #expect(session.newTab(url: post.url, select: false).videoOffer == nil)
    }

    @Test("X's button waits for a film on its way, once, and the page always gets an answer")
    func xWaitsForItsFilm() async throws {
        let page = URL(string: "https://x.com/intent/post?text=a")!
        let film = FileManager.default.temporaryDirectory.appending(path: "kit-x-\(UUID()).mp4")
        try Data("film".utf8).write(to: film)
        defer { try? FileManager.default.removeItem(at: film) }
        let (session, _) = TestSession.make()
        var told: [String] = []
        session.showToast = { told.append($0.message) }
        func open(_ fields: [String: Any]) throws -> VideoOffer? {
            let data = try JSONSerialization.data(withJSONObject: fields.merging(["version": 1, "url": page.absoluteString]) { $1 })
            let post = try #require(NotePostInbox.post(from: data))
            return session.newTab(url: post.url, select: false, posting: post).videoOffer
        }
        var answers: [[URL]?] = []
        let press = { (offer: VideoOffer) in offer.answer(page) { answers.append($0) } }

        // From a Note that does not know about films.
        #expect(try open([:]) == nil)

        // Pressed too early: held, then given the film, then the usual panel.
        let early = try #require(try open(["note": "a", "awaitsVideo": true]))
        #expect(press(early) && answers.isEmpty && told.count == 1)
        #expect(early.arrive(film))
        #expect(answers == [[film]])
        #expect(!press(early))

        // Pressed twice: he wants to choose himself. The first request is answered with nothing.
        answers = []
        let twice = try #require(try open(["note": "b", "awaitsVideo": true]))
        #expect(press(twice) && !press(twice) && answers == [nil])
        #expect(!twice.arrive(film) && press(twice))

        // Closed or waited in vain.
        answers = []
        let closed = try #require(try open(["note": "c", "awaitsVideo": true]))
        #expect(press(closed))
        closed.cancel()
        #expect(answers == [nil])
        let slow = VideoOffer(hosts: Tab.postingHosts, isExpected: true, patience: 0.05)
        var gaveUp = false
        slow.onGiveUp = { gaveUp = true }
        #expect(press(slow))
        for _ in 0..<250 where !gaveUp { try await Task.sleep(for: .milliseconds(20)) }
        #expect(gaveUp && answers == [nil, nil] && !press(slow))
        #expect(!VideoOffer(hosts: Tab.postingHosts, video: film, ends: .now).answer(page) { _ in })

        // The film finds the post of its own note only, and one X cannot take is told.
        answers = []
        let mine = try #require(try open(["note": "d", "awaitsVideo": true]))
        let other = try #require(try open(["note": "e", "awaitsVideo": true]))
        #expect(press(mine) && press(other))
        let reel = try #require(NotePostInbox.reel(from: try JSONSerialization.data(
            withJSONObject: ["version": 1, "video": film.path, "note": "d"])))
        await session.bringVideoToX(reel)?.value
        #expect(answers == [nil] && other.isWaiting)
        #expect(told.last?.contains("chỉ có chữ") == true)
        other.cancel()
    }

    @Test("A real page gets the film from its own file button, once the film is done")
    func aPageGetsTheFilm() async throws {
        let film = FileManager.default.temporaryDirectory.appending(path: "kit-page-\(UUID()).mp4")
        try Data("film".utf8).write(to: film)
        defer { try? FileManager.default.removeItem(at: film) }
        let page = URL(string: "https://x.com/intent/post")!
        let (session, _) = TestSession.make()
        let post = NotePostInbox.Post(url: page, hint: nil, note: "a", awaitsVideo: true)
        let tab = session.newTab(url: URL(string: "about:blank")!, select: false, posting: post)
        defer { tab.discard() }
        let offer = try #require(tab.videoOffer)
        let webView = try #require(tab.webViewForPresentation())
        // Nothing is asked of x.com: the page is written here and only has its origin.
        webView.loadHTMLString("<input type=file accept='image/png,video/mp4'>", baseURL: page)
        func value(_ script: String) async throws -> String { try await webView.evaluateJavaScript(script) as? String ?? "" }
        func wait(for script: String, _ expected: String) async throws {
            for _ in 0..<500 {
                if (try? await value(script)) == expected { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            Issue.record("\(script) never was \(expected)")
        }
        try await wait(for: "document.querySelector('input') ? location.origin : ''", "https://x.com")
        _ = try await value("document.querySelector('input').click(); ''")
        for _ in 0..<500 where !offer.isWaiting { try await Task.sleep(for: .milliseconds(20)) }
        #expect(offer.isWaiting)
        #expect(offer.arrive(film))
        try await wait(for: "document.querySelector('input').files[0]?.name ?? ''", film.lastPathComponent)
    }

    @Test("X's limits for an account that does not pay")
    func limitsOfX() {
        #expect(VideoOffer.problemOnX(seconds: 140, bytes: 512 * 1_048_576) == nil)
        #expect(VideoOffer.problemOnX(seconds: 141, bytes: 1)?.contains("140 giây") == true)
        #expect(VideoOffer.problemOnX(seconds: 9, bytes: 513 * 1_048_576)?.contains("512 MB") == true)
        #expect(VideoOffer.problemOnX(seconds: nil, bytes: 1) != nil)
    }

    @Test("A request opens once, an old or bad one is dropped, and other files are left alone")
    func opensEachRequestOnce() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "kit-inbox-\(UUID())/inbox", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: folder.deletingLastPathComponent()) }
        var opened: [String] = []
        let inbox = NotePostInbox(directory: folder) { opened.append($0.url.query() ?? "") }
        inbox.start()
        defer { inbox.stop() }
        let mode = try files.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)

        try request("https://x.com/intent/post?text=one")
            .write(to: folder.appending(path: "a.post"), options: .atomic)
        for _ in 0..<250 where opened.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(opened == ["text=one"])

        let old = folder.appending(path: "old.post")
        try request("https://x.com/intent/post?text=old").write(to: folder.appending(path: "old.part"))
        try files.setAttributes([.modificationDate: Date.now.addingTimeInterval(-121)],
                                ofItemAtPath: folder.appending(path: "old.part").path)
        try files.moveItem(at: folder.appending(path: "old.part"), to: old)
        try Data("{".utf8).write(to: folder.appending(path: "bad.post"))
        try Data("{".utf8).write(to: folder.appending(path: "notes.tmp"))
        inbox.openWaitingPosts()
        inbox.openWaitingPosts()
        #expect(opened == ["text=one"])
        #expect(try files.contentsOfDirectory(atPath: folder.path) == ["notes.tmp"])
    }
}
