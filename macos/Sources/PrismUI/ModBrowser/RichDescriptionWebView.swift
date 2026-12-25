import SwiftUI
import WebKit
import AppKit
import PrismCore

/// Renders Modrinth Markdown + embedded HTML (with remote `<img>`, badges, tables, headings)
/// and CurseForge HTML natively using `WKWebView` with transparent background and external link handling.
public struct RichDescriptionWebView: NSViewRepresentable {
    public let bodyText: String
    public let isHTML: Bool

    public init(bodyText: String, isHTML: Bool = false) {
        self.bodyText = bodyText
        self.isHTML = isHTML
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        loadHTML(into: webView, coordinator: context.coordinator)
        return webView
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
        loadHTML(into: webView, coordinator: context.coordinator)
    }

    private func loadHTML(into webView: WKWebView, coordinator: Coordinator) {
        let key = "\(isHTML)::\(bodyText)"
        guard coordinator.lastLoadedKey != key else { return }
        coordinator.lastLoadedKey = key
        let html = MarkdownHTMLConverter.renderDocument(body: bodyText, isHTML: isHTML)
        webView.loadHTMLString(html, baseURL: URL(string: "https://modrinth.com"))
    }

    public final class Coordinator: NSObject, WKNavigationDelegate {
        var lastLoadedKey: String = ""

        public func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               url.scheme == "http" || url.scheme == "https" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
