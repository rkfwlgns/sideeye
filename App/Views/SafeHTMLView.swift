import SwiftUI
import WebKit

/// Renders untrusted email HTML with everything dangerous turned off.
///
/// Layers of defense:
/// 1. JavaScript disabled for page content.
/// 2. A content rule list that blocks every network and file load (tracking pixels, remote CSS, fonts).
/// 3. A Content-Security-Policy meta tag as a second net.
/// 4. A non-persistent data store, so no cookies or storage survive.
/// 5. All navigation is cancelled; clicked links are handed to SwiftUI, which shows the real URL first.
///
/// If the block list can't be compiled, the HTML is not shown at all (fail closed).
struct SafeHTMLView: NSViewRepresentable {
    let html: String
    var onLinkActivated: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onLinkActivated: onLinkActivated) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.preferences.isFraudulentWebsiteWarningEnabled = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = true
        context.coordinator.load(html, into: webView)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onLinkActivated = onLinkActivated
        if context.coordinator.loadedHTML != html {
            context.coordinator.load(html, into: webView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var onLinkActivated: (URL) -> Void
        var loadedHTML: String?
        private var ruleListInstalled = false

        init(onLinkActivated: @escaping (URL) -> Void) {
            self.onLinkActivated = onLinkActivated
        }

        static let blockRules = """
        [
          {"trigger": {"url-filter": "^https?:"}, "action": {"type": "block"}},
          {"trigger": {"url-filter": "^wss?:"}, "action": {"type": "block"}},
          {"trigger": {"url-filter": "^ftp:"}, "action": {"type": "block"}},
          {"trigger": {"url-filter": "^file:"}, "action": {"type": "block"}}
        ]
        """

        static let csp = "default-src 'none'; style-src 'unsafe-inline'; img-src data: cid:; font-src data:; form-action 'none'; base-uri 'none'"

        func load(_ html: String, into webView: WKWebView) {
            loadedHTML = html
            Task { @MainActor in
                if !ruleListInstalled {
                    do {
                        let store: WKContentRuleListStore? = WKContentRuleListStore.default()
                        guard let store else { throw CocoaError(.featureUnsupported) }
                        let compiled: WKContentRuleList? = try await store.compileContentRuleList(
                            forIdentifier: "SideEyeBlockRemoteContent", encodedContentRuleList: Self.blockRules)
                        guard let list = compiled else { throw CocoaError(.featureUnsupported) }
                        webView.configuration.userContentController.add(list)
                        ruleListInstalled = true
                    } catch {
                        webView.loadHTMLString("<p style='font:13px -apple-system'>Formatted view is unavailable. Use Plain text.</p>", baseURL: nil)
                        return
                    }
                }
                webView.loadHTMLString(Self.wrap(html), baseURL: nil)
            }
        }

        static func wrap(_ html: String) -> String {
            """
            <!doctype html><html><head>
            <meta http-equiv="Content-Security-Policy" content="\(csp)">
            <meta name="color-scheme" content="light dark">
            <style>body{font:14px -apple-system,sans-serif;margin:16px;word-wrap:break-word} img{max-width:100%}</style>
            </head><body>\(html)</body></html>
            """
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            let url = navigationAction.request.url
            // The initial loadHTMLString navigation is about:blank. Everything else is blocked.
            if navigationAction.navigationType == .other, url == nil || url?.absoluteString == "about:blank" {
                return .allow
            }
            if navigationAction.navigationType == .linkActivated, let url,
               let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                onLinkActivated(url)
            }
            return .cancel
        }
    }
}
