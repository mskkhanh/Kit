import Foundation
import Testing
import WebKit
@testable import Kylmora

@Suite("Zalo image viewer")
@MainActor
struct ZaloImageViewerTests {
    @Test("A profile photo that loads late is centered")
    func centersProfilePhoto() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(
            source: SiteBehaviourScripts.documentStart, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800), configuration: configuration)
        // The viewer's markup and the rules of Zalo's own that place the photo.
        webView.loadHTMLString("""
        <!doctype html><style>
        body { margin: 0 }
        .media-viewer { display: flex; height: 800px }
        .media-viewer__body__left { display: flex; flex-direction: column; position: relative; justify-content: center; width: 100% }
        .mediaViewerMain { display: flex; justify-content: center; align-items: center; width: 100%; height: 100%; overflow: hidden }
        .image-box { position: relative; display: flex; justify-content: center; align-items: center;
                     margin: auto; width: inherit; height: inherit; overflow: hidden }
        .image-box > * { position: absolute }
        .img-center-box { display: flex; align-items: center; justify-content: center; overflow: hidden }
        .img-center-box.social-image { width: 100%; height: 100% }
        </style>
        <div class="media-viewer"><div class="media-viewer__body__left"><div class="mediaViewerMain"><div class="image-box social-image">
        <div class="img-center-box social-image"><img id="photo"></div></div></div></div></div>
        """, baseURL: URL(string: "https://chat.zalo.me/"))
        for _ in 0..<200 {
            if !webView.isLoading { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let top = try await webView.callAsyncJavaScript("""
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 400;
        photo.getBoundingClientRect();
        photo.src = canvas.toDataURL();
        await photo.decode();
        // WebKit misplaces the photo on the next layout, not the one that sizes it.
        photo.getBoundingClientRect();
        document.body.style.width = '900px';
        return photo.getBoundingClientRect().top;
        """, contentWorld: .page) as? Double
        #expect(top == 200)
    }
}
