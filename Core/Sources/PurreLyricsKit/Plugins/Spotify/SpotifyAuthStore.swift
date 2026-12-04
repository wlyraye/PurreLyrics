import Foundation
import Observation

public enum SpotifyAuthStatus: Equatable, Sendable {
    case signedOut
    case signedIn
    case expired
}

public struct SpotifyWebSessionTokens: Equatable, Sendable {
    public let accessToken: String
    public let expiresAt: Date
    public let clientToken: String?
    public let appVersion: String?

    public init(accessToken: String, expiresAt: Date, clientToken: String? = nil, appVersion: String? = nil) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
        self.clientToken = clientToken
        self.appVersion = appVersion
    }
}

/// Refreshes a short-lived Spotify web player `accessToken` + `client-token` from an `sp_dc` cookie.
/// Implemented in `App/` via a transient headless `WKWebView` so Spotify's own JS handles TOTP challenges.
public protocol SpotifySessionRefreshProviding: Sendable {
    func refreshWebSession(usingSpDC spDC: String) async throws -> SpotifyWebSessionTokens?
}

public protocol SpotifyTokenStoring: Sendable {
    func loadSpDC() -> String?
    func saveSpDC(_ spDC: String)
    func clearSpDC()
}

/// Prompt-free per-user preferences store for Spotify's `sp_dc` cookie (avoids ad-hoc Keychain ACL prompts).
public final class UserDefaultsSpotifyTokenStore: SpotifyTokenStoring, @unchecked Sendable {
    private static let spDCKey = "spotifySpDCCookie.v1"
    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadSpDC() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let raw = defaults.string(forKey: Self.spDCKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    public func saveSpDC(_ spDC: String) {
        lock.lock()
        defer { lock.unlock() }
        let cleaned = spDC.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            defaults.removeObject(forKey: Self.spDCKey)
        } else {
            defaults.set(cleaned, forKey: Self.spDCKey)
        }
    }

    public func clearSpDC() {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: Self.spDCKey)
    }
}

/// Pure in-memory token store for Swift Testing suites.
public final class InMemorySpotifyTokenStore: SpotifyTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var spDC: String?

    public init(spDC: String? = nil) {
        self.spDC = spDC
    }

    public func loadSpDC() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return spDC
    }

    public func saveSpDC(_ spDC: String) {
        lock.lock()
        defer { lock.unlock() }
        self.spDC = spDC
    }

    public func clearSpDC() {
        lock.lock()
        defer { lock.unlock() }
        self.spDC = nil
    }
}

