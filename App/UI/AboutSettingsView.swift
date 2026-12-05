import AppKit
import SwiftUI

struct AboutSettingsView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: Self.bundleAppIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 21.5, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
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

                Text("Purrely artwork belongs to Yu-Gi-Oh! (© Studio Dice/SHUEISHA, TV TOKYO, KONAMI).")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 28)
    }

    private static let creditText: AttributedString = (try? AttributedString(
        markdown: "Created by [Qixiang Liu](https://github.com/wlyraye)"
    )) ?? AttributedString("Created by Qixiang Liu")

    private static var bundleAppIcon: NSImage {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApp.applicationIconImage
    }

    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0.2.0"
        return String(localized: "Version \(version)", comment: "About tab: version")
    }
}
