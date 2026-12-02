import AppKit
import PurreLyricsKit
import QuartzCore

/// Manages PurreLyrics's single `NSStatusItem` (`PurreLyricsBarItem`), switching cleanly between
/// the monochrome Purrely template icon and pure adaptive-width scrolling lyrics.
@MainActor
final class StatusBarHost: NSObject {
    static let autosaveName = "PurreLyricsItem"
    static let accessibilityIdentifier = "PurreLyricsBarItem"

    var onTogglePlayPause: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var currentTrackSummaryProvider: () -> String? = { nil }

    private var statusItem: NSStatusItem?
    private var iconImageView: NSImageView?
    private var lyricView: MarqueeLyricView?

    func install() {
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = Self.autosaveName
        item.isVisible = true

        if let button = item.button {
            button.setAccessibilityIdentifier(Self.accessibilityIdentifier)
            button.setAccessibilityLabel("PurreLyrics")
            (button.cell as? NSButtonCell)?.highlightsBy = []
            button.target = self
            button.action = #selector(handleStatusButtonEvent(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])

            let iv = NSImageView()
            if let customIcon = NSImage(named: "MenuBarIcon") {
                customIcon.isTemplate = true
                customIcon.size = NSSize(width: 18, height: 18)
                iv.image = customIcon
            } else {
                iv.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "PurreLyrics")
            }
            iv.imageScaling = .scaleProportionallyDown
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.setAccessibilityElement(false)
            button.addSubview(iv)

            let lv = MarqueeLyricView(frame: button.bounds)
            lv.autoresizingMask = [.width, .height]
            lv.isHidden = true
            lv.setAccessibilityElement(false)
            button.addSubview(lv)

            NSLayoutConstraint.activate([
                iv.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 18),
                iv.heightAnchor.constraint(equalToConstant: 18),
            ])

            iconImageView = iv
            lyricView = lv
        }

        statusItem = item
    }

    func apply(state: MenuBarDisplayState, maxBarWidth: Double, fontSize: Double) {
        guard let statusItem, let button = statusItem.button else { return }

        switch state {
        case .icon:
            lyricView?.reset()
            lyricView?.isHidden = true
            iconImageView?.isHidden = false
            if statusItem.length != NSStatusItem.squareLength {
                statusItem.length = NSStatusItem.squareLength
            }
            button.toolTip = "PurreLyrics"

        case .lyric(let text, let lineDuration, let isPaused):
            iconImageView?.isHidden = true
            guard let lyricView else { return }
            lyricView.isHidden = false

            let desiredLength = lyricView.configure(
                text: text,
                fontSize: CGFloat(fontSize),
                maxBarWidth: CGFloat(maxBarWidth),
                lineDuration: lineDuration,
                isPaused: isPaused
            )
            if abs(statusItem.length - desiredLength) > 0.5 {
                statusItem.length = desiredLength
                lyricView.frame = button.bounds
                lyricView.needsLayout = true
                lyricView.layoutSubtreeIfNeeded()
            }
            button.toolTip = text
        }
    }

    // MARK: - Mouse Gesture Dispatch

    @objc private func handleStatusButtonEvent(_ sender: Any?) {
        guard let event = NSApp.currentEvent else { return }

        let isRightClick = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))

        if isRightClick {
            showContextMenu()
            return
        }

        if event.type == .leftMouseUp, event.clickCount == 2 {
            pulseDoubleClickFeedback()
            onTogglePlayPause?()
        }
    }

    private func pulseDoubleClickFeedback() {
        guard let button = statusItem?.button else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.08
            button.animator().alphaValue = 0.45
        } completionHandler: {
            Task { @MainActor in
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.12
                    button.animator().alphaValue = 1.0
                }
            }
        }
    }

    private func showContextMenu() {
        guard let statusItem, let button = statusItem.button else { return }
        let menu = NSMenu()

        if let summary = currentTrackSummaryProvider(), !summary.isEmpty {
            let trackItem = NSMenuItem(title: summary, action: nil, keyEquivalent: "")
            trackItem.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
            trackItem.isEnabled = false
            menu.addItem(trackItem)
            menu.addItem(.separator())
        }

        let settingsItem = NSMenuItem(
            title: String(localized: "Settings…"),
            action: #selector(handleOpenSettings),
            keyEquivalent: ""
        )
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: String(localized: "Quit PurreLyrics"),
            action: #selector(handleQuit),
            keyEquivalent: ""
        )
        quitItem.target = self
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quitItem)

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func handleOpenSettings() {
        onOpenSettings?()
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }
}
