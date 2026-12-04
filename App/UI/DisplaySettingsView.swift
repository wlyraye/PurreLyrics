import AppKit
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
                    title: "Fixed width",
                    subtitle: "Menu bar width; long lines scroll."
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
                    symbol: "sparkles",
                    tint: .purple,
                    title: "Menu bar icon",
                    subtitle: "Icon shown when paused or idle."
                ) {
                    MenuBarIconPicker(selection: $preferences.menuBarIconStyle)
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
                        Button("Reset") {
                            preferences.lyricsOffsetMs = 0
                        }
                        .controlSize(.small)
                        .disabled(preferences.lyricsOffsetMs == 0)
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

private struct MenuBarIconPicker: View {
    @Binding var selection: MenuBarIconStyle

    var body: some View {
        Menu {
            Picker("Menu bar icon", selection: $selection) {
                ForEach(MenuBarIconStyle.allCases) { style in
                    Label {
                        Text(label(for: style))
                    } icon: {
                        Image(nsImage: Self.templateIcon(for: style, size: 16))
                    }
                    .tag(style)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Image(nsImage: Self.templateIcon(for: selection, size: 16))
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 16, height: 16)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                    }
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func label(for style: MenuBarIconStyle) -> LocalizedStringKey {
        switch style {
        case .star: "Star"
        case .purrelyHead: "Purrel Head"
        case .netEase: "NetEase Music"
        case .appleMusic: "Apple Music"
        case .spotify: "Spotify"
        }
    }

    @MainActor private static var iconCache: [MenuBarIconStyle: NSImage] = [:]

    @MainActor
    private static func templateIcon(for style: MenuBarIconStyle, size: CGFloat) -> NSImage {
        if let cached = iconCache[style] {
            return cached
        }
        let image: NSImage
        if let base = NSImage(named: style.assetName),
           let copy = base.copy() as? NSImage {
            image = copy
        } else {
            image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil) ?? NSImage()
        }
        image.isTemplate = true
        image.size = NSSize(width: size, height: size)
        iconCache[style] = image
        return image
    }
}
