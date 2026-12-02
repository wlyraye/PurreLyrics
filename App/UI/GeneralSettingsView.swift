import AppKit
import PurreLyricsKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    let coordinator: LyricsCoordinator

    var body: some View {
        @Bindable var preferences = coordinator.preferences

        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(title: "How PurreLyrics Works", symbol: "sparkles", symbolTint: .blue) {
                VStack(alignment: .leading, spacing: 11) {
                    GuideRow(
                        symbol: "hand.tap.fill",
                        tint: .blue,
                        text: "Double-click the menu bar lyric to pause or resume playback."
                    )
                    Divider()
                        .opacity(0.45)
                    GuideRow(
                        symbol: "contextualmenu.and.cursorarrow",
                        tint: .indigo,
                        text: "Right-click the lyric or Purrely icon to open Settings or quit."
                    )
                    Divider()
                        .opacity(0.45)
                    GuideRow(
                        symbol: "command",
                        tint: .purple,
                        text: "Turn off built-in menu bar lyrics inside NetEase Music so only pure lyrics stay."
                    )
                }
            }

            SettingsCard(title: "Menu Bar Display", symbol: "menubar.rectangle", symbolTint: .indigo) {
                SettingRow(
                    symbol: "arrow.left.and.right.square",
                    tint: .blue,
                    title: "Maximum width",
                    subtitle: "Long lyric lines scroll smoothly inside this width."
                ) {
                    HStack(spacing: 10) {
                        Slider(
                            value: $preferences.maxBarWidth,
                            in: UserPreferences.minAllowedWidth...UserPreferences.maxAllowedWidth,
                            step: 10
                        )
                        .frame(width: 150)

                        Text("\(Int(preferences.maxBarWidth)) pt")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                Divider()
                    .opacity(0.45)

                SettingRow(
                    symbol: "textformat.size",
                    tint: .cyan,
                    title: "Font size",
                    subtitle: "Adjust menu bar lyric text size."
                ) {
                    Picker("Font size", selection: $preferences.fontSize) {
                        Text("12 pt").tag(12.0)
                        Text("13 pt").tag(13.0)
                        Text("14 pt").tag(14.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }

                Divider()
                    .opacity(0.45)

                SettingRow(
                    symbol: "pause.circle",
                    tint: .indigo,
                    title: "When paused",
                    subtitle: "Exiting all music apps always collapses back to the Purrely icon."
                ) {
                    Picker("When paused", selection: $preferences.pausedDisplayMode) {
                        Text("Collapse to icon").tag(PausedDisplayMode.collapseToIcon)
                        Text("Keep last lyric").tag(PausedDisplayMode.keepLastLyricUntilQuit)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }

                Divider()
                    .opacity(0.45)

                SettingRow(
                    symbol: "timer",
                    tint: .orange,
                    title: "Timing offset",
                    subtitle: "Fine-tune lyric synchronization in milliseconds."
                ) {
                    HStack(spacing: 8) {
                        Text(Self.formattedOffset(preferences.lyricsOffsetMs))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 66, alignment: .trailing)
                        Stepper(
                            "",
                            value: $preferences.lyricsOffsetMs,
                            in: -3000...3000,
                            step: 200
                        )
                        .labelsHidden()
                        if preferences.lyricsOffsetMs != 0 {
                            Button("Reset") {
                                preferences.lyricsOffsetMs = 0
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            SettingsCard(
                title: "Music Sources",
                symbol: "music.quarternote.3",
                symbolTint: .pink,
                footer: "Only enabled music players trigger menu bar lyrics; browsers and video apps are ignored."
            ) {
                ForEach(Array(coordinator.registry.plugins.enumerated()), id: \.element.descriptor.id) { index, plugin in
                    if index > 0 {
                        Divider()
                            .opacity(0.45)
                    }
                    PlayerSourceRow(
                        descriptor: plugin.descriptor,
                        isEnabled: Binding(
                            get: { preferences.isPlayerEnabled(plugin.descriptor.id) },
                            set: { preferences.setPlayer(plugin.descriptor.id, enabled: $0) }
                        )
                    )
                }
            }

            SettingsCard(title: "General", symbol: "gearshape", symbolTint: .secondary) {
                LanguageRow()
                Divider()
                    .opacity(0.45)
                LaunchAtLoginRow()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 20)
    }

    private static func formattedOffset(_ ms: Int) -> String {
        if ms > 0 { return "+\(ms) ms" }
        return "\(ms) ms"
    }
}

private struct PlayerSourceRow: View {
    let descriptor: PlayerDescriptor
    @Binding var isEnabled: Bool

    var body: some View {
        let localizedName = AppIconCache.shared.displayName(for: descriptor.bundleIdentifier) ?? descriptor.displayName
        let appIcon = AppIconCache.shared.icon(for: descriptor.bundleIdentifier)
        let installed = AppIconCache.shared.isInstalled(descriptor.bundleIdentifier)

        HStack(alignment: .center, spacing: 12) {
            if let appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
            } else {
                TintedIconBadge(symbol: "music.note", tint: .pink)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: localizedName)
                    .font(.body.weight(.medium))
                Text(installed ? LocalizedStringKey("Installed · Official lyrics only") : LocalizedStringKey("Not installed"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Toggle(localizedName, isOn: $isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct GuideRow: View {
    let symbol: String
    let tint: Color
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            TintedIconBadge(symbol: symbol, tint: tint, size: 26)
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LanguageRow: View {
    @State private var selection = AppLanguage.current()

    var body: some View {
        SettingRow(
            symbol: "globe",
            tint: .blue,
            title: "Language",
            subtitle: "Changing the language automatically relaunches PurreLyrics."
        ) {
            Picker("Language", selection: Binding(
                get: { selection },
                set: { newValue in
                    guard newValue != selection else { return }
                    selection = newValue
                    newValue.apply()
                    RelaunchTarget.save(.settings(tab: SettingsTab.general.rawValue))
                    AppRelauncher.relaunch()
                }
            )) {
                Text("Follow System").tag(AppLanguage.system)
                Text(verbatim: "English").tag(AppLanguage.english)
                Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
        .onAppear { selection = AppLanguage.current() }
    }
}

private struct LaunchAtLoginRow: View {
    @State private var status = SMAppService.mainApp.status
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingRow(
                symbol: "power",
                tint: .green,
                title: "Launch at login",
                subtitle: "Automatically start PurreLyrics when you sign in."
            ) {
                Toggle("Launch at login", isOn: Binding(get: { status == .enabled }, set: { setEnabled($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            if let errorMessage {
                InlineNotice(text: errorMessage)
            } else if status == .requiresApproval {
                HStack(spacing: 8) {
                    InlineNotice(
                        text: String(localized: "Allow PurreLyrics to launch at login in System Settings."),
                        symbol: "exclamationmark.circle.fill",
                        tint: .secondary
                    )
                    Button("Open Login Items Settings") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.link)
                        .font(.subheadline)
                }
            }
        }
        .animation(.snappy, value: errorMessage)
        .onAppear { status = SMAppService.mainApp.status }
    }

    private func setEnabled(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
            errorMessage = nil
        } catch {
            let reason = error.localizedDescription
            errorMessage = enabled
                ? String(localized: "Couldn’t turn on launch at login: \(reason)")
                : String(localized: "Couldn’t turn off launch at login: \(reason)")
        }
        status = service.status
    }
}
