import AppKit
import Foundation
import Observation
import PurreLyricsKit

@MainActor
@Observable
final class LyricsCoordinator {
    let preferences: UserPreferences
    let registry: PluginRegistry
    let engine: LyricsSyncEngine
    let statusBar = StatusBarHost()

    var onOpenSettings: ((String?) -> Void)?

    @ObservationIgnored private var session: MediaRemoteSession?
    @ObservationIgnored private var streamTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var isStarted = false

    init(
        preferences: UserPreferences = UserPreferences(),
        registry: PluginRegistry = PluginRegistry()
    ) {
        self.preferences = preferences
        self.registry = registry
        self.engine = LyricsSyncEngine(registry: registry, preferences: preferences)

        preferences.onChange = { [weak self] in
            guard let self else { return }
            self.engine.preferencesDidChange()
            self.syncStatusBar()
        }

        statusBar.onTogglePlayPause = { [weak self] in
            self?.togglePlayPause()
        }
        statusBar.onOpenSettings = { [weak self] in
            self?.onOpenSettings?(nil)
        }
        statusBar.currentTrackSummaryProvider = { [weak self] in
            self?.engine.currentTrackSummary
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

    func togglePlayPause() {
        guard let session else { return }
        Task { @MainActor in
            await engine.togglePlayPause(using: session)
        }
    }

    func shutdown() async {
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
            _ = preferences.maxBarWidth
            _ = preferences.fontSize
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
            fontSize: preferences.fontSize
        )
    }
}
