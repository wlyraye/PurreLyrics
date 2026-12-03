import AppKit
import SwiftUI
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
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        wv.translatesAutoresizingMaskIntoConstraints = false
        config.websiteDataStore.httpCookieStore.add(self)
        self.webView = wv

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 700))

        let banner = NSHostingView(rootView: SignInBannerView())
        banner.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(banner)
        container.addSubview(wv)

        NSLayoutConstraint.activate([
            banner.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            banner.topAnchor.constraint(equalTo: container.topAnchor),

            wv.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            wv.topAnchor.constraint(equalTo: banner.bottomAnchor),
            wv.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = String(localized: "Sign in to Apple Music")
        win.minSize = NSSize(width: 440, height: 560)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = container
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        self.window = win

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
            wv.configuration.websiteDataStore.httpCookieStore.remove(self)
            wv.navigationDelegate = nil
            wv.uiDelegate = nil
        }
        webView = nil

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
        let popup = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 640), configuration: configuration)
        popup.uiDelegate = self
        popup.navigationDelegate = self
        popup.customUserAgent = webView.customUserAgent

        let pWin = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        pWin.title = String(localized: "Apple Account")
        pWin.isReleasedWhenClosed = false
        pWin.delegate = self
        pWin.contentView = popup
        pWin.center()
        pWin.makeKeyAndOrderFront(nil)

        popupWebView = popup
        popupWindow = pWin
        return popup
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

private struct SignInBannerView: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Sign in to Apple Music below. This window closes automatically once connected.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.6)
        }
    }
}
