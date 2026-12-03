import AppKit
import Foundation
import Observation
import PurreLyricsKit

@MainActor
@Observable
final class LyricsCoordinator {
    let preferences: UserPreferences
    let appleMusicAuth: AppleMusicAuthController
    let registry: PluginRegistry
    let engine: LyricsSyncEngine
    let statusBar = StatusBarHost()

    var onOpenSettings: ((String?) -> Void)?

    @ObservationIgnored private let appleMusicSignIn = AppleMusicSignInWindowController()
    @ObservationIgnored private var session: MediaRemoteSession?
    @ObservationIgnored private var streamTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var isStarted = false

    init(
        preferences: UserPreferences = UserPreferences(),
        appleMusicAuth: AppleMusicAuthController = AppleMusicAuthController(),
        registry: PluginRegistry? = nil
    ) {
        self.preferences = preferences
        self.appleMusicAuth = appleMusicAuth
        let resolvedRegistry = registry ?? PluginRegistry(plugins: [
            NetEaseMusicPlugin(),
            AppleMusicPlugin(credentials: appleMusicAuth.credentials),
        ])
        self.registry = resolvedRegistry
        self.engine = LyricsSyncEngine(registry: resolvedRegistry, preferences: preferences)

        preferences.onChange = { [weak self] in
            guard let self else { return }
            if let session = self.session {
                let bundles = self.orderedEnabledPlayerBundleIDs
                Task { await session.setEnabledBundleIdentifiers(bundles) }
            }
            self.engine.preferencesDidChange()
            self.syncStatusBar()
        }

        appleMusicAuth.onAuthStateChanged = { [weak self] in
            guard let self else { return }
            self.engine.invalidateLyricsCache(forPlayerID: AppleMusicPlugin.playerID, retryIfActive: true)
        }

        statusBar.onTogglePlayPause = { [weak self] in
            self?.togglePlayPause() ?? false
        }
        statusBar.onPreviousTrack = { [weak self] in
            self?.previousTrack() ?? false
        }
        statusBar.onNextTrack = { [weak self] in
            self?.nextTrack() ?? false
        }
        statusBar.onOpenSettings = { [weak self] in
            self?.onOpenSettings?(nil)
        }
        statusBar.currentTrackSummaryProvider = { [weak self] in
            self?.engine.currentTrackSummary
        }
        statusBar.currentPlayerIconAssetNameProvider = { [weak self] in
            self?.engine.playbackControlPlugin?.descriptor.iconAssetName
        }
        statusBar.isPlayingProvider = { [weak self] in
            self?.engine.isPlaying ?? false
        }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true

        statusBar.install()
        seedRunningPlayers()
        installWorkspaceObservers()
        startObservationBridge()
        startPlaybackStreams()
        syncStatusBar()
    }

    @discardableResult
    func togglePlayPause() -> Bool {
        guard let session, let plugin = engine.playbackControlPlugin else { return false }
        Task { @MainActor in
            await plugin.togglePlayPause(using: session)
        }
        return true
    }

    @discardableResult
    func previousTrack() -> Bool {
        guard let session, let plugin = engine.playbackControlPlugin else { return false }
        Task { @MainActor in
            await plugin.previousTrack(using: session)
        }
        return true
    }

    @discardableResult
    func nextTrack() -> Bool {
        guard let session, let plugin = engine.playbackControlPlugin else { return false }
        Task { @MainActor in
            await plugin.nextTrack(using: session)
        }
        return true
    }

    func presentAppleMusicSignIn() {
        appleMusicSignIn.present { [weak self] token, storefront in
            guard let self else { return }
            self.appleMusicAuth.saveSignedInToken(token, storefront: storefront)
        }
    }

    func signOutAppleMusic() {
        appleMusicSignIn.dismiss()
        appleMusicAuth.signOut()
        engine.invalidateLyricsCache(forPlayerID: AppleMusicPlugin.playerID, retryIfActive: false)
    }

    func shutdown() async {
        appleMusicSignIn.dismiss()
        for task in streamTasks {
            task.cancel()
        }
        streamTasks.removeAll()

        let nc = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            nc.removeObserver(token)
        }
        workspaceObservers.removeAll()

        engine.shutdown()
        if let session {
            await session.stop()
            self.session = nil
        }
    }

    // MARK: - Private Setup

    private func seedRunningPlayers() {
        let runningBundles = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        engine.setRunningPlayerBundleIDs(runningBundles)
    }

    private func installWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter

        let launchToken = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if let bundleID {
                    self?.engine.playerDidLaunch(bundleID)
                }
            }
        }

        let termToken = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if let bundleID {
                    self?.engine.playerDidTerminate(bundleID)
                }
            }
        }

        workspaceObservers = [launchToken, termToken]
    }

    private var orderedEnabledPlayerBundleIDs: [String] {
        preferences.orderedPlugins(from: registry)
            .map(\.descriptor)
            .filter { preferences.isPlayerEnabled($0.id) }
            .map(\.bundleIdentifier)
    }

    private func startPlaybackStreams() {
        guard let resourceURL = Bundle.main.resourceURL else {
            Log.app.error("Missing Bundle.main.resourceURL")
            return
        }

        let scriptURL = resourceURL.appendingPathComponent("purre-media-bridge.pl")
        let dylibURL = resourceURL.appendingPathComponent("PurreMediaBridge.dylib")

        let mediaSession = MediaRemoteSession(
            configuration: .init(scriptURL: scriptURL, dylibURL: dylibURL)
        )
        self.session = mediaSession

        let mainStreamTask = Task { @MainActor [weak self] in
            guard let bundles = self?.orderedEnabledPlayerBundleIDs else { return }
            await mediaSession.setEnabledBundleIdentifiers(bundles)
            let stream = await mediaSession.start()
            for await snapshot in stream {
                guard !Task.isCancelled, let self else { break }
                self.engine.handleSnapshot(snapshot)
            }
        }
        streamTasks.append(mainStreamTask)

        // Automatically attach any plugin-specific playback streams (future extensibility for Apple Music, etc.)
        for plugin in registry.plugins {
            if let customStream = plugin.customPlaybackStream() {
                let pluginTask = Task { @MainActor [weak self] in
                    for await snapshot in customStream {
                        guard !Task.isCancelled, let self else { break }
                        self.engine.handleSnapshot(snapshot)
                    }
                }
                streamTasks.append(pluginTask)
            }
        }
    }

    private func startObservationBridge() {
        withObservationTracking {
            _ = engine.displayState
            _ = engine.currentTrackSummary
            _ = engine.isPlaying
            _ = preferences.maxBarWidth
            _ = preferences.fontSize
            _ = preferences.menuBarIconStyle
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncStatusBar()
                self.startObservationBridge()
            }
        }
    }

    private func syncStatusBar() {
        statusBar.apply(
            state: engine.displayState,
            maxBarWidth: preferences.maxBarWidth,
            fontSize: preferences.fontSize,
            iconStyle: preferences.menuBarIconStyle
        )
    }
}
