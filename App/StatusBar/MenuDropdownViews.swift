import AppKit
import QuartzCore

/// Fixed-width scrolling track title row for the menu bar dropdown (`NSMenuItem.view`).
/// Uses GPU Core Animation so marquee scrolling runs smoothly even during `NSMenu`'s event-tracking mode,
/// pausing cleanly before every scroll cycle.
@MainActor
final class MenuTrackTitleView: NSView {
    static let menuWidth: CGFloat = 220
    static let rowHeight: CGFloat = 28

    private static let leadingInset: CGFloat = 15
    private static let iconSize: CGFloat = 15
    private static let iconTextGap: CGFloat = 8
    private static let trailingInset: CGFloat = 14
    private static let leftFadeWidth: CGFloat = 6
    private static let rightFadeWidth: CGFloat = 10
    private static let scrollAnimationKey = "purrelyrics.menuTitleMarquee"
    private static let maskAnimationKey = "purrelyrics.menuMaskFade"

    private let iconView = NSImageView()
    private let clipLayer = CALayer()
    private let textLayer = CATextLayer()
    private let fadeMaskLayer = CAGradientLayer()

    private var titleText: String = ""
    private var currentIconAssetName: String?
    private var measuredTextWidth: CGFloat = 0

    init(title: String, iconAssetName: String? = nil) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.menuWidth, height: Self.rowHeight))
        setupViews()
        update(title: title, iconAssetName: iconAssetName)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            textLayer.removeAnimation(forKey: Self.scrollAnimationKey)
            fadeMaskLayer.removeAnimation(forKey: Self.maskAnimationKey)
        } else {
            updateScaleAndAppearance()
            layoutTextAndAnimation(restart: true)
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScaleAndAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateScaleAndAppearance()
    }

    override func layout() {
        super.layout()
        layoutTextAndAnimation(restart: false)
    }

    func update(title: String, iconAssetName: String? = nil) {
        if iconAssetName != currentIconAssetName || iconView.image == nil {
            currentIconAssetName = iconAssetName
            applyPlayerIcon(assetName: iconAssetName)
        }

        guard title != titleText else { return }
        titleText = title

        let font = Self.titleFont
        let attr = NSAttributedString(string: title, attributes: [.font: font])
        measuredTextWidth = ceil(attr.size().width)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textLayer.font = font
        textLayer.fontSize = font.pointSize
        textLayer.string = title
        CATransaction.commit()

        updateScaleAndAppearance()
        layoutTextAndAnimation(restart: true)
    }

    // MARK: - Private Setup & Animation

    private func applyPlayerIcon(assetName: String?) {
        if let assetName, let custom = NSImage(named: assetName) {
            let copy = custom.copy() as? NSImage ?? custom
            copy.isTemplate = true
            copy.size = NSSize(width: Self.iconSize, height: Self.iconSize)
            iconView.image = copy
        } else {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
            iconView.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
                .withSymbolConfiguration(symbolConfig)
        }
    }

    private func setupViews() {
        wantsLayer = true
        autoresizingMask = [.width]

        applyPlayerIcon(assetName: nil)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.imageScaling = .scaleProportionallyDown
        iconView.frame = NSRect(
            x: Self.leadingInset,
            y: floor((Self.rowHeight - Self.iconSize) / 2.0),
            width: Self.iconSize,
            height: Self.iconSize
        )
        addSubview(iconView)

        clipLayer.masksToBounds = true
        layer?.addSublayer(clipLayer)

        textLayer.alignmentMode = .left
        textLayer.truncationMode = .none
        textLayer.isWrapped = false
        textLayer.allowsFontSubpixelQuantization = true
        clipLayer.addSublayer(textLayer)

        fadeMaskLayer.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMaskLayer.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMaskLayer.colors = [
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor,
        ]
    }

    private func updateScaleAndAppearance() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clipLayer.contentsScale = scale
        textLayer.contentsScale = scale
        fadeMaskLayer.contentsScale = scale
        effectiveAppearance.performAsCurrentDrawingAppearance {
            textLayer.foregroundColor = NSColor.labelColor.withAlphaComponent(0.88).cgColor
        }
        CATransaction.commit()
    }

    private func layoutTextAndAnimation(restart: Bool) {
        let viewportX = Self.leadingInset + Self.iconSize + Self.iconTextGap
        let viewportWidth = max(20, bounds.width - viewportX - Self.trailingInset)
        let font = Self.titleFont
        let lineHeight = ceil(font.ascender - font.descender + font.leading) + 1
        let yOrigin = floor((bounds.height - lineHeight) / 2.0)

        let overflows = measuredTextWidth > viewportWidth + 0.5

        let solidBlack = NSColor.black.cgColor
        let clearColor = NSColor.clear.cgColor
        let rightOnlyFade: [CGColor] = [solidBlack, solidBlack, solidBlack, clearColor]
        let bothEdgesFade: [CGColor] = [clearColor, solidBlack, solidBlack, clearColor]
        let leftOnlyFade: [CGColor] = [clearColor, solidBlack, solidBlack, solidBlack]

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clipLayer.frame = CGRect(x: viewportX, y: 0, width: viewportWidth, height: bounds.height)
        if overflows {
            fadeMaskLayer.frame = clipLayer.bounds
            let leftFrac = Double(min(0.12, Self.leftFadeWidth / viewportWidth))
            let rightFrac = Double(min(0.18, Self.rightFadeWidth / viewportWidth))
            fadeMaskLayer.locations = [0.0, NSNumber(value: leftFrac), NSNumber(value: 1.0 - rightFrac), 1.0]
            fadeMaskLayer.colors = rightOnlyFade
            clipLayer.mask = fadeMaskLayer
            textLayer.frame = CGRect(x: 0, y: yOrigin, width: measuredTextWidth + 4, height: lineHeight)
        } else {
            clipLayer.mask = nil
            textLayer.frame = CGRect(x: 0, y: yOrigin, width: measuredTextWidth + 2, height: lineHeight)
        }
        CATransaction.commit()

        guard restart else { return }
        textLayer.removeAnimation(forKey: Self.scrollAnimationKey)
        fadeMaskLayer.removeAnimation(forKey: Self.maskAnimationKey)

        guard overflows, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        // Pause generously before EVERY scroll round with a 100% crisp left edge, glide slowly to the end,
        // hold with a crisp right edge, fade-reset smoothly to origin, then begin the next round's delay.
        let travel = measuredTextWidth - viewportWidth + 2
        let preDelay: TimeInterval = 2.6
        let scrollDuration: TimeInterval = max(2.6, Double(travel) / 18.0)
        let endHold: TimeInterval = 1.6
        let fadeOut: TimeInterval = 0.30
        let fadeIn: TimeInterval = 0.30
        let totalDuration = preDelay + scrollDuration + endHold + fadeOut + fadeIn

        let tStartScroll = preDelay / totalDuration
        let tScrollRamp = min(tStartScroll + 0.03, (preDelay + scrollDuration * 0.5) / totalDuration)
        let tEndScroll = (preDelay + scrollDuration) / totalDuration
        let tEndRamp = max(tScrollRamp, tEndScroll - 0.025)
        let tFadeOutEnd = (preDelay + scrollDuration + endHold + fadeOut) / totalDuration
        let tReset = min(0.999, tFadeOutEnd + 0.001)

        let move = CAKeyframeAnimation(keyPath: "transform.translation.x")
        move.values = [0.0, 0.0, -Double(travel), -Double(travel), 0.0, 0.0]
        move.keyTimes = [
            0.0,
            NSNumber(value: tStartScroll),
            NSNumber(value: tEndScroll),
            NSNumber(value: tFadeOutEnd),
            NSNumber(value: tReset),
            1.0,
        ]
        move.timingFunctions = [
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .linear),
        ]

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [1.0, 1.0, 0.0, 0.0, 1.0]
        opacity.keyTimes = [
            0.0,
            NSNumber(value: (preDelay + scrollDuration + endHold) / totalDuration),
            NSNumber(value: tFadeOutEnd),
            NSNumber(value: tReset),
            1.0,
        ]

        let group = CAAnimationGroup()
        group.animations = [move, opacity]
        group.duration = totalDuration
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        textLayer.add(group, forKey: Self.scrollAnimationKey)

        // Keep the leading edge completely sharp while paused at origin; fade it gently only during scroll.
        let maskColors = CAKeyframeAnimation(keyPath: "colors")
        maskColors.values = [
            rightOnlyFade,
            rightOnlyFade,
            bothEdgesFade,
            bothEdgesFade,
            leftOnlyFade,
            leftOnlyFade,
            rightOnlyFade,
            rightOnlyFade,
        ]
        maskColors.keyTimes = [
            0.0,
            NSNumber(value: tStartScroll),
            NSNumber(value: tScrollRamp),
            NSNumber(value: tEndRamp),
            NSNumber(value: tEndScroll),
            NSNumber(value: tFadeOutEnd),
            NSNumber(value: tReset),
            1.0,
        ]
        maskColors.duration = totalDuration
        maskColors.repeatCount = .infinity
        maskColors.isRemovedOnCompletion = false
        fadeMaskLayer.add(maskColors, forKey: Self.maskAnimationKey)
    }

    private static var titleFont: NSFont {
        NSFont.systemFont(ofSize: 13, weight: .medium)
    }
}

