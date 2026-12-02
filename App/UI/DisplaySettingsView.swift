import PurreLyricsKit
import SwiftUI

struct DisplaySettingsView: View {
    let coordinator: LyricsCoordinator

    var body: some View {
        @Bindable var preferences = coordinator.preferences

        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(title: "Menu Bar Display", symbol: "menubar.rectangle", symbolTint: .indigo) {
                SettingRow(
                    symbol: "arrow.left.and.right.square",
                    tint: .blue,
                    title: "Maximum width",
                    subtitle: "Long lines scroll inside this width."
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
                    subtitle: "Menu bar lyric text size."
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
                    subtitle: "Quitting players restores the icon."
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
                    subtitle: "Shift lyric sync in milliseconds."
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
