import AppKit
import Foundation
import Testing
import WebKit
@testable import Kylmora

@Suite("Modified web links", .serialized)
@MainActor
struct LinkTabTests {
    @Test("Modified link clicks leave the source intact and open exactly one new tab",
          arguments: [false, true])
    func modifiedLinkClick(targetsNewWindow: Bool) async throws {
        let source = try #require(URL(string: "https://source.invalid/reading"))
        let destination = try #require(URL(string: "https://destination.invalid/article"))
        for modifiers: NSEvent.ModifierFlags in [.command, .shift, [.command, .shift]] {
            let session = TestSession.make().0
            let origin = session.newTab(url: source)
            let later = session.newTab(select: false)
            let webView = origin.webView()
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                styleMask: [.titled], backing: .buffered, defer: false
            )
            window.contentView = webView
            defer { window.orderOut(nil) }
            let target = targetsNewWindow ? "target=\"_blank\"" : ""
            webView.loadSimulatedRequest(URLRequest(url: source), responseHTML: """
                <!doctype html>
                <a id="link" style="position:fixed;inset:0" href="\(destination.absoluteString)" \(target)>Article</a>
                """)
            for _ in 0..<100 {
                if (try? await webView.evaluateJavaScript("!!document.querySelector('#link')") as? Bool) == true {
                    break
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(try await webView.evaluateJavaScript("!!document.querySelector('#link')") as? Bool == true)

            let point = webView.convert(NSPoint(x: webView.bounds.midX, y: webView.bounds.midY), to: nil)
            let previousCount = session.activeSpace.tabs.count
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                    clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
                ))
                if type == .leftMouseDown {
                    webView.mouseDown(with: event)
                } else {
                    webView.mouseUp(with: event)
                }
            }
            for _ in 0..<100 where session.activeSpace.tabs.count == previousCount {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(session.activeSpace.tabs.count == previousCount + 1)
            let opened = try #require(session.activeSpace.tabs.first { $0.url == destination })
            #expect(opened !== origin)
            #expect(opened.url == destination)
            #expect(opened.identity == origin.identity)
            #expect(origin.url == source)
            #expect(session.activeTab === (modifiers.contains(.shift) ? opened : origin))
            let ids = session.activeSpace.tabs.suffix(3).map(\.id)
            #expect(ids == (modifiers.contains(.command) ? [origin.id, later.id, opened.id] : [origin.id, opened.id, later.id]))
        }
    }

    @Test("Plain clicks and non-web links use their normal destinations")
    func otherDestinations() throws {
        let link = try #require(URL(string: "https://destination.invalid/article"))
        for modifiers: NSEvent.ModifierFlags in [[], .option, [.option, .shift], [.option, .command], .control] {
            #expect(LinkTabDestination(url: link, modifiers: modifiers) == nil)
        }
        let email = try #require(URL(string: "mailto:reader@example.com"))
        #expect(LinkTabDestination(url: email, modifiers: .command) == nil)
    }
}
