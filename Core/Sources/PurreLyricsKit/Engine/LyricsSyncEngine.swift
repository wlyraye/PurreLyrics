import Foundation
import Observation

/// Event-driven state machine synchronizing playback anchors, plugin lyrics resolution, and menu bar display states.
/// Uses exact next-line scheduled wakeups instead of continuous polling (0% CPU when paused or idle).
@MainActor
@Observable
public final class LyricsSyncEngine {
    public private(set) var displayState: MenuBarDisplayState = .icon
    public private(set) var currentTrackSummary: String?
    public private(set) var isPlaying: Bool = false

    public let registry: PluginRegistry
    public let preferences: UserPreferences
    private let cache: LyricsLRUCache

    private var runningPlayerBundleIDs: Set<String> = []
    private var snapshotsByPluginID: [String: PlaybackSnapshot] = [:]
    private var activePluginID: String?
    private var activeSnapshot: PlaybackSnapshot?
    private var activeTrack: NowPlayingTrack?
    private var activeDocument: LyricsDocument?
    private var lastDisplayedLyric: String?

    private var fetchTask: Task<Void, Never>?
    private var lineTimerTask: Task<Void, Never>?

    public init(
        registry: PluginRegistry = PluginRegistry(),
        preferences: UserPreferences,
        cache: LyricsLRUCache = LyricsLRUCache()
    ) {
        self.registry = registry
        self.preferences = preferences
        self.cache = cache
    }

    public func setRunningPlayerBundleIDs(_ bundleIDs: Set<String>, now: Date = Date()) {
        runningPlayerBundleIDs = bundleIDs
        reconcileActiveSession(preferringPluginID: nil, now: now)
    }

    public func playerDidLaunch(_ bundleID: String) {
        guard registry.plugin(forBundleIdentifier: bundleID) != nil else { return }
        runningPlayerBundleIDs.insert(bundleID)
    }

    public func playerDidTerminate(_ bundleID: String, now: Date = Date()) {
        runningPlayerBundleIDs.remove(bundleID)
        if let plugin = registry.plugin(forBundleIdentifier: bundleID) {
            snapshotsByPluginID.removeValue(forKey: plugin.descriptor.id)
        }
        reconcileActiveSession(preferringPluginID: nil, now: now)
    }

    public func preferencesDidChange(now: Date = Date()) {
        reconcileActiveSession(preferringPluginID: nil, now: now)
    }

    /// Clears cached lyrics (including negative misses) for a specific player and re-resolves the active track if needed.
    public func invalidateLyricsCache(forPlayerID playerID: String, retryIfActive: Bool = true) {
        let prefix = "\(playerID)|"
        Task { [weak self] in
            guard let self else { return }
            await self.cache.removeAll(withPrefix: prefix)
            guard retryIfActive,
                  self.activePluginID == playerID,
                  let track = self.activeTrack,
                  let plugin = self.registry.plugin(id: playerID) else { return }
            self.activeDocument = nil
            self.lastDisplayedLyric = nil
            self.startLyricsResolution(for: track, plugin: plugin)
            self.refreshDisplayAndSchedule(now: Date())
        }
    }

    /// Retries lyrics resolution for the active track if it currently has no resolved lyrics (e.g. Track ID arrived slightly after MediaRemote).
    public func retryActiveTrackIfMissingLyrics(forPlayerID playerID: String) {
        guard activePluginID == playerID,
              activeDocument == nil,
              let track = activeTrack,
              let plugin = registry.plugin(id: playerID) else { return }
        let key = "\(playerID)|\(track.cacheKey)"
        Task { [weak self] in
            guard let self else { return }
            await self.cache.removeAll(withPrefix: key)
            guard self.activePluginID == playerID,
                  self.activeDocument == nil,
                  self.activeTrack?.isSameTrack(as: track) == true else { return }
            self.startLyricsResolution(for: track, plugin: plugin)
        }
    }

