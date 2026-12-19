import Foundation
import Testing
import WebKit
@testable import Kylmora

@Suite("YouTube captions to Note")
@MainActor
struct YouTubeCaptionsTests {
    private func video(_ json: String) throws -> YouTubeCaptions.Video {
        try JSONDecoder().decode(YouTubeCaptions.Video.self, from: Data(json.utf8))
    }

    private func track(_ name: String) -> String {
        #"[{"ext":"vtt","url":"https://y.test/vtt"},{"ext":"json3","url":"https://y.test/\#(name)"}]"#
    }

    @Test("English written by people wins, then the language that is spoken")
    func choosesTrack() throws {
        let both = try video("""
            {"title":"T","subtitles":{"en-GB":\(track("written")),"vi":\(track("vi"))},
             "automatic_captions":{"en-orig":\(track("auto"))}}
            """)
        #expect(both.captions?.lastPathComponent == "written")
        let automatic = try video("""
            {"title":"T","chapters":null,"subtitles":{"vi":\(track("vi"))},
             "automatic_captions":{"en":\(track("en")),"en-orig":\(track("auto"))}}
            """)
        #expect(automatic.captions?.lastPathComponent == "auto")
        let vietnamese = try video("""
            {"title":"T","subtitles":{"vi":\(track("written"))},
             "automatic_captions":{"en":\(track("en")),"vi-orig":\(track("auto"))}}
            """)
        #expect(vietnamese.captions?.lastPathComponent == "written")
        let dubbed = """
            "automatic_captions":{"de-orig":\(track("de")),"es-orig":\(track("es")),"en":\(track("translated"))
            """
        #expect(try video(#"{"title":"T","language":"en-US","# + dubbed + #","en-orig":"# + track("en") + "}}")
            .captions?.lastPathComponent == "en")
        #expect(try video(#"{"title":"T","language":"es","# + dubbed + "}}").captions?.lastPathComponent == "es")
        #expect(try video(#"{"title":"T","subtitles":{"live_chat":[{"ext":"json","url":"https://y.test/c"}]}}"#).captions == nil)
    }

    @Test("Words keep their times, and tags and sounds are dropped")
    func readsWords() {
        let words = YouTubeCaptions.words(in: Data(#"""
            {"events":[
              {"tStartMs":0,"dDurationMs":9000,"id":1},
              {"tStartMs":1000,"segs":[{"utf8":"Imagine"},{"utf8":" this.","tOffsetMs":640},{"utf8":" It","tOffsetMs":900},{"utf8":"'s","tOffsetMs":950}]},
              {"tStartMs":2000,"segs":[{"utf8":"\n"}]},
              {"tStartMs":3000,"segs":[{"utf8":"[Music] <i>which means</i>\na lot"}]}
            ]}
            """#.utf8))
        #expect(words.map(\.text) == ["Imagine", "this.", "It's", "which", "means", "a", "lot"])
        #expect(words.map(\.start) == [1, 1.64, 1.9, 3, 3, 3, 3])
        #expect(YouTubeCaptions.words(in: Data("<html>".utf8)).isEmpty)
    }

    @Test("Paragraphs end with a sentence, at a speaker and at a chapter")
    func paragraphs() throws {
        let sentence = "Here are ten words that make up one short sentence."
        let words = Array(repeating: sentence, count: 10).joined(separator: " ").split(separator: " ")
            .enumerated().map { YouTubeCaptions.Word(start: Double($0.offset), text: String($0.element)) }
        // Second 51 is a word into the sixth sentence, which takes the heading.
        let chapters = try video(#"{"title":"T","chapters":[{"start_time":0,"title":"One"},{"start_time":51,"title":"Two"}]}"#).chapters
        let blocks = YouTubeCaptions.markdown(words, chapters: try #require(chapters)).components(separatedBy: "\n\n")
        let half = Array(repeating: sentence, count: 5).joined(separator: " ")
        #expect(blocks == ["## One", half, "## Two", half])

        let long = YouTubeCaptions.markdown(words + words, chapters: []).components(separatedBy: "\n\n")
        #expect(long.count == 3 && long.allSatisfy { $0.hasSuffix("sentence.") })

        let unpunctuated = (0..<400).map { YouTubeCaptions.Word(start: Double($0), text: "word") }
        #expect(YouTubeCaptions.markdown(unpunctuated, chapters: []).components(separatedBy: "\n\n").count == 3)

        let speakers = ["-", "Hi.", ">>", "Hello.", ">>Bye."].map { YouTubeCaptions.Word(start: 0, text: $0) }
        #expect(YouTubeCaptions.markdown(speakers, chapters: []) == "Hi.\n\nHello.\n\nBye.")
    }

    @Test("The Add to Note button leads the action row and ignores page-script clicks")
    func button() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let messages = Messages()
        config.userContentController.addScriptMessageHandler(
            messages, contentWorld: .defaultClient, name: YouTubeCaptions.messageName
        )
        config.userContentController.addUserScript(WKUserScript(
            source: YouTubeLoopButton.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        view.loadSimulatedRequest(
            URLRequest(url: try #require(URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ"))), responseHTML: """
            <!doctype html><html dark>
            <div id="movie_player"><video class="html5-main-video"></video></div>
            <ytd-watch-metadata><div id="top-level-buttons"><button id="like">Like</button></div></ytd-watch-metadata>
            """)
        let ready = "!!document.getElementById('kylmora-youtube-note')"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let checks = try await view.callAsyncJavaScript("""
            const button = document.getElementById('kylmora-youtube-note');
            const placed = !button.previousElementSibling && button.nextElementSibling.id === 'kylmora-youtube-loop';
            button.click();
            history.replaceState(null, '', '/');
            document.dispatchEvent(new Event('yt-navigate-finish'));
            await new Promise(resolve => setTimeout(resolve, 20));
            return {placed, named: button.title === 'Add to Note', removed: !button.isConnected};
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Bool]
        #expect(checks == ["placed": true, "named": true, "removed": true])
        #expect(messages.received == 0)
    }

    /// Reads a real video, for checking against YouTube by hand.
    @Test("A live video", .enabled(if: ProcessInfo.processInfo.environment["KIT_LIVE_VIDEO"] != nil))
    func live() async throws {
        let env = ProcessInfo.processInfo.environment
        let url = try #require(env["KIT_LIVE_VIDEO"].flatMap(URL.init(string:)))
        let article = try await YouTubeCaptions.article(for: url)
        let (bilingual, outcome) = await NoteArticleTranslation.translate(article)
        print(outcome)
        let folder = URL(filePath: try #require(env["KIT_LIVE_OUTPUT"]), directoryHint: .isDirectory)
        print(try NoteArticleSaver(directory: folder).save(article: bilingual, url: url).path)
    }

    private final class Messages: NSObject, WKScriptMessageHandlerWithReply {
        var received = 0

        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
        ) async -> (Any?, String?) {
            received += 1
            return (nil, nil)
        }
    }
}
