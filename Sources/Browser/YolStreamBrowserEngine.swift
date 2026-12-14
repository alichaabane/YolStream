import Foundation
import UIKit
import WebKit

/// Owns the single WKWebView and reports rendering state. It does not decide
/// whether a surface is authorized; that is YolStreamBrowserFeature's job.
@MainActor
final class YolStreamBrowserEngine: NSObject, BrowserRendering, WKNavigationDelegate {
    weak var delegate: (any BrowserRenderingDelegate)?
    let webView: WKWebView
    private var observations: [NSKeyValueObservation] = []
    private let offlineMap: Bool

    init(offlineMap: Bool = false) {
        self.offlineMap = offlineMap
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = !offlineMap
        if offlineMap {
            configuration.websiteDataStore = .nonPersistent()
            configuration.mediaTypesRequiringUserActionForPlayback = .all
        }
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = !offlineMap
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        observations = [
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.publish() }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.publish() }
            },
            webView.observe(\.title, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.publish() }
            },
            webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.publish() }
            }
        ]
    }

    func loadStartPage() {
        guard !offlineMap else { return }
        delegate?.browserRenderingDidStart()
        webView.loadHTMLString(YolStreamBrowserStartPage.html, baseURL: nil)
    }

    func load(_ url: URL) {
        guard !offlineMap else { return }
        guard url.scheme?.lowercased() == "https" else {
            delegate?.browserRenderingDidFail("Only HTTPS web addresses are supported.")
            return
        }
        delegate?.browserRenderingDidStart()
        webView.load(URLRequest(url: url))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }
    func stopLoading() { webView.stopLoading() }
    func pauseMedia() { webView.pauseAllMediaPlayback(completionHandler: nil) }

    func scrollFromTrackpad(dx: CGFloat, dy: CGFloat) {
        let scroll = webView.scrollView
        let inset = scroll.adjustedContentInset
        let maxX = max(-inset.left, scroll.contentSize.width - scroll.bounds.width + inset.right)
        let maxY = max(-inset.top, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
        scroll.setContentOffset(CGPoint(x: min(maxX, max(-inset.left, scroll.contentOffset.x - dx)),
                                        y: min(maxY, max(-inset.top, scroll.contentOffset.y - dy))), animated: false)
    }

    private func publish(isLoading: Bool? = nil) {
        guard let delegate else { return }
        let url: URL? = webView.url?.scheme?.lowercased() == "about" ? nil : webView.url
        delegate.browserRenderingDidUpdate(.init(
            url: url,
            title: webView.title ?? "",
            progress: webView.estimatedProgress,
            isLoading: isLoading ?? webView.isLoading,
            canGoBack: webView.canGoBack,
            canGoForward: webView.canGoForward))
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        delegate?.browserRenderingDidStart()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        publish(isLoading: false)
        if !offlineMap { delegate?.browserRenderingDidFinish() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        fail(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        fail(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        delegate?.browserRenderingDidFail("The web page stopped. Tap Refresh to try again.")
    }

    private func fail(_ failure: any Error) {
        let error = failure as NSError
        guard error.code != NSURLErrorCancelled else { return }
        let message: String
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorAppTransportSecurityRequiresSecureConnection {
            message = "Only HTTPS web addresses are supported."
        } else {
            message = "The page could not load. Check the address and your connection, then try again."
        }
        delegate?.browserRenderingDidFail(message)
        publish(isLoading: false)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        if offlineMap {
            let isLocalDocument = url.absoluteString == "about:blank" && navigationAction.targetFrame?.isMainFrame == true
            decisionHandler(isLocalDocument ? .allow : .cancel)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "https" || scheme == "about" else { decisionHandler(.cancel); return }
        if navigationAction.targetFrame == nil {
            decisionHandler(.cancel)
            if scheme == "https" { webView.load(navigationAction.request) }
        } else {
            decisionHandler(.allow)
        }
    }
}
