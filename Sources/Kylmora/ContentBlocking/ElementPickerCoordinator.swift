import AppKit
import Foundation
import WebKit

/// Coordinates the interactive Element Picker between WebKit and Kylmora.
///
/// Registers a message handler in `.defaultClient` world, injects the picker
/// script on demand, receives confirmed cosmetic rules, adds them to
/// `ContentBlocker`, and presents feedback to the user.
@MainActor
final class ElementPickerCoordinator: NSObject {
    static let shared = ElementPickerCoordinator()

    static let handlerName = "elementPicker"

    private let blocker: ContentBlocker

    init(blocker: ContentBlocker = .shared) {
        self.blocker = blocker
        super.init()
    }

    /// Registers the message handler in the configuration's content controller.
    func attach(_ controller: WKUserContentController) {
        controller.removeScriptMessageHandler(forName: Self.handlerName, contentWorld: .defaultClient)
        controller.addScriptMessageHandler(self, contentWorld: .defaultClient, name: Self.handlerName)
        controller.addUserScript(WKUserScript(
            source: HiddenElementRule.documentScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
    }

    static func canPick(on url: URL?) -> Bool {
        url?.scheme == "https" || url?.scheme == "http"
    }

    /// Launches interactive element picking mode in the provided web view.
    func startPicking(in webView: WKWebView?) {
        guard let webView, Self.canPick(on: webView.url) else { return }
        webView.evaluateJavaScript(ElementPickerScript.script, in: nil, in: .defaultClient) { _ in }
    }
}

extension ElementPickerCoordinator: WKScriptMessageHandlerWithReply {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard message.name == Self.handlerName,
              message.frameInfo.isMainFrame,
              let url = message.frameInfo.request.url,
              let host = url.host(),
              url.scheme == "https" || url.scheme == "http",
              let dict = message.body as? [String: Any],
              let action = dict["action"] as? String
        else { return (nil, nil) }

        switch action {
        case "loadRules":
            return (blocker.hiddenElementPayload(for: url), nil)
        case "createRule":
            guard let selector = dict["selector"] as? String,
                  let rule = HiddenElementRule(line: "\(host)##\(selector)") else {
                return (nil, "This selector cannot be saved.")
            }
            let description = message.webView?.configuration.websiteDataStore.isPersistent == true
                ? dict["description"] as? String ?? "" : ""
            blocker.addHiddenElement(rule, description: description)

            // Deliver feedback toast to the window hosting this web view
            if let window = message.webView?.window?.windowController as? BrowserWindowController {
                window.session.showToast?(
                    Toast(
                        symbolName: "target",
                        message: "Hidden: \(blocker.description(for: rule))",
                        identity: "element-picker-\(UUID().uuidString)"
                    )
                )
            }
            return (blocker.hiddenElementPayload(for: url), nil)
        default:
            return (nil, nil)
        }
    }
}
