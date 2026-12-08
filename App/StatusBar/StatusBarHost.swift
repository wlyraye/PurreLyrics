import AppKit
import PurreLyricsKit
import QuartzCore

/// Manages PurreLyrics's single `NSStatusItem` (`PurreLyricsBarItem`), switching cleanly between
/// the monochrome Purrely template icon and pure fixed-width scrolling lyrics.
@MainActor
final class StatusBarHost: NSObject {
    static let autosaveName = "PurreLyricsItem"
    static let accessibilityIdentifier = "PurreLyricsBarItem"

    var onTogglePlayPause: (() -> Bool)?
    var onPreviousTrack: (() -> Bool)?
    var onNextTrack: (() -> Bool)?
    var onOpenSettings: (() -> Void)?
    var currentTrackSummaryProvider: () -> String? = { nil }
    var currentPlayerIconAssetNameProvider: () -> String? = { nil }
    var isPlayingProvider: () -> Bool = { false }

    private var statusItem: NSStatusItem?
    private var iconImageView: NSImageView?
    private var appliedIconStyle: MenuBarIconStyle?
    private var lyricView: MarqueeLyricView?
    private var gestureOverlay: StatusBarGestureOverlayView?

    private weak var openTrackTitleView: MenuTrackTitleView?
    private weak var openTransportView: MenuTransportControlsView?

    func install() {
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = Self.autosaveName
        item.isVisible = true

        if let button = item.button {
            button.setAccessibilityIdentifier(Self.accessibilityIdentifier)
            button.setAccessibilityLabel("PurreLyrics")
            button.toolTip = "PurreLyrics"
            (button.cell as? NSButtonCell)?.highlightsBy = []

            let iv = NSImageView()
            iv.image = Self.makeMenuBarIcon(for: .purrelyHead)
            appliedIconStyle = .purrelyHead
            iv.imageScaling = .scaleProportionallyDown
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.setAccessibilityElement(false)
            button.addSubview(iv)

            let lv = MarqueeLyricView(frame: button.bounds)
            lv.autoresizingMask = [.width, .height]
            lv.isHidden = true
            lv.setAccessibilityElement(false)
            button.addSubview(lv)

            // Intercepts normal clicks before NSStatusBarButton can animate its macOS 26 highlight pill,
            // while yielding ⌘-drags directly back to NSStatusBarButton for native menu bar reordering.
            let overlay = StatusBarGestureOverlayView(frame: button.bounds)
            overlay.autoresizingMask = [.width, .height]
            overlay.setAccessibilityElement(false)
            overlay.onTogglePlayPauseClick = { [weak self] in
                _ = self?.onTogglePlayPause?()
            }
            overlay.onRightClick = { [weak self] in
                self?.showContextMenu()
            }
            button.addSubview(overlay)

            NSLayoutConstraint.activate([
                iv.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 18),
                iv.heightAnchor.constraint(equalToConstant: 18),
            ])

            iconImageView = iv
            lyricView = lv
            gestureOverlay = overlay
        }

