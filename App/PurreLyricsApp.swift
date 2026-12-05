import AppKit
import PurreLyricsKit
import SwiftUI

@main
enum PurreLyricsMain {
    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let coordinator = LyricsCoordinator()
    private var settingsController: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.0"
        Log.app.notice("PurreLyrics \(version, privacy: .public) launched")

        coordinator.onOpenSettings = { [weak self] tab in
            self?.openSettings(tab: tab)
        }

        installMainMenu()
        coordinator.start()

        if case .settings(let tab) = RelaunchTarget.consume() {
            openSettings(tab: tab)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            await coordinator.shutdown()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func openSettings(tab: String? = nil) {
        if let tab {
            coordinator.preferences.selectedSettingsTab = tab
        }
        if settingsController == nil {
            let controller = SettingsWindowController(coordinator: coordinator)
            controller.onClose = { [weak self, weak controller] in
                guard let self, self.settingsController === controller else { return }
                self.settingsController = nil
            }
            settingsController = controller
        }
        settingsController?.show()
    }

    @objc private func menuOpenSettings(_ sender: Any?) { openSettings() }
    @objc private func menuOpenAbout(_ sender: Any?) { openSettings(tab: SettingsTab.about.rawValue) }
    @objc private func menuHideApp(_ sender: Any?) { NSApp.hide(sender) }
    @objc private func menuHideOthers(_ sender: Any?) { NSApp.hideOtherApplications(sender) }
    @objc private func menuShowAll(_ sender: Any?) { NSApp.unhideAllApplications(sender) }

    private func installMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu(title: "PurreLyrics")
        let appHolder = NSMenuItem(title: "PurreLyrics", action: nil, keyEquivalent: "")
        appHolder.submenu = appMenu
        appMenu.addItem(makeMenuItem(String(localized: "About PurreLyrics"), #selector(menuOpenAbout(_:)), key: "", target: self))
        appMenu.addItem(.separator())
        appMenu.addItem(makeMenuItem(String(localized: "Settings…"), #selector(menuOpenSettings(_:)), key: ",", target: self))
        appMenu.addItem(.separator())
        appMenu.addItem(makeMenuItem(String(localized: "Hide PurreLyrics"), #selector(menuHideApp(_:)), key: "h", target: self))
        appMenu.addItem(makeMenuItem(String(localized: "Hide Others"), #selector(menuHideOthers(_:)), key: "", target: self))
        appMenu.addItem(makeMenuItem(String(localized: "Show All"), #selector(menuShowAll(_:)), key: "", target: self))
        appMenu.addItem(.separator())
        appMenu.addItem(makeMenuItem(String(localized: "Quit PurreLyrics"), #selector(NSApplication.terminate(_:)), key: "q"))
        main.addItem(appHolder)

        let editMenu = NSMenu(title: String(localized: "Edit"))
        let editHolder = NSMenuItem(title: String(localized: "Edit"), action: nil, keyEquivalent: "")
        editHolder.submenu = editMenu
        editMenu.addItem(makeMenuItem(String(localized: "Copy"), #selector(NSText.copy(_:)), key: "c"))
        editMenu.addItem(makeMenuItem(String(localized: "Paste"), #selector(NSText.paste(_:)), key: "v"))
        editMenu.addItem(makeMenuItem(String(localized: "Select All"), #selector(NSText.selectAll(_:)), key: "a"))
        main.addItem(editHolder)

        let winMenu = NSMenu(title: String(localized: "Window"))
        let winHolder = NSMenuItem(title: String(localized: "Window"), action: nil, keyEquivalent: "")
        winHolder.submenu = winMenu
        winMenu.addItem(makeMenuItem(String(localized: "Close Window"), #selector(NSWindow.performClose(_:)), key: "w"))
        main.addItem(winHolder)

        NSApp.mainMenu = main
        NSApp.windowsMenu = winMenu
    }

    private func makeMenuItem(_ title: String, _ action: Selector, key: String, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : [.command]
        item.target = target
        return item
    }
}