    public func handleSnapshot(_ snapshot: PlaybackSnapshot, now: Date = Date()) {
        if let authoritativePlaying = snapshot.playingBundleIdentifiers {
            for (pluginID, stored) in snapshotsByPluginID where stored.isPlaying {
                guard let storedBundle = stored.bundleIdentifier,
                      !authoritativePlaying.contains(storedBundle) else { continue }
                snapshotsByPluginID[pluginID] = freezeSnapshot(stored, at: now)
            }
        }

        guard let bundleID = snapshot.bundleIdentifier,
              let plugin = registry.plugin(forBundleIdentifier: bundleID),
              preferences.isPlayerEnabled(plugin.descriptor.id) else {
            // Another app (e.g. Chrome/Safari) took over NowPlaying, or no client is active.
            // If our tracked music player was marked as playing, freeze it cleanly into paused state.
            if let activeID = activePluginID, let current = snapshotsByPluginID[activeID], current.isPlaying {
                snapshotsByPluginID[activeID] = freezeSnapshot(current, at: now)
                reconcileActiveSession(preferringPluginID: activeID, now: now)
            }
            return
        }

        runningPlayerBundleIDs.insert(bundleID)

        if snapshot.active, let track = snapshot.track, !track.title.isEmpty {
            snapshotsByPluginID[plugin.descriptor.id] = snapshot
        } else {
            snapshotsByPluginID.removeValue(forKey: plugin.descriptor.id)
        }

        reconcileActiveSession(preferringPluginID: plugin.descriptor.id, now: now)
    }

    public var playbackControlPlugin: (any MusicSourcePlugin)? {
        guard let activePluginID, preferences.isPlayerEnabled(activePluginID),
              let plugin = registry.plugin(id: activePluginID),
              runningPlayerBundleIDs.contains(plugin.descriptor.bundleIdentifier) else { return nil }
        return plugin
    }

    public func shutdown() {
        fetchTask?.cancel()
        fetchTask = nil
        lineTimerTask?.cancel()
        lineTimerTask = nil
    }

    // MARK: - Private Resolution & Scheduling

    private func freezeSnapshot(_ snapshot: PlaybackSnapshot, at now: Date) -> PlaybackSnapshot {
        PlaybackSnapshot(
            bundleIdentifier: snapshot.bundleIdentifier,
            pid: snapshot.pid,
            active: snapshot.active,
            track: snapshot.track,
            isPlaying: false,
            playbackRate: 0,
            anchorElapsed: snapshot.elapsedTime(at: now, offsetMs: 0),
            anchorTimestamp: now
        )
    }

    private func reconcileActiveSession(preferringPluginID: String?, now: Date) {
        let orderedPlugins = preferences.orderedPlugins(from: registry)
        let eligible: [(plugin: any MusicSourcePlugin, snapshot: PlaybackSnapshot)] = orderedPlugins.compactMap { plugin in
            let id = plugin.descriptor.id
            guard preferences.isPlayerEnabled(id),
                  runningPlayerBundleIDs.contains(plugin.descriptor.bundleIdentifier),
                  let snapshot = snapshotsByPluginID[id],
                  snapshot.active,
                  let track = snapshot.track,
                  !track.title.isEmpty else {
                return nil
            }
            return (plugin, snapshot)
        }

        let winner: (plugin: any MusicSourcePlugin, snapshot: PlaybackSnapshot)?
        if let highestPlaying = eligible.first(where: { $0.snapshot.isPlaying }) {
            // Single playing source always wins; multiple playing sources follow `playerPriorityOrder`.
            winner = highestPlaying
        } else if let currentID = activePluginID,
                  let kept = eligible.first(where: { $0.plugin.descriptor.id == currentID }) {
            winner = kept
        } else if let preferredID = preferringPluginID,
                  let preferred = eligible.first(where: { $0.plugin.descriptor.id == preferredID }) {
            winner = preferred
        } else {
            winner = eligible.first
        }

        guard let winner, let track = winner.snapshot.track else {
            clearActiveSession()
            refreshDisplayAndSchedule(now: now)
            return
        }

        let plugin = winner.plugin
        let isNewTrack = activePluginID != plugin.descriptor.id || activeTrack?.isSameTrack(as: track) != true
        activePluginID = plugin.descriptor.id
        activeSnapshot = winner.snapshot

        if isNewTrack {
            activeTrack = track
            activeDocument = nil
            lastDisplayedLyric = nil
            startLyricsResolution(for: track, plugin: plugin)
        }

        refreshDisplayAndSchedule(now: now)
    }

