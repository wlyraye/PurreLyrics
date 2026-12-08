import Foundation
import Observation

/// App-specific language override persisted via macOS's standard `AppleLanguages` user defaults key.
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    public var id: Self { self }
    public static let appleLanguagesKey = "AppleLanguages"

    public static func current(
        in defaults: UserDefaults = .standard,
        domainName: String? = Bundle.main.bundleIdentifier
    ) -> AppLanguage {
        let stored: [String]?
        if let domainName {
            stored = defaults.persistentDomain(forName: domainName)?[appleLanguagesKey] as? [String]
        } else {
            stored = defaults.stringArray(forKey: appleLanguagesKey)
        }
        return from(appleLanguages: stored)
    }

    public static func from(appleLanguages: [String]?) -> AppLanguage {
        guard let first = appleLanguages?.first?.lowercased(), !first.isEmpty else { return .system }
        if first.hasPrefix("zh") { return .simplifiedChinese }
        if first.hasPrefix("en") { return .english }
        return .system
    }

    public func apply(to defaults: UserDefaults = .standard) {
        switch self {
        case .system:
            defaults.removeObject(forKey: Self.appleLanguagesKey)
        case .english:
            defaults.set(["en"], forKey: Self.appleLanguagesKey)
        case .simplifiedChinese:
            defaults.set(["zh-Hans"], forKey: Self.appleLanguagesKey)
        }
        defaults.synchronize()
    }
}

public enum RelaunchTarget: Sendable, Equatable {
    case settings(tab: String)

    private static let key = "relaunchOpenSettingsTab.v1"

    public static func save(_ target: RelaunchTarget, in defaults: UserDefaults = .standard) {
        switch target {
        case .settings(let tab):
            defaults.set(tab, forKey: key)
        }
    }

    public static func consume(in defaults: UserDefaults = .standard) -> RelaunchTarget? {
        guard let tab = defaults.string(forKey: key), !tab.isEmpty else { return nil }
        defaults.removeObject(forKey: key)
        return .settings(tab: tab)
    }
}

public enum PausedDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case collapseToIcon = "collapse_to_icon"
    case keepLastLyricUntilQuit = "keep_last_lyric"

    public var id: Self { self }
}

public enum PlaybackToggleClickMode: String, CaseIterable, Identifiable, Sendable {
    case singleClick = "single_click"
    case doubleClick = "double_click"

    public var id: Self { self }
}

public enum MenuBarIconStyle: String, CaseIterable, Identifiable, Sendable {
    case purrelyHead = "purrely_head"
    case star = "star"
    case netEase = "netease"
    case appleMusic = "apple_music"
    case spotify = "spotify"

    public var id: Self { self }

    public var assetName: String {
        switch self {
        case .star: "MenuBarIconStar"
        case .purrelyHead: "MenuBarIconPurrely"
        case .netEase: "PlayerIconNetEase"
        case .appleMusic: "PlayerIconAppleMusic"
        case .spotify: "PlayerIconSpotify"
        }
    }
}

@MainActor
@Observable
public final class UserPreferences {
    private enum Keys {
        static let maxBarWidth = "maxBarWidth.v1"
        static let fontSize = "fontSize.v1"
        static let pausedDisplayMode = "pausedDisplayMode.v1"
        static let menuBarIconStyle = "menuBarIconStyle.v1"
        static let playbackToggleClickMode = "playbackToggleClickMode.v1"
        static let lyricsOffsetMs = "lyricsOffsetMs.v1"
        static let enabledPlayerIDs = "enabledPlayerIDs.v1"
        static let playerPriorityOrder = "playerPriorityOrder.v1"
        static let selectedSettingsTab = "selectedSettingsTab.v1"
    }

    public static let minAllowedWidth: Double = 100
    public static let maxAllowedWidth: Double = 340
    public static let defaultBarWidth: Double = 180
    public static let defaultFontSize: Double = 14
    /// Built-in default lead compensation (+200 ms) so UI `0 ms` matches live audio output.
    public static let baseSyncLeadMs: Int = 200

    /// Effective offset applied to playback extrapolation (`baseSyncLeadMs + user offset`).
    public var effectiveLyricsOffsetMs: Int {
        Self.baseSyncLeadMs + lyricsOffsetMs
    }

    private let defaults: UserDefaults
    public var onChange: (() -> Void)?

    public var maxBarWidth: Double {
        didSet {
            let clamped = min(Self.maxAllowedWidth, max(Self.minAllowedWidth, maxBarWidth))
            if maxBarWidth != clamped {
                maxBarWidth = clamped
                return
            }
            defaults.set(maxBarWidth, forKey: Keys.maxBarWidth)
            onChange?()
        }
    }

    public var fontSize: Double {
        didSet {
            let clamped = min(15.0, max(11.0, fontSize))
            if fontSize != clamped {
                fontSize = clamped
                return
            }
            defaults.set(fontSize, forKey: Keys.fontSize)
            onChange?()
        }
    }

    public var pausedDisplayMode: PausedDisplayMode {
        didSet {
            defaults.set(pausedDisplayMode.rawValue, forKey: Keys.pausedDisplayMode)
            onChange?()
        }
    }

    public var menuBarIconStyle: MenuBarIconStyle {
        didSet {
            defaults.set(menuBarIconStyle.rawValue, forKey: Keys.menuBarIconStyle)
            onChange?()
        }
    }