/// Interactive transport bar (Previous / Play-Pause / Next) embedded below the track title in the dropdown menu.
@MainActor
final class MenuTransportControlsView: NSView {
    static let rowHeight: CGFloat = 40

    private let pillBackground = NSView()
    private let previousButton: MenuTransportIconButton
    private let playPauseButton: MenuTransportIconButton
    private let nextButton: MenuTransportIconButton

    private var currentIsPlaying: Bool

    init(
        isPlaying: Bool,
        onPrevious: @escaping () -> Void,
        onTogglePlayPause: @escaping () -> Void,
        onNext: @escaping () -> Void
    ) {
        self.currentIsPlaying = isPlaying
        self.previousButton = MenuTransportIconButton(
            symbolName: "backward.fill",
            pointSize: 13.5,
            isPrimary: false,
            accessibilityTitle: String(localized: "Previous Track"),
            action: onPrevious
        )
        self.playPauseButton = MenuTransportIconButton(
            symbolName: isPlaying ? "pause.fill" : "play.fill",
            pointSize: 16,
            isPrimary: true,
            accessibilityTitle: isPlaying ? String(localized: "Pause") : String(localized: "Play"),
            action: onTogglePlayPause
        )
        self.nextButton = MenuTransportIconButton(
            symbolName: "forward.fill",
            pointSize: 13.5,
            isPrimary: false,
            accessibilityTitle: String(localized: "Next Track"),
            action: onNext
        )
        super.init(frame: NSRect(x: 0, y: 0, width: MenuTrackTitleView.menuWidth, height: Self.rowHeight))
        setupLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func update(isPlaying: Bool) {
        guard isPlaying != currentIsPlaying else { return }
        currentIsPlaying = isPlaying
        playPauseButton.updateSymbol(
            name: isPlaying ? "pause.fill" : "play.fill",
            accessibilityTitle: isPlaying ? String(localized: "Pause") : String(localized: "Play")
        )
    }

    private func setupLayout() {
        wantsLayer = true
        autoresizingMask = [.width]

        pillBackground.wantsLayer = true
        pillBackground.layer?.cornerRadius = 10
        pillBackground.layer?.cornerCurve = .continuous
        pillBackground.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pillBackground)

        let stack = NSStackView(views: [previousButton, playPauseButton, nextButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fillEqually
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        pillBackground.addSubview(stack)

        NSLayoutConstraint.activate([
            pillBackground.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            pillBackground.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            pillBackground.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            pillBackground.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),

            stack.leadingAnchor.constraint(equalTo: pillBackground.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: pillBackground.trailingAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: pillBackground.topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: pillBackground.bottomAnchor, constant: -2),
        ])

        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            pillBackground.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
            pillBackground.layer?.borderWidth = 0.5
            pillBackground.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
        }
    }
}

