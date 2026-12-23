import Foundation
import Testing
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
