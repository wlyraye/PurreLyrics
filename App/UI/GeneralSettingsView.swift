import AppKit
import PurreLyricsKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    let preferences: UserPreferences

    var body: some View {
        @Bindable var preferences = preferences

        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(title: "General", symbol: "gearshape", symbolTint: .secondary) {
                SettingRow(
                    symbol: "hand.tap",
                    tint: .indigo,
                    title: "Left-click to play/pause"
                ) {
                    Picker("Left-click to play/pause", selection: $preferences.playbackToggleClickMode) {
                        Text("Single-click").tag(PlaybackToggleClickMode.singleClick)
                        Text("Double-click").tag(PlaybackToggleClickMode.doubleClick)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                Divider()
                    .opacity(0.45)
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
}

private struct LanguageRow: View {
    @State private var selection = AppLanguage.current()

    var body: some View {
        SettingRow(
            symbol: "globe",
            tint: .blue,
            title: "Language"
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
                title: "Launch at login"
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
                        text: String(localized: "Allow PurreLyrics in Login Items Settings."),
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
