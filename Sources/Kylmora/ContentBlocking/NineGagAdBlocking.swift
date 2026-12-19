/// Stops Taboola everywhere and collapses 9GAG's ad slots, which fill with
/// Taboola "Sponsored" boxes in the feed, the right column and under posts.
enum NineGagAdBlocking {
    private static let hosts = ["9gag.com", "www.9gag.com", "m.9gag.com"]

    static let rules = [#"taboola\.com"#, #"taboolasyndication\.com"#].map { host in
        AdblockRuleConverter.Rule(urlFilter: #"^https?://([^/]+\.)?"# + host + "/", actionType: "block")
    } + [
        AdblockRuleConverter.Rule(
            urlFilter: ".*", ifDomain: hosts, actionType: "css-display-none",
            selector: """
                .block-ad, .inline-ad-container, [id^="jsid-ad-container"],
                [id^="taboola-"], .trc_related_container
                """
        ),
    ]
}
