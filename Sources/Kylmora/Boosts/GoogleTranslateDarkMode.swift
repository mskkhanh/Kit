/// Keeps the translator's own controls and layout on black surfaces.
enum GoogleTranslateDarkMode {
    static let css = """
    @layer kylmora-translate-dark-mode {
        :root {
            color-scheme: dark !important;
            --kit-translate-text: #e8eaed;
            --kit-translate-secondary: #bdc1c6;
            --kit-translate-border: #5f6368;
            --kit-translate-pane-border: #303236;
            --kit-translate-accent: #8ab4f8;
        }

        :root, body, #gb, .ccvoYb,
        .rm1UF, .QcsUad, textarea[jsname="BJE2fc"], .U0xwnf button, .VlPnLc .ySES5 {
            background-color: #000 !important;
            color: var(--kit-translate-text) !important;
        }

        /* The translation-mode strip and both scrollable language strips. */
        .U0xwnf::after, .X4DQ0::after {
            background: none !important;
        }

        .U0xwnf button, .VlPnLc .ySES5 {
            border-color: var(--kit-translate-border) !important;
        }
        .rm1UF {
            border-color: var(--kit-translate-pane-border) !important;
        }
        .rm1UF:focus-within {
            border-color: #495260 !important;
        }
        .QcsUad {
            box-shadow: inset 0 0 0 1px var(--kit-translate-pane-border) !important;
        }

        .U0xwnf button:is(.GyPTPe, [aria-selected="true"], [aria-pressed="true"]),
        .EO28P [role="tab"][aria-selected="true"] {
            color: var(--kit-translate-accent) !important;
            border-color: var(--kit-translate-accent) !important;
        }
        .U0xwnf button [jsname="V67aGc"], .EO28P [role="tab"] [jsname="V67aGc"] {
            color: inherit !important;
        }
        .EO28P [role="tab"]:not([aria-selected="true"]) {
            color: var(--kit-translate-text) !important;
        }
        .QcsUad :is(.ryNqvb, [jsname="W297wb"]) {
            color: var(--kit-translate-text) !important;
        }
        .FqSPb, .VlPnLc .TcXXXb, textarea[jsname="BJE2fc"]::placeholder {
            color: var(--kit-translate-secondary) !important;
        }
        textarea[jsname="BJE2fc"] {
            caret-color: var(--kit-translate-text) !important;
        }

        :is(#gb, .EO28P, .rm1UF, .QcsUad) :is(button, [role="button"]) svg,
        :is(.rm1UF, .QcsUad) button [jsname="V67aGc"],
        .VlPnLc .TYVfy {
            color: var(--kit-translate-secondary) !important;
        }
        .U0xwnf button svg {
            color: var(--kit-translate-accent) !important;
        }
        :is(.EO28P, .rm1UF, .QcsUad) button:is(:disabled, [aria-disabled="true"]) svg {
            color: #8b9096 !important;
        }
        :is(#gb, .EO28P, .rm1UF, .QcsUad, .U0xwnf, .VlPnLc)
            :is(button, [role="button"], .mqNsCe) svg:not([fill="none"]),
        :is(#gb, .EO28P, .rm1UF, .QcsUad, .U0xwnf, .VlPnLc)
            :is(button, [role="button"], .mqNsCe) svg [fill]:not([fill="none"]) {
            fill: currentColor !important;
        }
    }
    """
}
