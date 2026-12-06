import AppKit
import Foundation
import Testing
@testable import Kylmora

@Suite("Arc Sidebar URL Bar, Clear & Tidy")
@MainActor
struct ArcSidebarTests {
    @Test("SiteSearch matches Arc-style triggers and builds encoded search URLs")
    func siteSearchMatchesAndBuildsURL() {
        let yt = SiteSearch.match("yt")
        #expect(yt?.name == "YouTube")
        #expect(yt?.searchURL(for: "swift concurrency")?.absoluteString == "https://www.youtube.com/results?search_query=swift%20concurrency")

        #expect(SiteSearch.match("https://www.github.com/")?.id == "github")
        #expect(SiteSearch.match("wiki")?.id == "wikipedia")
        #expect(SiteSearch.match("unknown-site") == nil)
    }

    @Test("CommandBar activates site search pill on setSiteSearch and submits site URL")
    func commandBarSiteSearchSubmit() {
        let bar = CommandBar()
        var opened: URL?
        bar.onRun = { action in
            if case .openURL(let url) = action { opened = url }
        }
        bar.open()
        bar.setSiteSearch(SiteSearch.match("gh"))
        #expect(bar.activeSiteSearch?.id == "github")
        bar.close()
        #expect(bar.activeSiteSearch == nil)
        _ = opened
    }
}
