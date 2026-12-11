/// Google Search's light and dark layouts both need black search surfaces.
enum GoogleSearchDarkMode {
    static let css = """
        :root, body {
            color-scheme: dark !important;
            background: #000 !important;
            color: #e8eaed !important;
            --xhUGwc: #000 !important;
            --EpFNW: #000 !important;
            --XKMDxc: #000 !important;
            --aYn2S: #000 !important;
            --COEmY: #e8eaed !important;
            --YLNNHc: #e8eaed !important;
            --Xqboce: #e8eaed !important;
            --IXoxUe: #bdc1c6 !important;
            --bbQxAb: #bdc1c6 !important;
            --JKqx2: #8ab4f8 !important;
            --gm3-sys-color-background: #000 !important;
            --gm3-sys-color-on-surface: #e8eaed !important;
        }

        #gb, #footer, #fbar, #searchform, #sfcnt, #appbar, #top_nav,
        #cnt, #rcnt, #search, .sfbg, .o3j99, .c93Gbe, .uU7dJb, .cOl4Id,
        .KP7LCb, .Hz1zDc, .lE72Gc, .N4Jf1d, .UreNlf, [role="contentinfo"] {
            background-color: #000 !important;
            border-color: #303336 !important;
            color: #e8eaed !important;
        }

        .vA9HTb.MDvRSc, .vDOt8c.oy7Apc {
            background-color: #000 !important;
            color: #8ab4f8 !important;
        }

        /* Current search UI and the older input/table layout. */
        form[action="/search"], #sf, #qdClwb, .bz1lBb,
        .RNNXgb, .SDkEP, .dRYYxd, .ywK6Rd, .plR5qb, .bvUkz,
        .aajZCb, .UUbT9, .erkvQe, .OBMEnb,
        input[name="q"], textarea[name="q"], [role="combobox"],
        [role="listbox"], [role="option"], #gac_scont,
        .gac_m, .gac_a, .gac_b, .gac_c, .gac_d, .gac_e,
        .gssb_c, .gssb_e, .gssb_m, .gssb_a, .gssb_i {
            background-color: #000 !important;
            border-color: #303336 !important;
            color: #e8eaed !important;
        }

        input.lst, #sf {
            outline: 1px solid #303336;
        }

        .RNNXgb textarea[name="q"] {
            border-bottom-color: #000 !important;
        }

        #gb .gb_C, #st-toggle {
            color: #e8eaed !important;
        }

        #gb .gb_C svg {
            fill: currentColor !important;
        }

        .aajZCb :is(.wM6W7d, .wM6W7d *, .WggQGd),
        .gac_m :is(td, span, b, em, strong),
        .gssb_m :is(td, span, b, em, strong) {
            color: #e8eaed !important;
        }

        [role="option"]:hover, [role="option"][aria-selected="true"],
        .gac_m tr:hover, .gssb_m tr:hover, .gssb_i {
            box-shadow: inset 0 0 0 1px #5f6368 !important;
        }

        .lsbb, input:is([name="btnG"], [name="btnK"], [name="btnI"]) {
            background-color: #000 !important;
            border-color: #5f6368 !important;
            color: #e8eaed !important;
        }

        #search a h3, #search a:link, #footer a, #fbar a, #gog a,
        .gac_m a, .gssb_m a {
            color: #8ab4f8 !important;
        }

        #search a:visited h3, #search a:visited {
            color: #d7aefb !important;
        }

        /* AI Mode: black side rail and composer, no shadow or gray strip. */
        .qEn1od, .ho072b, .lfsUlf, .sSuaFc {
            background-color: #000 !important;
            border-color: #303336 !important;
        }

        .G8GJkb {
            background-color: #000 !important;
            border-color: #303336 !important;
            box-shadow: none !important;
        }

        .d4HWzd::before, .d4HWzd::after {
            box-shadow: none !important;
        }

        .Zze5V {
            background: linear-gradient(transparent, #000 30px, #000) !important;
            box-shadow: none !important;
        }

        .y4VEUd, .t0ITR {
            background-color: transparent !important;
            box-shadow: none !important;
        }

        img#hplogo[src*="googlelogo_color_white_background_272x92dp.png"] {
            content: url("/images/branding/googlelogo/2x/googlelogo_color_272x92dp.png");
        }

        /* This GIF has an opaque matte baked into its outer margin. */
        img#hplogo[src*="/seasonal-holidays-2026-6753651837111024"] {
            clip-path: inset(5.25% round 7% / 17.5%) !important;
        }
        """
}
