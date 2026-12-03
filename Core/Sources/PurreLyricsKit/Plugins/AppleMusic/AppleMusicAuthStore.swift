import Foundation
import Observation

public enum AppleMusicAuthStatus: Equatable, Sendable {
    case signedOut
    case signedIn(storefront: String?)
    case expired
}

public protocol AppleMusicTokenStoring: Sendable {
    func loadMediaUserToken() -> String?
    func saveMediaUserToken(_ token: String)
    func clearMediaUserToken()
}

/// Prompt-free per-user preferences token store (avoids macOS ad-hoc Keychain ACL prompts across rebuilds).
public final class UserDefaultsAppleMusicTokenStore: AppleMusicTokenStoring, @unchecked Sendable {
    private static let tokenKey = "appleMusicMediaUserToken.v1"
    private static let storefrontKey = "appleMusicStorefront.v1"
    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadMediaUserToken() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let raw = defaults.string(forKey: Self.tokenKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    public func saveMediaUserToken(_ token: String) {
        lock.lock()
        defer { lock.unlock() }
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            defaults.removeObject(forKey: Self.tokenKey)
        } else {
            defaults.set(cleaned, forKey: Self.tokenKey)
        }
    }

    public func clearMediaUserToken() {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: Self.tokenKey)
        defaults.removeObject(forKey: Self.storefrontKey)
    }

    public func loadCachedStorefront() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let raw = defaults.string(forKey: Self.storefrontKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw.lowercased()
    }

    public func saveCachedStorefront(_ storefront: String?) {
        lock.lock()
        defer { lock.unlock() }
        if let cleaned = storefront?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !cleaned.isEmpty {
            defaults.set(cleaned, forKey: Self.storefrontKey)
        } else {
            defaults.removeObject(forKey: Self.storefrontKey)
        }
    }
}

/// Pure in-memory token store for Swift Testing suites.
public final class InMemoryAppleMusicTokenStore: AppleMusicTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?

    public init(token: String? = nil) {
        self.token = token
    }

    public func loadMediaUserToken() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return token
    }

    public func saveMediaUserToken(_ token: String) {
        lock.lock()
        defer { lock.unlock() }
        self.token = token
    }

    public func clearMediaUserToken() {
        lock.lock()
        defer { lock.unlock() }
        self.token = nil
    }
}

/// Thread-safe credential and circuit-breaker state shared between `AppleMusicPlugin` and UI.
public actor AppleMusicCredentialsStore {
    public struct Snapshot: Sendable {
        public let mediaUserToken: String?
        public let developerToken: String?
        public let storefront: String?
        public let isExpired: Bool
        public let rateLimitedUntil: Date?
    }

    private let backingStore: any AppleMusicTokenStoring
    private var mediaUserToken: String?
    private var developerToken: String?
    private var developerTokenExpiry: Date?
    private var storefront: String?
    private var isExpired: Bool = false
    private var rateLimitedUntil: Date?
    private var onStatusChange: (@Sendable (AppleMusicAuthStatus) -> Void)?

    public init(
        backingStore: any AppleMusicTokenStoring = UserDefaultsAppleMusicTokenStore(),
        initialDeveloperToken: String? = nil,
        initialStorefront: String? = nil
    ) {
        self.backingStore = backingStore
        self.mediaUserToken = backingStore.loadMediaUserToken()
        self.developerToken = initialDeveloperToken
        if let initialStorefront {
            self.storefront = initialStorefront.lowercased()
        } else if let defaultsStore = backingStore as? UserDefaultsAppleMusicTokenStore {
            self.storefront = defaultsStore.loadCachedStorefront()
        } else {
            self.storefront = nil
        }
    }

    public func setStatusObserver(_ observer: (@Sendable (AppleMusicAuthStatus) -> Void)?) {
        onStatusChange = observer
        observer?(currentStatus())
    }

    public func currentStatus() -> AppleMusicAuthStatus {
        guard let token = mediaUserToken, !token.isEmpty else {
            return .signedOut
        }
        return isExpired ? .expired : .signedIn(storefront: storefront)
    }

    public func snapshot(now: Date = Date()) -> Snapshot {
        let validDevToken: String?
        if let dev = developerToken,
           developerTokenExpiry == nil || developerTokenExpiry! > now.addingTimeInterval(60) {
            validDevToken = dev
        } else {
            validDevToken = nil
        }

        let activeRateLimit = rateLimitedUntil.flatMap { $0 > now ? $0 : nil }
        return Snapshot(
            mediaUserToken: mediaUserToken,
            developerToken: validDevToken,
            storefront: storefront,
            isExpired: isExpired,
            rateLimitedUntil: activeRateLimit
        )
    }

    public func setMediaUserToken(_ token: String, storefront: String? = nil) {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            signOut()
            return
        }
        mediaUserToken = cleaned
        isExpired = false
        rateLimitedUntil = nil
        if let storefront {
            self.storefront = storefront.lowercased()
        } else {
            self.storefront = nil
        }
        backingStore.saveMediaUserToken(cleaned)
        if let defaultsStore = backingStore as? UserDefaultsAppleMusicTokenStore {
            defaultsStore.saveCachedStorefront(self.storefront)
        }
        onStatusChange?(currentStatus())
    }

    public func signOut() {
        mediaUserToken = nil
        storefront = nil
        isExpired = false
        rateLimitedUntil = nil
        backingStore.clearMediaUserToken()
        onStatusChange?(currentStatus())
    }

    public func setDeveloperToken(_ token: String?, expiresAt: Date?) {
        developerToken = token
        developerTokenExpiry = expiresAt
    }

    public func clearDeveloperToken() {
        developerToken = nil
        developerTokenExpiry = nil
    }

    public func setStorefront(_ storefront: String) {
        let normalized = storefront.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        guard self.storefront != normalized else { return }
        self.storefront = normalized
        if let defaultsStore = backingStore as? UserDefaultsAppleMusicTokenStore {
            defaultsStore.saveCachedStorefront(normalized)
        }
        onStatusChange?(currentStatus())
    }

    public func markExpired() {
        guard !isExpired else { return }
        isExpired = true
        onStatusChange?(currentStatus())
    }

    public func markRateLimited(cooldownSeconds: TimeInterval = 300, now: Date = Date()) {
        rateLimitedUntil = now.addingTimeInterval(max(30, cooldownSeconds))
    }
}

/// Main-actor observable bridge exposing Apple Music sign-in status to SwiftUI Settings views.
@MainActor
@Observable
public final class AppleMusicAuthController {
    public let credentials: AppleMusicCredentialsStore
    public private(set) var status: AppleMusicAuthStatus
    public var onAuthStateChanged: (() -> Void)?

    public init(credentials: AppleMusicCredentialsStore = AppleMusicCredentialsStore()) {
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

    public func saveSignedInToken(_ token: String, storefront: String? = nil) {
        Task { [weak self] in
            guard let self else { return }
            await self.credentials.setMediaUserToken(token, storefront: storefront)
        }
    }

    public func signOut() {
        Task { [weak self] in
            guard let self else { return }
            await self.credentials.signOut()
        }
    }
}
