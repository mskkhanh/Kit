/// Blocks the ad loader and collapses the reserved banner space on 16k.club.
enum SixteenKAdBlocking {
    private static let hosts = ["16k.club", "www.16k.club"]

    static let rules = [
        AdblockRuleConverter.Rule(
            urlFilter: #"^https?://poweredby\.jads\.co/js/jads\.js"#,
            resourceTypes: ["script"], ifDomain: hosts, actionType: "block"
        ),
        AdblockRuleConverter.Rule(
            urlFilter: ".*", ifDomain: hosts, actionType: "css-display-none",
            selector: """
                #custad, ins:is([id="1038233"], [id="1038337"]),
                div:has(> ins:is([id="1038233"], [id="1038337"]):only-child)
                """
        ),
    ]
}