    public var playbackToggleClickMode: PlaybackToggleClickMode {
        didSet {
            defaults.set(playbackToggleClickMode.rawValue, forKey: Keys.playbackToggleClickMode)
            onChange?()
        }
    }

    public var lyricsOffsetMs: Int {
        didSet {
            let clamped = min(5000, max(-5000, lyricsOffsetMs))
            if lyricsOffsetMs != clamped {
                lyricsOffsetMs = clamped
                return
            }
            defaults.set(lyricsOffsetMs, forKey: Keys.lyricsOffsetMs)
            onChange?()
        }
    }

    public var enabledPlayerIDs: Set<String> {
        didSet {
            defaults.set(Array(enabledPlayerIDs).sorted(), forKey: Keys.enabledPlayerIDs)
            onChange?()
        }
    }

    /// Ordered player IDs determining which source wins when multiple enabled players play simultaneously.
    public var playerPriorityOrder: [String] {
        didSet {
            defaults.set(playerPriorityOrder, forKey: Keys.playerPriorityOrder)
            onChange?()
        }
    }

    public var selectedSettingsTab: String {
        didSet {
            defaults.set(selectedSettingsTab, forKey: Keys.selectedSettingsTab)
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let savedWidth = defaults.object(forKey: Keys.maxBarWidth) as? Double ?? Self.defaultBarWidth
        self.maxBarWidth = min(Self.maxAllowedWidth, max(Self.minAllowedWidth, savedWidth))

        let savedFont = defaults.object(forKey: Keys.fontSize) as? Double ?? Self.defaultFontSize
        self.fontSize = min(15.0, max(11.0, savedFont))

        if let rawMode = defaults.string(forKey: Keys.pausedDisplayMode),
           let parsedMode = PausedDisplayMode(rawValue: rawMode) {
            self.pausedDisplayMode = parsedMode
        } else {
            self.pausedDisplayMode = .collapseToIcon
        }

        if let rawIcon = defaults.string(forKey: Keys.menuBarIconStyle),
           let parsedIcon = MenuBarIconStyle(rawValue: rawIcon) {
            self.menuBarIconStyle = parsedIcon
        } else {
            self.menuBarIconStyle = .purrelyHead
        }

        if let rawClickMode = defaults.string(forKey: Keys.playbackToggleClickMode),
           let parsedClickMode = PlaybackToggleClickMode(rawValue: rawClickMode) {
            self.playbackToggleClickMode = parsedClickMode
        } else {
            self.playbackToggleClickMode = .doubleClick
        }

        let savedOffset = defaults.object(forKey: Keys.lyricsOffsetMs) as? Int ?? 0
        self.lyricsOffsetMs = min(5000, max(-5000, savedOffset))

        if let savedPlayers = defaults.stringArray(forKey: Keys.enabledPlayerIDs) {
            self.enabledPlayerIDs = Set(savedPlayers)
        } else {
            self.enabledPlayerIDs = [NetEaseMusicPlugin.playerID, AppleMusicPlugin.playerID, SpotifyPlugin.playerID]
        }

        if let savedOrder = defaults.stringArray(forKey: Keys.playerPriorityOrder), !savedOrder.isEmpty {
            self.playerPriorityOrder = savedOrder
        } else {
            self.playerPriorityOrder = [NetEaseMusicPlugin.playerID, AppleMusicPlugin.playerID, SpotifyPlugin.playerID]
        }

        self.selectedSettingsTab = defaults.string(forKey: Keys.selectedSettingsTab) ?? "display"
    }

    public func isPlayerEnabled(_ playerID: String) -> Bool {
        enabledPlayerIDs.contains(playerID)
    }

    public func setPlayer(_ playerID: String, enabled: Bool) {
        if enabled {
            enabledPlayerIDs.insert(playerID)
        } else {
            enabledPlayerIDs.remove(playerID)
        }
    }

    /// Returns all plugins from `registry` sorted by `playerPriorityOrder` (unknown new plugins follow in registry order).
    public func orderedPlugins(from registry: PluginRegistry) -> [any MusicSourcePlugin] {
        var result: [any MusicSourcePlugin] = []
        var seen: Set<String> = []
        for id in playerPriorityOrder {
            if let plugin = registry.plugin(id: id), seen.insert(id).inserted {
                result.append(plugin)
            }
        }
        for plugin in registry.plugins where seen.insert(plugin.descriptor.id).inserted {
            result.append(plugin)
        }
        return result
    }

    /// Returns zero-based priority index (smaller = higher priority) for `playerID` in `registry`.
    public func priorityIndex(for playerID: String, in registry: PluginRegistry) -> Int {
        let ordered = orderedPlugins(from: registry)
        return ordered.firstIndex { $0.descriptor.id == playerID } ?? ordered.count
    }

    /// Reorders `playerID` to `destinationIndex` across the full ordered list of `registry`.
    public func movePlayer(id playerID: String, toIndex destinationIndex: Int, in registry: PluginRegistry) {
        var ids = orderedPlugins(from: registry).map(\.descriptor.id)
        guard let sourceIndex = ids.firstIndex(of: playerID) else { return }
        let clampedDest = min(max(0, destinationIndex), ids.count - 1)
        guard sourceIndex != clampedDest else { return }
        let moved = ids.remove(at: sourceIndex)
        ids.insert(moved, at: clampedDest)
        playerPriorityOrder = ids
    }
}
