/// Page-specific colors for content that needs a stable Dark Mode style.
enum SiteDarkModeOverrides {
    static let genk = """
    @layer kylmora-site-dark-mode {
        html:not([data-kylmora-reader]) :is(
            a.gknews_title[href], .knswli-title a[href], .kscliw-title a[href],
            .ksclili-title a[href], .klwfnswn-title a[href]
        ) {
            color: #93c5fd !important;
            /* Keep page transitions from restarting while Smart Dark Mode samples colors. */
            transition-property: none !important;
        }
        html:not([data-kylmora-reader]) h1.kbwc-title {
            color: #e5e7eb !important;
        }
    }
    """

    static let psycNet = """
    @layer kylmora-site-dark-mode {
        html:not([data-kylmora-reader]) .logo-container pnlogo path.cls-1 {
            fill: #e5e7eb !important;
        }
        html:not([data-kylmora-reader]) .logo-container img.apa-logo[src$="/apa-logo.svg"] {
            filter: invert(1) hue-rotate(180deg) !important;
        }
    }
    """

    static let x = """
    @layer kylmora-site-dark-mode {
        html:not([data-kylmora-reader]) :is(
            [data-testid="SideNav_NewTweet_Button"],
            header[role="banner"] a:is([href="/compose/post"], [href="/compose/tweet"])
        ) {
            background-color: #000 !important;
            box-shadow: inset 0 0 0 1px #4b5158 !important;
            color: #e5e7eb !important;
            transition-property: none !important;

            &:is(:hover, :active, :focus-visible) {
                background-color: #191b1e !important;
            }
            & :is(div, span, svg) {
                color: inherit !important;
            }
        }
    }
    """
}
