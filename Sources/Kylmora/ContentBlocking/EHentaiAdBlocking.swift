/// Stops the ad loader and collapses its banner slots on e-hentai.org.
enum EHentaiAdBlocking {
    private static let hosts = ["e-hentai.org", "www.e-hentai.org"]
    private static let loader = #"script[src*="//adserver.juicyads.com/"], script[src*="//poweredby.jads.co/"]"#
    private static let slot = ":is(\(loader)) + ins[data-width][data-height]"

    static let rules = [#"adserver\.juicyads\.com"#, #"poweredby\.jads\.co"#].map { host in
        AdblockRuleConverter.Rule(
            urlFilter: "^https?://\(host)/",
            ifDomain: hosts, actionType: "block"
        )
    } + [
        AdblockRuleConverter.Rule(
            urlFilter: ".*", ifDomain: hosts, actionType: "css-display-none",
            selector: """
                \(slot),
                div:has(> \(slot)):not(:has(> :not(script, ins, iframe)))
                """
        ),
    ]
}
