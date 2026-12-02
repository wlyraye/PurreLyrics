import AppKit
import PurreLyricsKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    let coordinator: LyricsCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(title: "How PurreLyrics Works", symbol: "sparkles", symbolTint: .blue) {
                VStack(alignment: .leading, spacing: 11) {
                    GuideRow(
                        symbol: "hand.tap.fill",
                        tint: .blue,
                        text: "Double-click the menu bar lyric to pause or resume."
                    )
                    Divider()
                        .opacity(0.45)
                    GuideRow(
                        symbol: "contextualmenu.and.cursorarrow",
                        tint: .indigo,
                        text: "Right-click the lyric or icon for Settings and Quit."
                    )
                    Divider()
                        .opacity(0.45)
                    GuideRow(
                        symbol: "command",
                        tint: .purple,
                        text: "Turn off built-in menu bar lyrics in NetEase Music."
                    )
                }
            }

            SettingsCard(title: "General", symbol: "gearshape", symbolTint: .secondary) {
                LanguageRow()
                Divider()
                    .opacity(0.45)
                LaunchAtLoginRow()
            }

            SettingsCard(title: "Features", symbol: "leaf.fill", symbolTint: .green) {
                FeatureRow(
                    symbol: "internaldrive",
                    tint: .blue,
                    title: "Zero Disk Footprint",
                    subtitle: "Lyrics stay in memory only, never saved to disk."
                )
                Divider()
                    .opacity(0.45)
                FeatureRow(
                    symbol: "checkmark.shield",
                    tint: .green,
                    title: "No Permissions Needed",
                    subtitle: "No Accessibility, Screen Recording, or data prompts."
                )
                Divider()
                    .opacity(0.45)
                FeatureRow(
                    symbol: "puzzlepiece.extension",
                    tint: .indigo,
                    title: "Extensible Players",
                    subtitle: "Plugin-based player support with no external scrapers."
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 20)
    }
}

private struct FeatureRow: View {
    let symbol: String
    let tint: Color
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey

    var body: some View {
        SettingRow(symbol: symbol, tint: tint, title: title, subtitle: subtitle) {
            EmptyView()
        }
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
                .lineLimit(1)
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
            subtitle: "Relaunches PurreLyrics to apply."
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
                subtitle: "Start automatically when you sign in."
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
