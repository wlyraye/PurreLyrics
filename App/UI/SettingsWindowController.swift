import AppKit
import PurreLyricsKit
import QuartzCore
import SwiftUI

/// Toolbar-tab Settings window matching FlexBar's blurred vibrancy backdrop, smooth cross-fade, and auto-height fitting.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let defaultContentHeight: CGFloat = 460
    static let resizeDuration: TimeInterval = 0.24
    private static let topLeftKey = "settingsWindowTopLeft.v1"

    private let coordinator: LyricsCoordinator
    private let tabs: SettingsTabViewController
    private var hasBeenShown = false
    private var reportedTab: SettingsTab?
    private var resizeTask: Task<Void, Never>?
    var onClose: (() -> Void)?

    init(coordinator: LyricsCoordinator) {
        self.coordinator = coordinator
        let initialTab = SettingsTab.from(coordinator.preferences.selectedSettingsTab)
        let tabController = SettingsTabViewController()
        tabController.tabStyle = .toolbar
        tabController.transitionOptions = []

        for tab in SettingsTab.allCases {
            let item = NSTabViewItem(viewController: Self.makeTabContainer(for: tab, coordinator: coordinator))
            item.identifier = tab.rawValue
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)
            tabController.addTabViewItem(item)
        }
        tabController.selectedTabViewItemIndex = SettingsTab.allCases.firstIndex(of: initialTab) ?? 0
        self.tabs = tabController

        let window = NSWindow(contentViewController: tabController)
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .preference
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.title = initialTab.title
        super.init(window: window)
        window.delegate = self

        tabController.onSelect = { [weak self] tab in
            self?.tabDidChange(tab)
        }
        tabController.onWillTransition = { [weak self] controller in
            guard let container = controller as? SettingsTabContainerController else { return }
            self?.resizeWindow(for: container, animated: true)
        }
        for item in tabController.tabViewItems {
            (item.viewController as? SettingsTabContainerController)?.onHeightChange = { [weak self] container in
                guard let self, self.selectedContainer === container else { return }
                self.resizeTask?.cancel()
                self.resizeTask = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                    guard let self, self.selectedContainer === container else { return }
                    self.resizeWindow(for: container, animated: true)
                }
            }
        }

        tabDidChange(initialTab)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func show() {
        guard let window else { return }
        let requestedTab = SettingsTab.from(coordinator.preferences.selectedSettingsTab)
        select(requestedTab)

        if !hasBeenShown {
            fitWindowToContent()
            placeAtSavedTopLeft()
            hasBeenShown = true
        }
        AppActivator.bringToFront(window)
    }

    func windowDidMove(_ notification: Notification) {
        saveTopLeft()
    }

    func windowWillClose(_ notification: Notification) {
        saveTopLeft()
        resizeTask?.cancel()
        resizeTask = nil
        tabs.onSelect = nil
        tabs.onWillTransition = nil
        tabs.cancelActiveTransition()
        for item in tabs.tabViewItems {
            (item.viewController as? SettingsTabContainerController)?.teardown()
        }
        window?.delegate = nil
        window?.contentViewController = nil
        let closeHandler = onClose
        onClose = nil
        DispatchQueue.main.async {
            closeHandler?()
        }
    }

    // MARK: - Private Sizing & Transitions

    private static func makeTabContainer(for tab: SettingsTab, coordinator: LyricsCoordinator) -> NSViewController {
        let reporter = SettingsHeightReporter()
        let rootView: AnyView
        switch tab {
        case .display:
            rootView = AnyView(SettingsPane(reporter: reporter) { DisplaySettingsView(coordinator: coordinator) })
        case .sources:
            rootView = AnyView(SettingsPane(reporter: reporter) { MusicSourcesSettingsView(coordinator: coordinator) })
        case .general:
            rootView = AnyView(SettingsPane(reporter: reporter) { GeneralSettingsView(preferences: coordinator.preferences) })
        case .about:
            rootView = AnyView(SettingsPane(reporter: reporter) { AboutSettingsView() })
        }

        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        let container = SettingsTabContainerController(content: hosting, reporter: reporter) {
            hosting.sizeThatFits(in: CGSize(width: SettingsPane<EmptyView>.width, height: 4000)).height
        }
        container.view.frame.size = NSSize(width: SettingsPane<EmptyView>.width, height: defaultContentHeight)
        container.title = tab.title
        return container
    }

    private func select(_ tab: SettingsTab) {
        guard let index = SettingsTab.allCases.firstIndex(of: tab),
              tabs.selectedTabViewItemIndex != index else { return }
        tabs.selectedTabViewItemIndex = index
    }

    private func tabDidChange(_ tab: SettingsTab) {
        guard tab != reportedTab else { return }
        reportedTab = tab
        if coordinator.preferences.selectedSettingsTab != tab.rawValue {
            coordinator.preferences.selectedSettingsTab = tab.rawValue
        }
        window?.title = tab.title
    }

    private var selectedContainer: SettingsTabContainerController? {
        let items = tabs.tabViewItems
        guard items.indices.contains(tabs.selectedTabViewItemIndex) else { return nil }
        return items[tabs.selectedTabViewItemIndex].viewController as? SettingsTabContainerController
    }

    private func fitWindowToContent() {
        window?.layoutIfNeeded()
        guard let container = selectedContainer else { return }
        resizeWindow(for: container, animated: false)
    }

    private func resizeWindow(for container: SettingsTabContainerController, animated: Bool) {
        guard let window else { return }
        resizeTask?.cancel()
        let chrome = window.frame.height - window.contentLayoutRect.height
        let height = (container.contentHeight + chrome).rounded()
        var frame = window.frame
        frame.size.width = SettingsPane<EmptyView>.width
        guard abs(frame.height - height) > 0.5 || abs(window.frame.width - frame.width) > 0.5 else { return }
        frame.origin.y += frame.height - height
        frame.size.height = height
        guard animated, window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.setFrame(frame, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.resizeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        }
    }

    private func placeAtSavedTopLeft() {
        guard let window else { return }
        guard let saved = WindowTopLeft.decode(UserDefaults.standard.string(forKey: Self.topLeftKey)),
              let frame = WindowTopLeft.frame(
                size: window.frame.size,
                topLeft: saved,
                visibleFrames: NSScreen.screens.map(\.visibleFrame)
              ) else {
            window.center()
            return
        }
        window.setFrame(frame, display: false)
    }

    private func saveTopLeft() {
        guard hasBeenShown, let frame = window?.frame else { return }
        UserDefaults.standard.set(WindowTopLeft.encode(CGPoint(x: frame.minX, y: frame.maxY)), forKey: Self.topLeftKey)
    }
}