    private func clearActiveSession() {
        fetchTask?.cancel()
        fetchTask = nil
        lineTimerTask?.cancel()
        lineTimerTask = nil
        activePluginID = nil
        activeSnapshot = nil
        activeTrack = nil
        activeDocument = nil
        lastDisplayedLyric = nil
    }

    private func startLyricsResolution(for track: NowPlayingTrack, plugin: any MusicSourcePlugin) {
        fetchTask?.cancel()
        let key = "\(plugin.descriptor.id)|\(track.cacheKey)"

        fetchTask = Task { [weak self] in
            guard let self else { return }
            if let cached = await self.cache.get(key) {
                guard !Task.isCancelled, self.activeTrack?.isSameTrack(as: track) == true else { return }
                switch cached {
                case .available(let doc):
                    self.activeDocument = doc
                case .noLyrics:
                    self.activeDocument = nil
                }
                self.refreshDisplayAndSchedule(now: Date())
                return
            }

            do {
                let resolved = try await plugin.resolveLyrics(for: track)
                guard !Task.isCancelled else { return }
                if let resolved, !resolved.isEmpty {
                    await self.cache.set(key, entry: .available(resolved))
                } else {
                    await self.cache.set(key, entry: .noLyrics)
                }
                guard self.activeTrack?.isSameTrack(as: track) == true else { return }
                self.activeDocument = resolved
                self.refreshDisplayAndSchedule(now: Date())
            } catch {
                guard !Task.isCancelled else { return }
                Log.lyrics.error("Lyrics resolution failed for \(track.displaySummary, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func refreshDisplayAndSchedule(now: Date) {
        lineTimerTask?.cancel()
        lineTimerTask = nil

        guard let activeID = activePluginID,
              preferences.isPlayerEnabled(activeID),
              let plugin = registry.plugin(id: activeID),
              runningPlayerBundleIDs.contains(plugin.descriptor.bundleIdentifier),
              let snapshot = activeSnapshot,
              let track = activeTrack else {
            displayState = .icon
            currentTrackSummary = nil
            isPlaying = false
            return
        }

        currentTrackSummary = track.displaySummary
        isPlaying = snapshot.isPlaying
        let elapsed = snapshot.elapsedTime(at: now, offsetMs: preferences.effectiveLyricsOffsetMs)

        let resolvedText: String
        let resolvedDuration: TimeInterval
        var nextBoundaryTime: TimeInterval?

        if let doc = activeDocument, !doc.isEmpty {
            if let idx = doc.activeLineIndex(at: elapsed) {
                resolvedText = doc.lines[idx].text
                resolvedDuration = doc.lineDuration(forIndex: idx, trackDuration: track.duration)
                if idx + 1 < doc.lines.count {
                    nextBoundaryTime = doc.lines[idx + 1].startTime
                }
            } else {
                // Before the first timestamped lyric line: display song title & artist until line 0 starts.
                resolvedText = track.displaySummary
                let firstStart = doc.lines[0].startTime
                resolvedDuration = max(0.8, firstStart - elapsed)
                nextBoundaryTime = firstStart
            }
        } else {
            resolvedText = track.displaySummary
            resolvedDuration = 6.0
        }

        if snapshot.isPlaying {
            lastDisplayedLyric = resolvedText
            displayState = .lyric(text: resolvedText, lineDuration: resolvedDuration, isPaused: false)

            if let nextBoundaryTime {
                let effectiveRate = snapshot.playbackRate > 0 ? snapshot.playbackRate : 1.0
                let waitSeconds = max(0.025, (nextBoundaryTime - elapsed) / effectiveRate)
                scheduleWakeup(after: waitSeconds)
            }
        } else {
            switch preferences.pausedDisplayMode {
            case .collapseToIcon:
                displayState = .icon
            case .keepLastLyricUntilQuit:
                let frozen = lastDisplayedLyric ?? resolvedText
                displayState = .lyric(text: frozen, lineDuration: resolvedDuration, isPaused: true)
            }
        }
    }

    private func scheduleWakeup(after seconds: TimeInterval) {
        lineTimerTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(Int((seconds * 1000.0).rounded(.up))))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.refreshDisplayAndSchedule(now: Date())
        }
    }
}
