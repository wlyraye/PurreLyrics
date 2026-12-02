import AppKit
import PurreLyricsKit
import SwiftUI

struct MusicSourcesSettingsView: View {
    let coordinator: LyricsCoordinator

    var body: some View {
        @Bindable var preferences = coordinator.preferences

        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(
                title: "Music Sources",
                symbol: "music.quarternote.3",
                symbolTint: .pink,
                footer: "Only enabled players show lyrics; browsers are ignored."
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
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 20)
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
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Toggle(localizedName, isOn: $isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