/// Thread-safe credential, single-flight token refresh, and circuit-breaker store for `SpotifyPlugin`.
public actor SpotifyCredentialsStore {
    public struct Snapshot: Sendable {
        public let spDC: String?
        public let accessToken: String?
        public let clientToken: String?
        public let appVersion: String?
        public let isExpired: Bool
        public let rateLimitedUntil: Date?
    }

    private let backingStore: any SpotifyTokenStoring
    private var spDC: String?
    private var sessionTokens: SpotifyWebSessionTokens?
    private var isExpired: Bool = false
    private var rateLimitedUntil: Date?
    private var inFlightRefresh: Task<SpotifyWebSessionTokens?, Error>?
    private var onStatusChange: (@Sendable (SpotifyAuthStatus) -> Void)?

    public init(
        backingStore: any SpotifyTokenStoring = UserDefaultsSpotifyTokenStore(),
        initialSessionTokens: SpotifyWebSessionTokens? = nil
    ) {
        self.backingStore = backingStore
        self.spDC = backingStore.loadSpDC()
        self.sessionTokens = initialSessionTokens
    }

    public func setStatusObserver(_ observer: (@Sendable (SpotifyAuthStatus) -> Void)?) {
        onStatusChange = observer
        observer?(currentStatus())
    }

    public func currentStatus() -> SpotifyAuthStatus {
        guard let spDC, !spDC.isEmpty else {
            return .signedOut
        }
        return isExpired ? .expired : .signedIn
    }

    public func snapshot(now: Date = Date()) -> Snapshot {
        let validTokens: SpotifyWebSessionTokens?
        if let tokens = sessionTokens, tokens.expiresAt > now.addingTimeInterval(60) {
            validTokens = tokens
        } else {
            validTokens = nil
        }

        let activeRateLimit = rateLimitedUntil.flatMap { $0 > now ? $0 : nil }
        return Snapshot(
            spDC: spDC,
            accessToken: validTokens?.accessToken,
            clientToken: validTokens?.clientToken,
            appVersion: validTokens?.appVersion,
            isExpired: isExpired,
            rateLimitedUntil: activeRateLimit
        )
    }

    public func setSignedIn(spDC: String, tokens: SpotifyWebSessionTokens? = nil) {
        let cleaned = spDC.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            signOut()
            return
        }
        inFlightRefresh?.cancel()
        inFlightRefresh = nil
        self.spDC = cleaned
        self.sessionTokens = tokens
        self.isExpired = false
        self.rateLimitedUntil = nil
        backingStore.saveSpDC(cleaned)
        onStatusChange?(currentStatus())
    }

    public func signOut() {
        inFlightRefresh?.cancel()
        inFlightRefresh = nil
        spDC = nil
        sessionTokens = nil
        isExpired = false
        rateLimitedUntil = nil
        backingStore.clearSpDC()
        onStatusChange?(currentStatus())
    }

    public func clearAccessToken() {
        sessionTokens = nil
    }

    public func markExpired() {
        guard !isExpired else { return }
        sessionTokens = nil
        isExpired = true
        onStatusChange?(currentStatus())
    }

    public func markRateLimited(cooldownSeconds: TimeInterval = 300, now: Date = Date()) {
        rateLimitedUntil = now.addingTimeInterval(max(30, cooldownSeconds))
    }

    /// Single-flight refresh using `refresher` so rapid track skips never spawn duplicate headless WebViews.
    public func refreshSessionTokens(
        using refresher: any SpotifySessionRefreshProviding,
        force: Bool = false,
        now: Date = Date()
    ) async throws -> SpotifyWebSessionTokens? {
        guard let currentSpDC = spDC, !currentSpDC.isEmpty, !isExpired else {
            return nil
        }
        if !force, let existing = sessionTokens, existing.expiresAt > now.addingTimeInterval(60) {
            return existing
        }

        if let existingTask = inFlightRefresh {
            return try await existingTask.value
        }

        let task = Task<SpotifyWebSessionTokens?, Error> {
            try await refresher.refreshWebSession(usingSpDC: currentSpDC)
        }
        inFlightRefresh = task
        defer { inFlightRefresh = nil }

        let refreshed = try await task.value
        guard self.spDC == currentSpDC else {
            // User signed out or switched accounts while refresh was in flight.
            return nil
        }
        if let refreshed, !refreshed.accessToken.isEmpty {
            self.sessionTokens = refreshed
            return refreshed
        }
        return nil
    }
}

/// Main-actor observable bridge exposing Spotify sign-in status to SwiftUI Settings views.
@MainActor
@Observable
public final class SpotifyAuthController {
    public let credentials: SpotifyCredentialsStore
    public private(set) var status: SpotifyAuthStatus
    public var onAuthStateChanged: (() -> Void)?

    public init(credentials: SpotifyCredentialsStore = SpotifyCredentialsStore()) {
        self.credentials = credentials
        self.status = .signedOut
        Task { [weak self] in
            guard let self else { return }
            let initial = await credentials.currentStatus()
            self.status = initial
            await credentials.setStatusObserver { [weak self] newStatus in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let changed = self.status != newStatus
                    self.status = newStatus
                    if changed {
                        self.onAuthStateChanged?()
                    }
                }
            }
        }
    }

    public func saveSignedInSession(spDC: String, tokens: SpotifyWebSessionTokens?) {
        Task { [weak self] in
            guard let self else { return }
            await self.credentials.setSignedIn(spDC: spDC, tokens: tokens)
        }
    }

    public func signOut() {
        Task { [weak self] in
            guard let self else { return }
            await self.credentials.signOut()
        }
    }
}