private final class SettingsTabContainerController: NSViewController {
    private let content: NSViewController
    private let reporter: SettingsHeightReporter
    private let measure: () -> CGFloat
    private let heightConstraint: NSLayoutConstraint
    var onHeightChange: ((SettingsTabContainerController) -> Void)?

    init(content: NSViewController, reporter: SettingsHeightReporter, measure: @escaping () -> CGFloat) {
        self.content = content
        self.reporter = reporter
        self.measure = measure
        self.heightConstraint = content.view.heightAnchor.constraint(
            equalToConstant: SettingsWindowController.defaultContentHeight
        )
        super.init(nibName: nil, bundle: nil)
        reporter.onChange = { [weak self] _ in
            guard let self else { return }
            self.heightConstraint.constant = self.contentHeight
            self.onHeightChange?(self)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    var contentHeight: CGFloat {
        if let reported = reporter.height { return reported.rounded(.up) }
        let height = measure()
        return height.isFinite && height > 0 ? height.rounded(.up) : SettingsWindowController.defaultContentHeight
    }

    func teardown() {
        onHeightChange = nil
        reporter.onChange = nil
    }

    override func loadView() {
        let view = NSView(
            frame: NSRect(
                origin: .zero,
                size: NSSize(width: SettingsPane<EmptyView>.width, height: SettingsWindowController.defaultContentHeight)
            )
        )
        addChild(content)
        let hosted = content.view
        hosted.translatesAutoresizingMaskIntoConstraints = false
        hosted.clipsToBounds = true
        view.addSubview(hosted)
        heightConstraint.constant = contentHeight
        NSLayoutConstraint.activate([
            hosted.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            hosted.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosted.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            heightConstraint,
        ])
        self.view = view
    }
}

private final class SettingsTabViewController: NSTabViewController {
    var onSelect: ((SettingsTab) -> Void)?
    var onWillTransition: ((NSViewController) -> Void)?

    static let fadeDuration: TimeInterval = 0.18
    private static let fadeKey = "purrelyrics.tabFade"

    private var finishRunningFade: (() -> Void)?
    private var fadeGeneration = 0

    func cancelActiveTransition() {
        fadeGeneration += 1
        finishRunningFade = nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tabView.drawsBackground = false

        let backdrop = NSVisualEffectView(frame: view.bounds)
        backdrop.material = .underWindowBackground
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.autoresizingMask = [.width, .height]
        view.addSubview(backdrop, positioned: .below, relativeTo: tabView)
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        if let id = tabViewItem?.identifier as? String {
            onSelect?(SettingsTab.from(id))
        }
    }

    override func transition(
        from fromViewController: NSViewController,
        to toViewController: NSViewController,
        options: NSViewController.TransitionOptions = [],
        completionHandler completion: (() -> Void)? = nil
    ) {
        finishRunningFade?()
        let outgoing = fromViewController.view
        let incoming = toViewController.view
        guard let container = outgoing.superview, container.window?.isVisible == true,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            nonisolated(unsafe) let completion = completion
            super.transition(from: fromViewController, to: toViewController, options: []) { completion?() }
            onWillTransition?(toViewController)
            return
        }

        incoming.wantsLayer = true
        outgoing.wantsLayer = true
        incoming.frame = container.bounds
        incoming.autoresizingMask = [.width, .height]
        container.addSubview(incoming, positioned: .above, relativeTo: outgoing)
        incoming.layoutSubtreeIfNeeded()
        incoming.displayIfNeeded()
        onWillTransition?(toViewController)

        fadeGeneration += 1
        let generation = fadeGeneration
        finishRunningFade = { [weak self] in
            guard let self, self.fadeGeneration == generation else { return }
            self.fadeGeneration += 1
            self.finishRunningFade = nil
            outgoing.removeFromSuperview()
            outgoing.layer?.removeAnimation(forKey: Self.fadeKey)
            incoming.layer?.removeAnimation(forKey: Self.fadeKey)
            completion?()
        }

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.fadeGeneration == generation else { return }
                self.finishRunningFade?()
            }
        }
        outgoing.layer?.add(Self.fade(from: 1, to: 0), forKey: Self.fadeKey)
        incoming.layer?.add(Self.fade(from: 0, to: 1), forKey: Self.fadeKey)
        CATransaction.commit()
    }

    private static func fade(from: Float, to: Float) -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = to
        fade.duration = fadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        return fade
    }
}