/// Tactile hover/press icon button designed specifically for `NSMenuItem.view` event-tracking mode.
@MainActor
private final class MenuTransportIconButton: NSView {
    private let imageView = NSImageView()
    private let pointSize: CGFloat
    private let isPrimary: Bool
    private let onAction: () -> Void

    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    init(
        symbolName: String,
        pointSize: CGFloat,
        isPrimary: Bool,
        accessibilityTitle: String,
        action: @escaping () -> Void
    ) {
        self.pointSize = pointSize
        self.isPrimary = isPrimary
        self.onAction = action
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        setAccessibilityRole(.button)
        setAccessibilityLabel(accessibilityTitle)

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleNone
        imageView.contentTintColor = .labelColor
        addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 28),
        ])

        updateSymbol(name: symbolName, accessibilityTitle: accessibilityTitle)
        updateVisualState()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func updateSymbol(name: String, accessibilityTitle: String) {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        imageView.image = NSImage(systemSymbolName: name, accessibilityDescription: accessibilityTitle)?
            .withSymbolConfiguration(config)
        setAccessibilityLabel(accessibilityTitle)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateVisualState()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateVisualState()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        updateVisualState()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        updateVisualState()
    }

    override func mouseUp(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(loc)
        isPressed = false
        updateVisualState()
        if inside {
            onAction()
        }
    }

    private func updateVisualState() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let bgAlpha: CGFloat
            if isPressed {
                bgAlpha = isPrimary ? 0.20 : 0.16
            } else if isHovered {
                bgAlpha = isPrimary ? 0.12 : 0.09
            } else {
                bgAlpha = 0.0
            }
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(bgAlpha).cgColor
            imageView.contentTintColor = isPrimary
                ? .labelColor
                : NSColor.labelColor.withAlphaComponent(isHovered || isPressed ? 0.95 : 0.82)
        }
    }
}
