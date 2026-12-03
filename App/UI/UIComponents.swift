import AppKit
import PurreLyricsKit
import SwiftUI

// MARK: - Settings Tabs & Pane Sizing

enum SettingsTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case display
    case sources
    case general
    case about

    var id: Self { self }

    static func from(_ rawValue: String) -> SettingsTab {
        SettingsTab(rawValue: rawValue) ?? .display
    }

    var title: String {
        switch self {
        case .display: String(localized: "Display", comment: "Settings tab")
        case .sources: String(localized: "Sources", comment: "Settings tab")
        case .general: String(localized: "General", comment: "Settings tab")
        case .about: String(localized: "About", comment: "Settings tab")
        }
    }

    var symbol: String {
        switch self {
        case .display: "menubar.rectangle"
        case .sources: "music.quarternote.3"
        case .general: "gearshape"
        case .about: "info.circle"
        }
    }
}

@MainActor
final class SettingsHeightReporter {
    private(set) var height: CGFloat?
    var onChange: ((CGFloat) -> Void)?

    func report(_ newHeight: CGFloat) {
        guard newHeight > 0, newHeight != height else { return }
        height = newHeight
        onChange?(newHeight)
    }
}

struct SettingsPane<Content: View>: View {
    static var width: CGFloat { 600 }

    let reporter: SettingsHeightReporter
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(width: Self.width)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { reporter.report($0) }
    }
}

// MARK: - FlexBar-Style Glass Card Components

struct TintedIconBadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: (size * 13 / 28).rounded(), weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(tint.opacity(0.18), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }
}

struct SettingRow<Accessory: View>: View {
    var symbol: String?
    var tint: Color = .accentColor
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let symbol {
                TintedIconBadge(symbol: symbol, tint: tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            accessory
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsCard<Content: View>: View {
    static var cornerRadius: CGFloat { 16 }

    var title: LocalizedStringKey?
    var symbol: String?
    var symbolTint: Color = .secondary
    var footer: LocalizedStringKey?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title {
                HStack(spacing: 7) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(symbolTint)
                            .frame(width: 18)
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.leading, 3)
            }

            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                Color.clear
                    .glassEffect(.regular, in: .rect(cornerRadius: Self.cornerRadius))
            }
            .overlay {
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.065), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }

            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
        }
    }
}

struct InlineNotice: View {
    let text: String
    var symbol = "exclamationmark.triangle.fill"
    var tint: Color = .red

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.subheadline)
        .foregroundStyle(tint)
        .transition(.opacity)
    }
}

// MARK: - App Activation, Relaunch & Window Placement

@MainActor
enum AppActivator {
    static func bringToFront(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

@MainActor
enum AppRelauncher {
    static func relaunch() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let bundlePath = Bundle.main.bundleURL.path
        let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.1; done; open -n \"$1\""
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", script, "--", bundlePath]
        do {
            try proc.run()
            NSApp.terminate(nil)
        } catch {
            Log.app.error("relaunch failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

enum WindowTopLeft {
    static func encode(_ point: CGPoint) -> String {
        "\(Int(point.x.rounded())),\(Int(point.y.rounded()))"
    }

    static func decode(_ raw: String?) -> CGPoint? {
        guard let raw else { return nil }
        let parts = raw.split(separator: ",")
        guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]) else { return nil }
        return CGPoint(x: x, y: y)
    }

    static func frame(size: NSSize, topLeft: CGPoint, visibleFrames: [NSRect]) -> NSRect? {
        let candidate = NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        let fitsAnyScreen = visibleFrames.contains { screen in
            screen.intersects(candidate.insetBy(dx: 40, dy: 40))
        }
        return fitsAnyScreen ? candidate : nil
    }
}

@MainActor
final class AppIconCache {
    static let shared = AppIconCache()
    private var icons: [String: NSImage] = [:]
    private var names: [String: String] = [:]

    func icon(for bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        // Request a high-resolution representation so SwiftUI scales crisply on Retina displays.
        icon.size = NSSize(width: 128, height: 128)
        icons[bundleID] = icon
        return icon
    }

    func displayName(for bundleID: String) -> String? {
        if let cached = names[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        names[bundleID] = name
        return name
    }

    func isInstalled(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
}
