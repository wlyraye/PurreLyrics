import AppKit
import PurreLyricsKit
import WebKit

/// Shared `.atDocumentStart` JavaScript hook that passively observes Spotify Web Player's own
/// `/api/token` and `clienttoken.spotify.com` responses so PurreLyrics never needs hardcoded TOTP secrets.
private enum SpotifyWebHookScript {
    static let handlerName = "purreSpotifyHook"

    static let source: String = #"""
    (function() {
      if (window.__purreSpotifyHooked) return;
      window.__purreSpotifyHooked = true;

      function post(payload) {
        try {
          var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.purreSpotifyHook;
          if (h) h.postMessage(payload);
        } catch (_) {}
      }

      function checkHeader(name, value) {
        if (!value) return;
        var k = String(name).toLowerCase();
        if (k === 'client-token') {
          post({ kind: 'clientToken', clientToken: String(value) });
        } else if (k === 'spotify-app-version') {
          post({ kind: 'appVersion', appVersion: String(value) });
        }
      }

      function inspectHeaders(headers) {
        if (!headers) return;
        try {
          if (typeof headers.forEach === 'function') {
            headers.forEach(function(value, key) { checkHeader(key, value); });
          } else if (typeof headers === 'object') {
            for (var k in headers) {
              if (Object.prototype.hasOwnProperty.call(headers, k)) checkHeader(k, headers[k]);
            }
          }
        } catch (_) {}
      }

      function isTokenURL(url) {
        return !!url && (
          url.indexOf('/api/token') !== -1 ||
          url.indexOf('/get_access_token') !== -1 ||
          url.indexOf('clienttoken.spotify.com') !== -1
        );
      }

      function inspectJSON(url, text) {
        if (!text || !url) return;
        try {
          if (url.indexOf('/api/token') !== -1 || url.indexOf('/get_access_token') !== -1) {
            var data = JSON.parse(text);
            if (data && typeof data.accessToken === 'string' && data.accessToken.length > 10) {
              post({
                kind: 'accessToken',
                accessToken: data.accessToken,
                expiresAtMs: Number(data.accessTokenExpirationTimestampMs || 0),
                isAnonymous: Boolean(data.isAnonymous)
              });
            }
          } else if (url.indexOf('clienttoken.spotify.com') !== -1) {
            var cdata = JSON.parse(text);
            var ct = cdata && cdata.granted_token && cdata.granted_token.token;
            if (typeof ct === 'string' && ct.length > 10) {
              post({ kind: 'clientToken', clientToken: ct });
            }
          }
        } catch (_) {}
      }

      var origFetch = window.fetch;
      if (typeof origFetch === 'function') {
        window.fetch = function(input, init) {
          var url = '';
          try {
            url = (typeof input === 'string') ? input : (input && input.url ? input.url : String(input));
            if (init && init.headers) inspectHeaders(init.headers);
            if (input && typeof input === 'object' && input.headers) inspectHeaders(input.headers);
          } catch (_) {}

          return origFetch.apply(this, arguments).then(function(response) {
            try {
              var respUrl = (response && response.url) ? response.url : url;
              if (isTokenURL(respUrl)) {
                response.clone().text().then(function(body) {
                  inspectJSON(respUrl, body);
                }).catch(function() {});
              }
            } catch (_) {}
            return response;
          });
        };
      }

      var origOpen = XMLHttpRequest.prototype.open;
      var origSetHeader = XMLHttpRequest.prototype.setRequestHeader;
      var origSend = XMLHttpRequest.prototype.send;

      XMLHttpRequest.prototype.open = function(method, url) {
        this.__purreUrl = url ? String(url) : '';
        return origOpen.apply(this, arguments);
      };
      XMLHttpRequest.prototype.setRequestHeader = function(name, value) {
        try { checkHeader(name, value); } catch (_) {}
        return origSetHeader.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function() {
        var self = this;
        try {
          self.addEventListener('load', function() {
            var u = self.responseURL || self.__purreUrl || '';
            if (isTokenURL(u) && typeof self.responseText === 'string') {
              inspectJSON(u, self.responseText);
            }
          });
        } catch (_) {}
        return origSend.apply(this, arguments);
      };
    })();
    """#
}

/// Hosts an ephemeral `WKWebView` pointed at official Spotify login (`accounts.spotify.com` -> `open.spotify.com`).
/// PurreLyrics never sees the user's password or 2FA code; once the `sp_dc` cookie and web session token appear,
/// the window closes immediately and discards the non-persistent WebKit data store.
@MainActor
final class SpotifySignInWindowController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver, WKScriptMessageHandler {
    private var window: NSWindow?
    private var popupWindow: NSWindow?
    private var webView: WKWebView?
    private var popupWebView: WKWebView?
    private var pollTimer: Timer?
    private var graceFinishTask: Task<Void, Never>?
    private var didComplete = false

    private var capturedSpDC: String?
    private var capturedAccessToken: String?
    private var capturedExpiresAt: Date?
    private var capturedClientToken: String?
    private var capturedAppVersion: String?
    private var onSessionCaptured: ((String, SpotifyWebSessionTokens?) -> Void)?

    func present(onSessionCaptured: @escaping (String, SpotifyWebSessionTokens?) -> Void) {
        self.onSessionCaptured = onSessionCaptured
        self.didComplete = false
        self.capturedSpDC = nil
        self.capturedAccessToken = nil
        self.capturedExpiresAt = nil
        self.capturedClientToken = nil
        self.capturedAppVersion = nil

        if let existing = window {
            AppActivator.bringToFront(existing)
            return
        }

        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: SpotifyWebHookScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.add(self, name: SpotifyWebHookScript.handlerName)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController = ucc
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        config.websiteDataStore.httpCookieStore.add(self)
        self.webView = wv

        self.window = WebSignInWindowHelper.makeSignInWindow(
            title: String(localized: "Sign in to Spotify"),
            bannerMessage: "Sign in to Spotify below. This window closes automatically once connected.",
            webView: wv,
            delegate: self
        )

        if let url = URL(string: "https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F") {
            wv.load(URLRequest(url: url))
        }

        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.inspectCookies()
            }
        }
    }

    func dismiss() {
        pollTimer?.invalidate()
        pollTimer = nil
        graceFinishTask?.cancel()
        graceFinishTask = nil

        if let wv = webView {
            wv.stopLoading()
            wv.configuration.websiteDataStore.httpCookieStore.remove(self)
            wv.configuration.userContentController.removeScriptMessageHandler(forName: SpotifyWebHookScript.handlerName)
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
            inspectCookies()
            return
        }
        dismiss()
    }

    // MARK: - WKHTTPCookieStoreObserver & WKNavigationDelegate

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        inspectCookies()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        inspectCookies()
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !didComplete,
              message.name == SpotifyWebHookScript.handlerName,
              let body = message.body as? [String: Any],
              let kind = body["kind"] as? String else {
            return
        }

        if kind == "accessToken" {
            let isAnon = body["isAnonymous"] as? Bool ?? true
            guard !isAnon,
                  let token = body["accessToken"] as? String,
                  !token.isEmpty else {
                return
            }
            let expiresMs = body["expiresAtMs"] as? Double ?? 0
            capturedAccessToken = token
            capturedExpiresAt = expiresMs > 1_000_000_000_000
                ? Date(timeIntervalSince1970: expiresMs / 1000.0)
                : Date().addingTimeInterval(3300)
            evaluateCompletion()
        } else if kind == "clientToken", let ct = body["clientToken"] as? String, !ct.isEmpty {
            capturedClientToken = ct
            evaluateCompletion()
        } else if kind == "appVersion", let ver = body["appVersion"] as? String, !ver.isEmpty {
            capturedAppVersion = ver
        }
    }

    // MARK: - WKUIDelegate (Support Google / Apple OAuth Popups)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let popup = WebSignInWindowHelper.makeOAuthPopup(
            title: String(localized: "Spotify Sign In"),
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
            inspectCookies()
        }
    }

    // MARK: - Completion Logic

    private func inspectCookies() {
        guard !didComplete, let wv = webView else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.didComplete else { return }
            let cookies = await wv.configuration.websiteDataStore.httpCookieStore.allCookies()
            guard !self.didComplete else { return }
            if let cookie = cookies.first(where: {
                $0.name == "sp_dc" && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                self.capturedSpDC = cookie.value
                // If still sitting on accounts.spotify.com after login, nudge to open.spotify.com to mint tokens.
                if let host = self.webView?.url?.host,
                   !host.contains("open.spotify.com"),
                   self.graceFinishTask == nil,
                   let openURL = URL(string: "https://open.spotify.com/") {
                    self.webView?.load(URLRequest(url: openURL))
                }
                self.evaluateCompletion()
            }
        }
    }

    private func evaluateCompletion() {
        guard !didComplete, let spDC = capturedSpDC, !spDC.isEmpty else { return }

        if capturedAccessToken != nil && capturedClientToken != nil {
            completeCapture(spDC: spDC)
            return
        }

        // Give open.spotify.com a short window to emit accessToken + clientToken, then complete cleanly.
        let delayMs = capturedAccessToken != nil ? 900 : 4500
        if graceFinishTask == nil || capturedAccessToken != nil {
            graceFinishTask?.cancel()
            graceFinishTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard let self, !Task.isCancelled, !self.didComplete, let spDC = self.capturedSpDC else { return }
                self.completeCapture(spDC: spDC)
            }
        }
    }

    private func completeCapture(spDC: String) {
        guard !didComplete else { return }
        didComplete = true

        let tokens = capturedAccessToken.flatMap { access -> SpotifyWebSessionTokens? in
            guard !access.isEmpty else { return nil }
            return SpotifyWebSessionTokens(
                accessToken: access,
                expiresAt: capturedExpiresAt ?? Date().addingTimeInterval(3300),
                clientToken: capturedClientToken,
                appVersion: capturedAppVersion
            )
        }

        let callback = onSessionCaptured
        onSessionCaptured = nil
        dismiss()
        callback?(spDC, tokens)
    }
}

/// On-demand headless ephemeral `WKWebView` refresher that lets Spotify's own `open.spotify.com` JS
/// compute the latest TOTP challenge and obtain a fresh 1-hour `accessToken` + `client-token`,
/// then immediately tears down the WebView so 0 MB of WebKit memory stays resident while listening.
final class SpotifyHeadlessSessionRefresher: SpotifySessionRefreshProviding {
    func refreshWebSession(usingSpDC spDC: String) async throws -> SpotifyWebSessionTokens? {
        await MainActor.run {
            SpotifySingleRefreshRun(spDC: spDC)
        }.run()
    }
}

@MainActor
private final class SpotifySingleRefreshRun: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private let spDC: String
    private var hostWindow: NSWindow?
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<SpotifyWebSessionTokens?, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var clientTokenGraceTask: Task<Void, Never>?

    private var capturedAccessToken: String?
    private var capturedExpiresAt: Date?
    private var capturedClientToken: String?
    private var capturedAppVersion: String?
    private var didFinish = false

    init(spDC: String) {
        self.spDC = spDC
    }

    func run() async -> SpotifyWebSessionTokens? {
        await withCheckedContinuation { cont in
            self.continuation = cont
            Task { @MainActor in
                await self.startWebView()
            }
        }
    }

    private func startWebView() async {
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: SpotifyWebHookScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.add(self, name: SpotifyWebHookScript.handlerName)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController = ucc

        if let cookie = HTTPCookie(properties: [
            .domain: ".spotify.com",
            .path: "/",
            .name: "sp_dc",
            .value: spDC,
            .secure: true,
            .expires: Date().addingTimeInterval(86400 * 30),
        ]) {
            await config.websiteDataStore.httpCookieStore.setCookie(cookie)
        }

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 600), configuration: config)
        wv.navigationDelegate = self
        wv.customUserAgent = WebSignInWindowHelper.safariUserAgent
        self.webView = wv

        // Attach to an invisible offscreen window so macOS 26 WebKit never suspends JS timers.
        let win = NSWindow(
            contentRect: NSRect(x: -5000, y: -5000, width: 900, height: 600),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.contentView = wv
        self.hostWindow = win

        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, !Task.isCancelled else { return }
            self.finish(with: self.makeCapturedTokens())
        }

        if let url = URL(string: "https://open.spotify.com/") {
            wv.load(URLRequest(url: url))
        } else {
            finish(with: nil)
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !didFinish,
              message.name == SpotifyWebHookScript.handlerName,
              let body = message.body as? [String: Any],
              let kind = body["kind"] as? String else {
            return
        }

        if kind == "accessToken" {
            if body["isAnonymous"] as? Bool ?? true {
                finish(with: nil) // sp_dc cookie was rejected / revoked by Spotify.
                return
            }
            guard let token = body["accessToken"] as? String, !token.isEmpty else { return }
            let expiresMs = body["expiresAtMs"] as? Double ?? 0
            capturedAccessToken = token
            capturedExpiresAt = expiresMs > 1_000_000_000_000
                ? Date(timeIntervalSince1970: expiresMs / 1000.0)
                : Date().addingTimeInterval(3300)

            if let ct = capturedClientToken, !ct.isEmpty {
                finish(with: makeCapturedTokens())
            } else if clientTokenGraceTask == nil {
                clientTokenGraceTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(2500))
                    guard let self, !Task.isCancelled else { return }
                    self.finish(with: self.makeCapturedTokens())
                }
            }
        } else if kind == "clientToken", let ct = body["clientToken"] as? String, !ct.isEmpty {
            capturedClientToken = ct
            if capturedAccessToken != nil {
                finish(with: makeCapturedTokens())
            }
        } else if kind == "appVersion", let ver = body["appVersion"] as? String, !ver.isEmpty {
            capturedAppVersion = ver
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: nil)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(with: nil)
    }

    private func makeCapturedTokens() -> SpotifyWebSessionTokens? {
        guard let access = capturedAccessToken, !access.isEmpty else { return nil }
        return SpotifyWebSessionTokens(
            accessToken: access,
            expiresAt: capturedExpiresAt ?? Date().addingTimeInterval(3300),
            clientToken: capturedClientToken,
            appVersion: capturedAppVersion
        )
    }

    private func finish(with result: SpotifyWebSessionTokens?) {
        guard !didFinish else { return }
        didFinish = true
        timeoutTask?.cancel()
        timeoutTask = nil
        clientTokenGraceTask?.cancel()
        clientTokenGraceTask = nil

        if let wv = webView {
            wv.stopLoading()
            wv.configuration.userContentController.removeScriptMessageHandler(forName: SpotifyWebHookScript.handlerName)
            wv.navigationDelegate = nil
        }
        webView = nil
        hostWindow?.contentView = nil
        hostWindow?.close()
        hostWindow = nil

        let cont = continuation
        continuation = nil
        cont?.resume(returning: result)
    }
}
