/// Centers profile and cover photos in Zalo's image viewer.
///
/// Zalo makes the photo's full-height box an absolute child of a centering
/// flexbox. WebKit places that box from the middle of the viewer before its
/// height is known, which pushes the photo half a screen down.
enum ZaloImageViewer {
    static let styleID = "kylmora-zalo-image-viewer"
    static let css = """
    .media-viewer .social-image.image-box > .img-center-box.social-image { position: relative !important; }
    """

    static let source = """
    (() => {
        if (location.hostname !== 'chat.zalo.me') return;
        const style = document.createElement('style');
        style.id = '\(styleID)';
        style.textContent = `\(css)`;
        (document.head || document.documentElement).appendChild(style);
    })();
    """
}
