import AppKit
import SwiftUI
import WebKit

/// Shared ephemeral WebKit window/popup builder and top privacy banner for Apple Music & Spotify sign-in.
@MainActor
enum WebSignInWindowHelper {
    static let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    static func makeSignInWindow(
        title: String,
        bannerMessage: LocalizedStringKey,
        webView: WKWebView,
        delegate: NSWindowDelegate
    ) -> NSWindow {
        webView.customUserAgent = safariUserAgent
        webView.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 700))
        let banner = NSHostingView(rootView: WebSignInBannerView(message: bannerMessage))
        banner.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(banner)
        container.addSubview(webView)

        NSLayoutConstraint.activate([
            banner.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            banner.topAnchor.constraint(equalTo: container.topAnchor),

            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: banner.bottomAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.minSize = NSSize(width: 440, height: 560)
        window.isReleasedWhenClosed = false
        window.delegate = delegate
        window.contentView = container
        window.center()
        AppActivator.bringToFront(window)
        return window
    }

    static func makeOAuthPopup(
        title: String,
        configuration: WKWebViewConfiguration,
        userAgent: String?,
        navigationDelegate: WKNavigationDelegate,
        uiDelegate: WKUIDelegate,
        windowDelegate: NSWindowDelegate
    ) -> (window: NSWindow, webView: WKWebView) {
        let popup = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 640), configuration: configuration)
        popup.uiDelegate = uiDelegate
        popup.navigationDelegate = navigationDelegate
        popup.customUserAgent = userAgent ?? safariUserAgent

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = windowDelegate
        window.contentView = popup
        window.center()
        window.makeKeyAndOrderFront(nil)
        return (window, popup)
    }
}

private struct WebSignInBannerView: View {
    let message: LocalizedStringKey

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(message)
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
