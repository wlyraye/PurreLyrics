import AppKit
import WebKit

/// Hosts an ephemeral `WKWebView` pointed at official `music.apple.com` so the user can sign in directly
/// with Apple. PurreLyrics never sees the user's Apple ID password or 2FA code; once the `media-user-token`
/// session cookie appears, the token is captured, the window closes, and the non-persistent WebKit store is discarded.
@MainActor
final class AppleMusicSignInWindowController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
    private var window: NSWindow?
    private var popupWindow: NSWindow?
    private var webView: WKWebView?
    private var popupWebView: WKWebView?
    private var pollTimer: Timer?
    private var didComplete = false
    private var onTokenCaptured: ((String, String?) -> Void)?

    func present(onTokenCaptured: @escaping (String, String?) -> Void) {
        self.onTokenCaptured = onTokenCaptured
        self.didComplete = false

        if let existing = window {
            AppActivator.bringToFront(existing)
            return
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        config.websiteDataStore.httpCookieStore.add(self)
        self.webView = wv

        self.window = WebSignInWindowHelper.makeSignInWindow(
            title: String(localized: "Sign in to Apple Music"),
            bannerMessage: "Sign in to Apple Music below. This window closes automatically once connected.",
            webView: wv,
            delegate: self
        )

        if let url = URL(string: "https://music.apple.com") {
            wv.load(URLRequest(url: url))
        }

        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.inspectCookiesAndSession()
            }
        }
    }

    func dismiss() {
        pollTimer?.invalidate()
        pollTimer = nil

        if let wv = webView {
            wv.stopLoading()
            wv.configuration.websiteDataStore.httpCookieStore.remove(self)
            wv.navigationDelegate = nil
            wv.uiDelegate = nil
        }
        webView = nil

        popupWebView?.stopLoading()
        popupWebView?.navigationDelegate = nil
        popupWebView?.uiDelegate = nil
        popupWebView = nil

        popupWindow?.close()
        popupWindow = nil

        let win = window
        window = nil
        win?.delegate = nil
        win?.close()
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        if let closed = notification.object as? NSWindow, closed == popupWindow {
            popupWebView?.uiDelegate = nil
            popupWebView = nil
            popupWindow = nil
            inspectCookiesAndSession()
            return
        }
        dismiss()
    }

    // MARK: - WKHTTPCookieStoreObserver & WKNavigationDelegate

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        inspectCookiesAndSession()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        inspectCookiesAndSession()
    }

    // MARK: - WKUIDelegate (Support Apple ID Auth Popup Windows)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let popup = WebSignInWindowHelper.makeOAuthPopup(
            title: String(localized: "Apple Account"),
            configuration: configuration,
            userAgent: webView.customUserAgent,
            navigationDelegate: self,
            uiDelegate: self,
            windowDelegate: self
        )
        popupWindow = popup.window
        popupWebView = popup.webView
        return popup.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView == popupWebView {
            popupWindow?.close()
            popupWindow = nil
            popupWebView = nil
            inspectCookiesAndSession()
        }
    }

    // MARK: - Token Extraction

    private func inspectCookiesAndSession() {
        guard !didComplete, let wv = webView else { return }

        Task { @MainActor [weak self] in
            guard let self, !self.didComplete else { return }
            let cookies = await wv.configuration.websiteDataStore.httpCookieStore.allCookies()
            guard !self.didComplete else { return }

            if let cookie = cookies.first(where: {
                $0.name.caseInsensitiveCompare("media-user-token") == .orderedSame
                    && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                self.completeCapture(token: cookie.value, url: self.webView?.url)
                return
            }

            // Fallback check via MusicKit JS instance if already initialized in the page.
            if let result = try? await self.webView?.evaluateJavaScript(
                "try { (window.MusicKit && MusicKit.getInstance && MusicKit.getInstance().musicUserToken) || '' } catch (e) { '' }"
            ), let token = result as? String {
                let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.count > 20, !self.didComplete {
                    self.completeCapture(token: cleaned, url: self.webView?.url)
                }
            }
        }
    }

    private func completeCapture(token: String, url: URL?) {
        guard !didComplete else { return }
        didComplete = true
        let storefront = extractStorefront(from: url)
        let callback = onTokenCaptured
        onTokenCaptured = nil
        dismiss()
        callback?(token, storefront)
    }

    private func extractStorefront(from url: URL?) -> String? {
        guard let url, url.host?.contains("music.apple.com") == true else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        if let first = components.first, first.count == 2, first.allSatisfy(\.isLetter) {
            return first.lowercased()
        }
        return nil
    }
}
