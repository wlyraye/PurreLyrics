import AppKit
import PurreLyricsKit
import SwiftUI

struct AboutSettingsView: View {
    var body: some View {
        VStack(spacing: 20) {
            header
                .padding(.top, 10)

            SettingsCard(
                title: "Lightweight & Private",
                symbol: "leaf.fill",
                symbolTint: .green
            ) {
                AboutFeatureRow(
                    symbol: "internaldrive",
                    tint: .blue,
                    title: "Zero Disk Footprint",
                    subtitle: "Lyrics are cached exclusively in memory (LRU) and never written to your Music folder."
                )
                Divider()
                    .opacity(0.45)
                AboutFeatureRow(
                    symbol: "checkmark.shield",
                    tint: .green,
                    title: "No System Permissions Needed",
                    subtitle: "Works natively without Accessibility, Screen Recording, or cross-app data prompts."
                )
                Divider()
                    .opacity(0.45)
                AboutFeatureRow(
                    symbol: "puzzlepiece.extension",
                    tint: .indigo,
                    title: "Extensible Player Architecture",
                    subtitle: "Built on MusicSourcePlugin with zero third-party lyric scrapers."
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Text(verbatim: "PurreLyrics")
                        .font(.title2.weight(.bold))
                    Text(Self.versionString)
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Color.primary.opacity(0.065), in: .capsule)
                        .textSelection(.enabled)
                }

                Text(Self.creditText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .tint(.accentColor)
            }
        }
    }

    private static let creditText: AttributedString = (try? AttributedString(
        markdown: "Created by [Qixiang Liu](https://github.com/wlyraye)"
    )) ?? AttributedString("Created by Qixiang Liu")

    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        return String(localized: "Version \(version)", comment: "About tab: version")
    }
}

private struct AboutFeatureRow: View {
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