        statusItem = item
    }

    func apply(
        state: MenuBarDisplayState,
        maxBarWidth: Double,
        fontSize: Double,
        iconStyle: MenuBarIconStyle,
        toggleClickMode: PlaybackToggleClickMode = .doubleClick
    ) {
        guard let statusItem, let button = statusItem.button else { return }

        gestureOverlay?.toggleClickMode = toggleClickMode

        if appliedIconStyle != iconStyle {
            iconImageView?.image = Self.makeMenuBarIcon(for: iconStyle)
            appliedIconStyle = iconStyle
        }

        switch state {
        case .icon:
            lyricView?.reset()
            lyricView?.isHidden = true
            iconImageView?.isHidden = false
            if statusItem.length != NSStatusItem.squareLength {
                statusItem.length = NSStatusItem.squareLength
                gestureOverlay?.frame = button.bounds
            }
            button.toolTip = "PurreLyrics"

        case .lyric(let text, let lineDuration, let isPaused):
            iconImageView?.isHidden = true
            guard let lyricView else { return }
            lyricView.isHidden = false

            let fixedWidth = CGFloat(maxBarWidth)
            if abs(statusItem.length - fixedWidth) > 0.5 {
                statusItem.length = fixedWidth
                lyricView.frame = button.bounds
                gestureOverlay?.frame = button.bounds
            }

            lyricView.configure(
                text: text,
                fontSize: CGFloat(fontSize),
                fixedWidth: fixedWidth,
                lineDuration: lineDuration,
                isPaused: isPaused
            )
            button.toolTip = "PurreLyrics"
        }

        refreshOpenDropdownMenu()
    }

    func refreshOpenDropdownMenu() {
        if let summary = currentTrackSummaryProvider(), !summary.isEmpty {
            openTrackTitleView?.update(
                title: summary,
                iconAssetName: currentPlayerIconAssetNameProvider()
            )
        }
        openTransportView?.update(isPlaying: isPlayingProvider())
    }

    // MARK: - Dropdown Menu

    private func showContextMenu() {
        guard let statusItem, let button = statusItem.button else { return }
        let menu = NSMenu()
        menu.minimumWidth = MenuTrackTitleView.menuWidth

        if let summary = currentTrackSummaryProvider(), !summary.isEmpty {
            let titleView = MenuTrackTitleView(
                title: summary,
                iconAssetName: currentPlayerIconAssetNameProvider()
            )
            let titleItem = NSMenuItem()
            titleItem.view = titleView
            menu.addItem(titleItem)
            openTrackTitleView = titleView

            let transportView = MenuTransportControlsView(
                isPlaying: isPlayingProvider(),
                onPrevious: { [weak self] in
                    _ = self?.onPreviousTrack?()
                },
                onTogglePlayPause: { [weak self] in
                    _ = self?.onTogglePlayPause?()
                },
                onNext: { [weak self] in
                    _ = self?.onNextTrack?()
                }
            )
            let transportItem = NSMenuItem()
            transportItem.view = transportView
            menu.addItem(transportItem)
            openTransportView = transportView

            menu.addItem(.separator())
        } else {
            openTrackTitleView = nil
            openTransportView = nil
        }

        let settingsItem = NSMenuItem(
            title: String(localized: "Settings"),
            action: #selector(handleOpenSettings),
            keyEquivalent: ""
        )
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(
            title: String(localized: "Quit"),
            action: #selector(handleQuit),
            keyEquivalent: ""
        )
        quitItem.target = self
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quitItem)

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
        openTrackTitleView = nil
        openTransportView = nil
    }

    @objc private func handleOpenSettings() {
        onOpenSettings?()
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }

    static func makeMenuBarIcon(for style: MenuBarIconStyle) -> NSImage? {
        if let raw = NSImage(named: style.assetName),
           let img = (raw.copy() as? NSImage) ?? Optional(raw) {
            img.isTemplate = true
            let pt: CGFloat = switch style {
            case .star, .purrelyHead: 18
            case .netEase, .appleMusic, .spotify: 17
            }
            img.size = NSSize(width: pt, height: pt)
            return img
        }
        let fallback = NSImage(systemSymbolName: "music.note", accessibilityDescription: "PurreLyrics")
        fallback?.isTemplate = true
        return fallback
    }
}

/// Transparent overlay inside `NSStatusBarButton` that absorbs left/right mouse clicks directly
/// so macOS 26 never draws its click highlight pill animation, while passing ⌘-drags through.
@MainActor
private final class StatusBarGestureOverlayView: NSView {
    var toggleClickMode: PlaybackToggleClickMode = .doubleClick
    var onTogglePlayPauseClick: (() -> Void)?
    var onRightClick: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        let commandHeld = NSEvent.modifierFlags.contains(.command)
            || (NSApp.currentEvent?.modifierFlags.contains(.command) ?? false)
        if commandHeld {
            return nil
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            onRightClick?()
        }
        // Intentionally do not forward to super so NSStatusBarButton never enters highlighted state.
    }

    override func mouseUp(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control),
              !event.modifierFlags.contains(.command) else { return }
        let location = convert(event.locationInWindow, from: nil)
        guard bounds.contains(location) else { return }

        switch toggleClickMode {
        case .singleClick:
            if event.clickCount >= 1 {
                onTogglePlayPauseClick?()
            }
        case .doubleClick:
            if event.clickCount == 2 {
                onTogglePlayPauseClick?()
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        // Handled on mouseUp to avoid premature highlight flash.
    }

    override func rightMouseUp(with event: NSEvent) {
        onRightClick?()
    }
}
