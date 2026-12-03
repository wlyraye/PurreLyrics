import AppKit
import PurreLyricsKit
import SwiftUI

struct MusicSourcesSettingsView: View {
    let coordinator: LyricsCoordinator

    @State private var draggingID: String?
    @State private var dragTranslationY: CGFloat = 0
    @State private var dragOriginBaselineY: CGFloat = 0
    @State private var rowHeights: [String: CGFloat] = [:]

    private let rowSpacing: CGFloat = 12
    private let dividerHeight: CGFloat = 1

    var body: some View {
        @Bindable var preferences = coordinator.preferences
        let orderedPlugins = preferences.orderedPlugins(from: coordinator.registry)

        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(
                title: "Music Sources",
                symbol: "music.quarternote.3",
                symbolTint: .pink,
                footer: "Drag to set priority when multiple sources play at once."
            ) {
                VStack(alignment: .leading, spacing: rowSpacing) {
                    ForEach(Array(orderedPlugins.enumerated()), id: \.element.descriptor.id) { index, plugin in
                        let id = plugin.descriptor.id
                        if index > 0 {
                            Divider()
                                .opacity(draggingID == nil ? 0.45 : 0.25)
                        }

                        PlayerSourceRow(
                            descriptor: plugin.descriptor,
                            isDragging: draggingID == id,
                            appleMusicAuthStatus: id == AppleMusicPlugin.playerID ? coordinator.appleMusicAuth.status : nil,
                            isEnabled: Binding(
                                get: { preferences.isPlayerEnabled(id) },
                                set: { preferences.setPlayer(id, enabled: $0) }
                            ),
                            onAppleMusicSignIn: {
                                coordinator.presentAppleMusicSignIn()
                            },
                            onAppleMusicSignOut: {
                                coordinator.signOutAppleMusic()
                            },
                            dragGesture: makeReorderGesture(for: id, orderedIDs: orderedPlugins.map(\.descriptor.id))
                        )
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            if height > 0 {
                                rowHeights[id] = height
                            }
                        }
                        .offset(y: draggingID == id ? dragTranslationY : 0)
                        .zIndex(draggingID == id ? 10 : 0)
                    }
                }
                .coordinateSpace(name: "sourcesReorderSpace")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 20)
    }

    private func makeReorderGesture(for id: String, orderedIDs: [String]) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("sourcesReorderSpace"))
            .onChanged { value in
                if draggingID != id {
                    draggingID = id
                    dragOriginBaselineY = 0
                    NSCursor.closedHand.set()
                }

                let currentOrder = coordinator.preferences.orderedPlugins(from: coordinator.registry).map(\.descriptor.id)
                guard let currentIndex = currentOrder.firstIndex(of: id) else { return }

                let stride = (rowHeights[id] ?? 42) + rowSpacing * 2 + dividerHeight
                let relativeY = value.translation.height - dragOriginBaselineY

                if relativeY > stride * 0.5, currentIndex + 1 < currentOrder.count {
                    withAnimation(.snappy(duration: 0.2)) {
                        coordinator.preferences.movePlayer(id: id, toIndex: currentIndex + 1, in: coordinator.registry)
                    }
                    dragOriginBaselineY += stride
                    dragTranslationY = value.translation.height - dragOriginBaselineY
                } else if relativeY < -stride * 0.5, currentIndex - 1 >= 0 {
                    withAnimation(.snappy(duration: 0.2)) {
                        coordinator.preferences.movePlayer(id: id, toIndex: currentIndex - 1, in: coordinator.registry)
                    }
                    dragOriginBaselineY -= stride
                    dragTranslationY = value.translation.height - dragOriginBaselineY
                } else {
                    dragTranslationY = relativeY
                }
            }
            .onEnded { _ in
                withAnimation(.snappy(duration: 0.2)) {
                    dragTranslationY = 0
                    dragOriginBaselineY = 0
                    draggingID = nil
                }
                NSCursor.arrow.set()
            }
    }
}

private struct PlayerSourceRow<Drag: Gesture>: View {
    let descriptor: PlayerDescriptor
    let isDragging: Bool
    let appleMusicAuthStatus: AppleMusicAuthStatus?
    @Binding var isEnabled: Bool
    let onAppleMusicSignIn: () -> Void
    let onAppleMusicSignOut: () -> Void
    let dragGesture: Drag

    @State private var isHoveringHandle = false

    var body: some View {
        let localizedName: String = if descriptor.id == AppleMusicPlugin.playerID {
            "Apple Music"
        } else {
            AppIconCache.shared.displayName(for: descriptor.bundleIdentifier) ?? descriptor.displayName
        }
        let appIcon = AppIconCache.shared.icon(for: descriptor.bundleIdentifier)
        let installed = AppIconCache.shared.isInstalled(descriptor.bundleIdentifier)

        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isDragging || isHoveringHandle ? .primary : .tertiary)
                .frame(width: 22, height: 28)
                .contentShape(Rectangle())
                .help(String(localized: "Drag to reorder priority"))
                .onHover { hovering in
                    isHoveringHandle = hovering
                    if !isDragging {
                        if hovering {
                            NSCursor.openHand.set()
                        } else {
                            NSCursor.arrow.set()
                        }
                    }
                }
                .gesture(dragGesture)

            if let appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 34, height: 34)
            } else {
                TintedIconBadge(symbol: "music.note", tint: .pink, size: 32)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: localizedName)
                    .font(.body.weight(.medium))
                Text(subtitleText(installed: installed))
                    .font(.callout)
                    .foregroundStyle(subtitleColor(installed: installed))
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            if let authStatus = appleMusicAuthStatus, installed {
                appleMusicAuthButton(for: authStatus)
            }

            Toggle(localizedName, isOn: $isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .background {
            if isDragging {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func subtitleText(installed: Bool) -> String {
        guard installed else {
            return String(localized: "Not installed")
        }
        guard let authStatus = appleMusicAuthStatus else {
            return String(localized: "Installed")
        }
        switch authStatus {
        case .signedOut:
            return String(localized: "Installed · Sign in required")
        case .signedIn(let storefront):
            if let storefront, !storefront.isEmpty {
                return String(format: String(localized: "Installed · Signed in (%@)"), storefront.uppercased())
            }
            return String(localized: "Installed · Signed in")
        case .expired:
            return String(localized: "Installed · Sign-in expired")
        }
    }

    private func subtitleColor(installed: Bool) -> Color {
        if installed, appleMusicAuthStatus == .expired {
            return .orange
        }
        return .secondary
    }

    @ViewBuilder
    private func appleMusicAuthButton(for status: AppleMusicAuthStatus) -> some View {
        switch status {
        case .signedOut:
            Button("Sign In", action: onAppleMusicSignIn)
                .buttonStyle(.bordered)
                .controlSize(.small)
        case .expired:
            Button("Reconnect", action: onAppleMusicSignIn)
                .buttonStyle(.bordered)
                .controlSize(.small)
        case .signedIn:
            Button("Sign Out", action: onAppleMusicSignOut)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }
}
