import AppKit
import QuartzCore

/// Layer-backed view rendering pure menu bar lyrics with compact width clamping and WindowServer GPU marquee scrolling.
@MainActor
final class MarqueeLyricView: NSView {
    static let horizontalPadding: CGFloat = 7
    private static let fadeEdgeWidth: CGFloat = 6
    private static let marqueeAnimationKey = "purrelyrics.marquee"

    private let clipLayer = CALayer()
    private let textLayer = CATextLayer()
    private let fadeMaskLayer = CAGradientLayer()

    private var currentText: String = ""
    private var currentFontSize: CGFloat = 13
    private var currentMaxWidth: CGFloat = 180
    private var currentLineDuration: TimeInterval = 4.0
    private var currentIsPaused: Bool = false
    private var measuredTextWidth: CGFloat = 0
    private var lastLaidOutWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Pass all mouse clicks and ⌘-drags directly through to the owning `NSStatusBarButton`.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateScaleAndAppearance()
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
        let widthChanged = abs(bounds.width - lastLaidOutWidth) > 0.5
        lastLaidOutWidth = bounds.width
        layoutLayersAndAnimation(restartAnimation: widthChanged)
    }

    /// Configures the lyric text and returns the fixed `NSStatusItem.length` configured by the user.
    @discardableResult
    func configure(
        text: String,
        fontSize: CGFloat,
        fixedWidth: CGFloat,
        lineDuration: TimeInterval,
        isPaused: Bool
    ) -> CGFloat {
        let stateChanged = text != currentText
            || abs(fontSize - currentFontSize) > 0.05
            || abs(fixedWidth - currentMaxWidth) > 0.5
            || currentIsPaused != isPaused

        currentText = text
        currentFontSize = fontSize
        currentMaxWidth = fixedWidth
        currentLineDuration = max(0.5, lineDuration)
        currentIsPaused = isPaused

        let font = Self.lyricFont(size: fontSize)
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        measuredTextWidth = ceil(attr.size().width)

        if stateChanged {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            textLayer.font = font
            textLayer.fontSize = fontSize
            textLayer.string = text
            CATransaction.commit()
            updateScaleAndAppearance()
            layoutLayersAndAnimation(restartAnimation: true)
        }

        return fixedWidth
    }

    func reset() {
        currentText = ""
        textLayer.removeAnimation(forKey: Self.marqueeAnimationKey)
        textLayer.string = nil
    }

    // MARK: - Private Layer Layout & GPU Animation

    private func setupLayers() {
        wantsLayer = true
        guard let root = layer else { return }
        root.masksToBounds = true

        clipLayer.masksToBounds = true
        root.addSublayer(clipLayer)

        textLayer.alignmentMode = .left
        textLayer.truncationMode = .none
        textLayer.isWrapped = false
        textLayer.allowsFontSubpixelQuantization = true
        clipLayer.addSublayer(textLayer)

        fadeMaskLayer.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMaskLayer.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMaskLayer.colors = [
            NSColor.clear.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor,
        ]
    }

    private func updateScaleAndAppearance() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textLayer.contentsScale = scale
        clipLayer.contentsScale = scale
        fadeMaskLayer.contentsScale = scale
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = currentIsPaused
                ? NSColor.labelColor.withAlphaComponent(0.78).cgColor
                : NSColor.labelColor.cgColor
            textLayer.foregroundColor = color
        }
        CATransaction.commit()
    }

    private func layoutLayersAndAnimation(restartAnimation: Bool) {
        guard bounds.width > 1, bounds.height > 1 else { return }

        let font = Self.lyricFont(size: currentFontSize)
        let lineHeight = ceil(font.ascender - font.descender + font.leading) + 2
        let yOrigin = floor((bounds.height - lineHeight) / 2.0)

        let availableWidth = max(1, bounds.width - Self.horizontalPadding * 2)
        let overflows = measuredTextWidth > availableWidth + 0.5

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        clipLayer.frame = bounds
        if overflows {
            fadeMaskLayer.frame = clipLayer.bounds
            let edgeFrac = NSNumber(value: Double(min(0.22, Self.fadeEdgeWidth / bounds.width)))
            let rightFrac = NSNumber(value: 1.0 - edgeFrac.doubleValue)
            fadeMaskLayer.locations = [0.0, edgeFrac, rightFrac, 1.0]
            clipLayer.mask = fadeMaskLayer
            textLayer.frame = CGRect(
                x: Self.horizontalPadding,
                y: yOrigin,
                width: measuredTextWidth + 4,
                height: lineHeight
            )
        } else {
            clipLayer.mask = nil
            let centeredX = floor((bounds.width - measuredTextWidth) / 2.0)
            textLayer.frame = CGRect(
                x: max(Self.horizontalPadding, centeredX),
                y: yOrigin,
                width: measuredTextWidth + 2,
                height: lineHeight
            )
        }

        CATransaction.commit()

        guard restartAnimation else { return }
        textLayer.removeAnimation(forKey: Self.marqueeAnimationKey)

        guard overflows, !currentIsPaused, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            return
        }

        let travel = measuredTextWidth - availableWidth
        guard travel > 1 else { return }

        let holdStart: TimeInterval = 0.65
        let holdEnd: TimeInterval = 0.35
        // Balance natural reading speed (~34 pt/s) against finishing within the active lyric line's duration.
        let naturalDuration = max(1.3, Double(travel) / 34.0)
        let windowBudget = max(1.1, currentLineDuration - holdStart - holdEnd)
        let scrollDuration = min(naturalDuration, windowBudget)
        let totalDuration = holdStart + scrollDuration + holdEnd

        let anim = CAKeyframeAnimation(keyPath: "transform.translation.x")
        anim.values = [0.0, 0.0, -Double(travel), -Double(travel)]
        anim.keyTimes = [
            0.0,
            NSNumber(value: holdStart / totalDuration),
            NSNumber(value: (holdStart + scrollDuration) / totalDuration),
            1.0,
        ]
        anim.timingFunctions = [
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .linear),
        ]
        anim.duration = totalDuration
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        textLayer.add(anim, forKey: Self.marqueeAnimationKey)
    }

    private static func lyricFont(size: CGFloat) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: .medium)
    }
}
