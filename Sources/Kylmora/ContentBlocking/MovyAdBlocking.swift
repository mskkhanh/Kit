/// Stops Movy's ad loaders before they can insert overlays or open other tabs.
enum MovyAdBlocking {
    private static let hosts = ["movy.sx", "www.movy.sx"]

    // The first loader changes its downstream host over time. Match its
    // entry point and the separate script that delivers sandboxed ad frames.
    private static let loaders = [
        #"^https?://(www\.)?vidy\.st/scripts/movy\.js"#,
        #"^https?://ym\.doomsarchaic\.com/"#,
    ]

    private static let fakeVerificationFrame = #"""
        iframe[sandbox~="allow-popups"][srcdoc*="Enter the code from the email" i][srcdoc*="Your verification code:" i][srcdoc*="not a robot" i]:not([srcdoc*="<form" i])
        """#

    static let rules = loaders.map {
        AdblockRuleConverter.Rule(urlFilter: $0, resourceTypes: ["script"], ifDomain: hosts, actionType: "block")
    } + [
        AdblockRuleConverter.Rule(
            urlFilter: ".*", ifDomain: hosts, actionType: "css-display-none",
            selector: "\(fakeVerificationFrame), div:has(> \(fakeVerificationFrame):only-child)"
        ),
    ]
}
