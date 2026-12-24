import AppKit
import Combine
import SwiftUI

// swiftlint:disable:next type_name
private typealias T = MenuBarLayoutTokens

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }
}

final class PassiveFloatingPanel: NSPanel {
    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }
}

private struct StatusItemPopoverRootView: View {
    let appViewModel: AppViewModel
    let popoverLayoutModel: PopoverLayoutModel

    var body: some View {
        MenuBarRootView()
            .environmentObject(self.appViewModel)
            .environmentObject(self.appViewModel.proxyStore)
            .environmentObject(self.appViewModel.trafficStore)
            .environmentObject(self.appViewModel.logsStore)
            .environmentObject(self.appViewModel.connectionsStore)
            .environmentObject(self.appViewModel.remoteMachineStore)
            .environmentObject(self.popoverLayoutModel)
            .environment(\.proxyGroupIconCache, self.appViewModel.proxyGroupIconCache)
    }
}

@MainActor
final class StatusItemController: NSObject {
    let appViewModel: AppViewModel
    private let viewModel: StatusBarViewModel
    let statusItem: NSStatusItem
    let panel: FloatingPanel
    let bannerPanel: PassiveFloatingPanel
    private let statusContentView: StatusItemContentView
    private let popoverLayoutModel = PopoverLayoutModel()
    private let popoverFallbackMaxHeight: CGFloat = 640
    let popoverScreenPadding: CGFloat = 10
    private let panelTopSpacing: CGFloat = 0
    let panelHorizontalPadding: CGFloat = T.space8

    private var changeCancellable: AnyCancellable?
    private var layoutCancellable: AnyCancellable?
    private var pinStateCancellable: AnyCancellable?
    private var bannerCancellable: AnyCancellable?
    private var refreshWorkItem: DispatchWorkItem?
    private var pendingDisplay: MenuBarDisplay?
    private var pendingRenderKey: MenuBarDisplay?
    private var lastDisplayRefreshAt: Date = .distantPast
    private var lastRenderedKey: (display: MenuBarDisplay, scale: CGFloat)?
    private var globalEventMonitor: Any?
    var localKeyMonitor: Any?
    private var screenParametersObserver: Any?
    private var backingPropertiesObserver: Any?
    private var popoverAnchorContext: PanelAnchorContext?
    private var lockedPanelOriginX: CGFloat?
    private var popoverHostingController: NSHostingController<StatusItemPopoverRootView>?
    private var popoverContainerController: NSViewController?
    var bannerHostingController: NSViewController?
    private var panelStabilizationTask: Task<Void, Never>?
    private var panelPrewarmTask: Task<Void, Never>?
    var bannerDismissTask: Task<Void, Never>?

    private let iconOnlyRefreshInterval: TimeInterval = 0.12
    private let speedDisplayRefreshInterval: TimeInterval = 1.0
    private static let popoverContentWidth: CGFloat = T.panelWidth
    private static var panelShadowMargin: CGFloat {
        PanelGlassContainerController.effectiveShadowMargin
    }

    private static var popoverWindowWidth: CGFloat {
        Self.popoverContentWidth + Self.panelShadowMargin * 2
    }

    init(appViewModel: AppViewModel) {
        self.appViewModel = appViewModel
        self.viewModel = StatusBarViewModel(session: appViewModel)
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.panel = FloatingPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: Self.popoverWindowWidth,
                height: self.popoverLayoutModel.resolvedPanelHeight + Self.panelShadowMargin * 2),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true)
        self.bannerPanel = PassiveFloatingPanel(
            contentRect: NSRect(origin: .zero, size: Self.bannerPanelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        self.statusContentView = StatusItemContentView()

        super.init()

        self.configurePanel()
        self.configureBannerPanel()
        self.configureStatusItem()
        self.popoverLayoutModel.seedPanelHeight(for: appViewModel.activeMenuTab)
        self.bindSession()
        self.bindPopoverLayout()
        self.bindBanner()
        self.observeScreenParameterChanges()
        self.refreshPopoverMaximumHeight()
        self.refreshDisplayNow()
        self.scheduleInitialPanelPrewarm()
    }

    func shutdown() {
        self.refreshWorkItem?.cancel()
        self.pendingDisplay = nil
        self.pendingRenderKey = nil
        self.panelStabilizationTask?.cancel()
        self.panelStabilizationTask = nil
        self.panelPrewarmTask?.cancel()
        self.panelPrewarmTask = nil
        self.bannerDismissTask?.cancel()
        self.bannerDismissTask = nil
        self.changeCancellable?.cancel()
        self.layoutCancellable?.cancel()
        self.pinStateCancellable?.cancel()
        self.bannerCancellable?.cancel()
        self.stopGlobalMonitor()
        self.stopLocalKeyMonitor()
        self.stopObservingScreenParameters()
        self.hideBanner()
        self.popoverLayoutModel.flushMemory()
        self.unloadPopoverContent()
        self.popoverAnchorContext = nil
        self.viewModel.setPanelPresented(false)
        NSStatusBar.system.removeStatusItem(self.statusItem)
    }

    func presentPopover(tab: RootTab? = nil) {
        if let tab {
            self.appViewModel.setActiveMenuTab(tab)
        }
        guard let button = statusItem.button else { return }
        guard !self.panel.isVisible else { return }
        self.openPopover(relativeTo: button, clickLocation: nil)
    }

    @objc
    private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }

        if let event = NSApp.currentEvent, Self.isStatusItemContextEvent(event.type, modifiers: event.modifierFlags) {
            if self.panel.isVisible {
                self.closePopover(nil)
            }
            self.presentStatusItemQuickMenu(relativeTo: button)
            return
        }

        if self.panel.isVisible {
            self.closePopover(nil)
            return
        }

        let clickLocation = NSApp.currentEvent?.type == .leftMouseUp ? NSEvent.mouseLocation : nil
        self.openPopover(relativeTo: button, clickLocation: clickLocation)
    }

    private func openPopover(relativeTo button: NSStatusBarButton, clickLocation: CGPoint? = nil) {
        self.panelPrewarmTask?.cancel()
        self.panelPrewarmTask = nil

        let buttonContext = PanelAnchorContext.resolve(for: button)
        let resolvedContext: PanelAnchorContext?
        if let clickLocation,
           let clickScreen = NSScreen.screens.first(where: { $0.frame.contains(clickLocation) })
        {
            resolvedContext = PanelAnchorContext.menuBarAnchor(
                buttonContext: buttonContext,
                clickLocation: clickLocation,
                screenFrame: clickScreen.frame,
                visibleFrame: clickScreen.visibleFrame)
        } else {
            resolvedContext = buttonContext
        }
        self.popoverAnchorContext = resolvedContext

        self.ensurePopoverContent()
        self.refreshPopoverMaximumHeight()
        self.popoverLayoutModel.seedPanelHeight(for: self.appViewModel.activeMenuTab)
        self.applyPopoverSize(
            preferredHeight: self.popoverLayoutModel.resolvedPanelHeight,
            preserveHorizontalPosition: false)
        self.placePanelRelativeToStatusButton(button, preserveHorizontalPosition: false)
        NSApp.activate(ignoringOtherApps: true)
        self.panel.makeKeyAndOrderFront(nil)
        self.placePanelRelativeToStatusButton(button, preserveHorizontalPosition: true)
        self.suppressPanelScrollIndicators()
        self.schedulePanelStabilizationPasses(for: button)
        self.startGlobalMonitor()
        self.startLocalKeyMonitor()
        // Defer panel visibility notification (network fetch & @Published broadcasts) to the
        // next runloop tick so it never competes with the initial frame paint.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.viewModel.setPanelPresented(true)
        }
    }

    @objc
    func closePopover(_ sender: Any?) {
        SideAttachedPopoverRegistry.closeActiveIfNeeded()
        self.panel.orderOut(sender)
        self.popoverAnchorContext = nil
        self.lockedPanelOriginX = nil
        self.panelStabilizationTask?.cancel()
        self.panelStabilizationTask = nil
        self.stopGlobalMonitor()
        self.stopLocalKeyMonitor()
        self.popoverLayoutModel.flushMemory()
        self.viewModel.setPanelPresented(false)
    }

    private func configurePanel() {
        self.panel.isReleasedWhenClosed = false
        self.panel.isOpaque = false
        self.panel.backgroundColor = .clear
        self.panel.hasShadow = Self.panelShadowMargin == 0
        self.panel.acceptsMouseMovedEvents = true
        self.panel.becomesKeyOnlyIfNeeded = false
        self.panel.hidesOnDeactivate = false
        self.panel.level = .statusBar
        self.panel.collectionBehavior = [.transient, .moveToActiveSpace, .ignoresCycle]
        self.panel.contentViewController = nil
    }

    private func configureBannerPanel() {
        self.bannerPanel.isReleasedWhenClosed = false
        self.bannerPanel.isOpaque = false
        self.bannerPanel.backgroundColor = .clear
        self.bannerPanel.hasShadow = false
        self.bannerPanel.ignoresMouseEvents = true
        self.bannerPanel.level = .statusBar
        self.bannerPanel.collectionBehavior = [.transient, .moveToActiveSpace, .ignoresCycle]
        self.bannerPanel.alphaValue = 0
        self.bannerPanel.contentViewController = nil
    }

    private func scheduleInitialPanelPrewarm() {
        self.panelPrewarmTask?.cancel()
        self.panelPrewarmTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 1_500_000_000)
            } catch {
                return
            }
            guard let self, !self.panel.isVisible, self.popoverHostingController == nil else { return }
            self.ensurePopoverContent()
            self.popoverLayoutModel.seedPanelHeight(for: self.appViewModel.activeMenuTab)
            let margin = Self.panelShadowMargin
            let prewarmSize = NSSize(
                width: Self.popoverWindowWidth,
                height: self.popoverLayoutModel.resolvedPanelHeight + margin * 2)
            self.panel.setContentSize(prewarmSize)
            self.popoverContainerController?.view.frame = NSRect(origin: .zero, size: prewarmSize)
            self.popoverContainerController?.view.layoutSubtreeIfNeeded()
        }
    }

    private func ensurePopoverContent() {
        if self.popoverHostingController == nil {
            let hc = NSHostingController(rootView: self.popoverRootView)
            // The controller owns the window frame; prevent SwiftUI from fighting setFrame on tab switches.
            hc.sizingOptions = []
            let container = PanelGlassContainerController.wrapping(hc, cornerRadius: T.panelCornerRadius)
            self.popoverHostingController = hc
            self.popoverContainerController = container
            container.view.frame = NSRect(origin: .zero, size: self.panel.frame.size)
            self.panel.contentViewController = container
            self.suppressPanelScrollIndicators()
        } else if let container = self.popoverContainerController, self.panel.contentViewController !== container {
            self.panel.contentViewController = container
        }
    }

    private func unloadPopoverContent() {
        self.panel.contentViewController = nil
        self.popoverHostingController = nil
        self.popoverContainerController = nil
    }

    private var popoverRootView: StatusItemPopoverRootView {
        StatusItemPopoverRootView(
            appViewModel: self.appViewModel,
            popoverLayoutModel: self.popoverLayoutModel)
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }

        button.title = ""
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(self.togglePopover(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func bindSession() {
        self.changeCancellable = self.viewModel.$display
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] display in
                self?.scheduleRefresh(display: display)
            }

        self.pinStateCancellable = self.appViewModel.$isPinned
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] isPinned in
                self?.handlePinStateChanged(isPinned: isPinned)
            }
    }

    private func handlePinStateChanged(isPinned: Bool) {
        if isPinned {
            self.panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
            self.panel.hidesOnDeactivate = false
        } else {
            self.panel.collectionBehavior = [.transient, .moveToActiveSpace, .ignoresCycle]
            self.panel.hidesOnDeactivate = false
        }
    }

    private func bindPopoverLayout() {
        self.layoutCancellable = self.popoverLayoutModel.$resolvedPanelHeight
            .receive(on: RunLoop.main)
            .sink { [weak self] preferredHeight in
                self?.applyPopoverSize(preferredHeight: preferredHeight, preserveHorizontalPosition: true)
            }
    }

    private func bindBanner() {
        self.bannerCancellable = self.appViewModel.$statusItemBanner
            .receive(on: RunLoop.main)
            .sink { [weak self] banner in
                guard let self else { return }
                guard let banner else {
                    self.dismissBanner(animated: true)
                    return
                }
                self.presentBanner(banner)
            }
    }

    private func scheduleRefresh(display: MenuBarDisplay) {
        let renderKey = self.renderKey(for: display)
        guard renderKey != self.lastRenderedKey?.display || self.statusItemBackingScale != self.lastRenderedKey?.scale
        else { return }
        self.pendingDisplay = display
        self.pendingRenderKey = renderKey
        self.flushScheduledRefreshIfNeeded()
    }

    private func refreshDisplayNow() {
        self.refreshWorkItem?.cancel()
        self.refreshWorkItem = nil
        self.pendingDisplay = nil
        self.pendingRenderKey = nil
        let display = self.viewModel.display
        self.refreshDisplay(display, renderKey: self.renderKey(for: display))
        self.lastDisplayRefreshAt = Date()
    }

    private func refreshDisplay(_ display: MenuBarDisplay, renderKey: MenuBarDisplay) {
        let scale = self.statusItemBackingScale
        guard renderKey != self.lastRenderedKey?.display || scale != self.lastRenderedKey?.scale else { return }

        self.lastRenderedKey = (renderKey, scale)
        self.statusContentView.apply(display: display, backingScaleFactor: scale)
        self.statusItem.button?.image = self.statusContentView.image
        let requiredWidth = self.statusContentView.requiredWidth
        if abs(self.statusItem.length - requiredWidth) > 0.5 {
            self.statusItem.length = requiredWidth
        }
    }

    private var statusItemBackingScale: CGFloat {
        self.statusItem.button?.window?.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
    }

    private func refreshDisplayForBackingScaleChange() {
        guard self.statusItemBackingScale != self.lastRenderedKey?.scale else { return }
        self.refreshDisplayNow()
    }

    private func flushScheduledRefreshIfNeeded() {
        guard let pendingDisplay, let pendingRenderKey else { return }

        let refreshInterval = self.refreshInterval(for: pendingDisplay)
        let elapsed = Date().timeIntervalSince(self.lastDisplayRefreshAt)

        if elapsed >= refreshInterval {
            self.refreshWorkItem?.cancel()
            self.refreshWorkItem = nil
            self.pendingDisplay = nil
            self.pendingRenderKey = nil
            self.refreshDisplay(pendingDisplay, renderKey: pendingRenderKey)
            self.lastDisplayRefreshAt = Date()
            return
        }

        guard self.refreshWorkItem == nil else { return }
        let remainingDelay = max(0.01, refreshInterval - elapsed)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.refreshWorkItem = nil
            guard let nextDisplay = self.pendingDisplay, let nextRenderKey = self.pendingRenderKey else { return }
            self.pendingDisplay = nil
            self.pendingRenderKey = nil
            self.refreshDisplay(nextDisplay, renderKey: nextRenderKey)
            self.lastDisplayRefreshAt = Date()
            self.flushScheduledRefreshIfNeeded()
        }
        self.refreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remainingDelay, execute: work)
    }

    private func refreshInterval(for display: MenuBarDisplay) -> TimeInterval {
        switch display.mode {
        case .iconOnly:
            self.iconOnlyRefreshInterval
        case .iconAndSpeed, .speedOnly:
            self.speedDisplayRefreshInterval
        }
    }

    private func renderKey(for display: MenuBarDisplay) -> MenuBarDisplay {
        guard self.statusContentView.usesBrandIcon else { return display }
        return MenuBarDisplay(
            mode: display.mode,
            symbolName: nil,
            speedLines: display.speedLines,
            isRunning: display.isRunning,
            isTunEnabled: display.isTunEnabled)
    }

    private func startGlobalMonitor() {
        self.stopGlobalMonitor()
        self.globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
            .leftMouseDown,
            .rightMouseDown,
        ]) { [weak self] event in
            let clickLocation = NSEvent.mouseLocation
            let isLeftMouseDown = event.type == .leftMouseDown
            DispatchQueue.main.async {
                guard let self, self.panel.isVisible, !self.appViewModel.isPinned else { return }
                guard self.panel.attachedSheet == nil else { return }
                // Let the status item handle its own mouse-up toggle instead of closing on mouse-down
                // and immediately reopening on mouse-up.
                if isLeftMouseDown {
                    let hitsButton = PanelAnchorContext.resolve(for: self.statusItem.button)?
                        .anchorFrameOnScreen.contains(clickLocation) == true
                    let hitsClickedAnchor = self.popoverAnchorContext?
                        .anchorFrameOnScreen.insetBy(dx: -18, dy: -14).contains(clickLocation) == true
                    if hitsButton || hitsClickedAnchor {
                        return
                    }
                }
                let margin = Self.panelShadowMargin
                let visiblePanelRect = margin > 0
                    ? self.panel.frame.insetBy(dx: margin, dy: margin)
                    : self.panel.frame
                guard !visiblePanelRect.contains(clickLocation) else { return }
                self.closePopover(nil)
            }
        }
    }

    private func stopGlobalMonitor() {
        guard let globalEventMonitor else { return }
        NSEvent.removeMonitor(globalEventMonitor)
        self.globalEventMonitor = nil
    }

    private func observeScreenParameterChanges() {
        let center = NotificationCenter.default
        self.screenParametersObserver = center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main)
        { [weak self] _ in
            Task { @MainActor in
                self?.refreshPopoverMaximumHeight()
                self?.refreshDisplayForBackingScaleChange()
            }
        }

        self.backingPropertiesObserver = center.addObserver(
            forName: NSWindow.didChangeBackingPropertiesNotification,
            object: nil,
            queue: .main)
        { [weak self] notification in
            guard let window = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                guard let self, window === self.statusItem.button?.window else { return }
                self.refreshDisplayForBackingScaleChange()
            }
        }
    }

    private func stopObservingScreenParameters() {
        let center = NotificationCenter.default
        if let screenParametersObserver {
            center.removeObserver(screenParametersObserver)
        }
        if let backingPropertiesObserver {
            center.removeObserver(backingPropertiesObserver)
        }
        self.screenParametersObserver = nil
        self.backingPropertiesObserver = nil
    }

    private func refreshPopoverMaximumHeight() {
        let maximumHeight = self.computeMaximumPopoverHeight()
        self.popoverLayoutModel.updateMaximumPanelHeight(maximumHeight)
    }

    private func computeMaximumPopoverHeight() -> CGFloat {
        guard let anchorContext = self.resolvedStatusItemAnchorContext(for: statusItem.button) else {
            return self.popoverFallbackMaxHeight
        }

        return anchorContext.maximumHeightBelowMenuBar(
            screenPadding: self.popoverScreenPadding,
            verticalSpacing: self.panelTopSpacing)
    }

    private func applyPopoverSize(preferredHeight: CGFloat, preserveHorizontalPosition: Bool) {
        let margin = Self.panelShadowMargin
        let targetSize = NSSize(
            width: Self.popoverWindowWidth,
            height: preferredHeight + margin * 2)

        let widthChanged = abs(panel.frame.width - targetSize.width) > 0.5
        let heightChanged = abs(panel.frame.height - targetSize.height) > 0.5
        guard widthChanged || heightChanged else { return }

        if self.panel.isVisible,
           let origin = resolvedPanelOrigin(
               for: statusItem.button,
               panelSize: targetSize,
               preserveHorizontalPosition: preserveHorizontalPosition)
        {
            let frame = NSRect(origin: origin, size: targetSize)
            self.panel.setFrame(frame, display: true, animate: false)
            self.suppressPanelScrollIndicators()
            return
        }

        var newFrame = self.panel.frame
        newFrame.size = targetSize
        self.panel.setFrame(newFrame, display: true, animate: false)
        self.suppressPanelScrollIndicators()
    }

    private func schedulePanelStabilizationPasses(for button: NSStatusBarButton) {
        self.panelStabilizationTask?.cancel()
        self.panelStabilizationTask = Task { @MainActor [weak self, weak button] in
            for pass in 0..<3 {
                do {
                    try await Task.sleep(nanoseconds: pass == 0 ? 16_000_000 : 40_000_000)
                } catch {
                    return
                }

                guard
                    let self,
                    let button,
                    self.panel.isVisible
                else {
                    return
                }

                if pass < 2 {
                    self.refreshPopoverMaximumHeight()
                    self.placePanelRelativeToStatusButton(button, preserveHorizontalPosition: true)
                }

                self.suppressPanelScrollIndicators()
                if pass == 2 {
                    self.popoverLayoutModel.flushMemory()
                }
            }
        }
    }

    private func suppressPanelScrollIndicators() {
        ScrollIndicatorPolicy.suppressRecursively(in: self.panel.contentView)
    }

    private func placePanelRelativeToStatusButton(_ button: NSStatusBarButton?, preserveHorizontalPosition: Bool) {
        guard let origin = resolvedPanelOrigin(
            for: button,
            panelSize: panel.frame.size,
            preserveHorizontalPosition: preserveHorizontalPosition)
        else {
            return
        }
        self.panel.setFrameOrigin(origin)
    }

    private func resolvedPanelOrigin(
        for button: NSStatusBarButton?,
        panelSize: NSSize,
        preserveHorizontalPosition: Bool) -> NSPoint?
    {
        guard let anchorContext = self.resolvedStatusItemAnchorContext(for: button) else { return nil }

        let margin = Self.panelShadowMargin
        let visibleContentSize = NSSize(
            width: max(1, panelSize.width - margin * 2),
            height: max(1, panelSize.height - margin * 2))

        let placement = anchorContext.menuBarDropdownPlacement(
            panelSize: visibleContentSize,
            options: MenuBarDropdownPlacementOptions(
                horizontalPadding: self.panelHorizontalPadding,
                verticalSpacing: self.panelTopSpacing,
                screenPadding: self.popoverScreenPadding,
                lockedOriginX: self.lockedPanelOriginX,
                preserveHorizontalPosition: preserveHorizontalPosition))

        self.lockedPanelOriginX = placement.lockedOriginX

        return NSPoint(
            x: placement.frame.origin.x - margin,
            y: placement.frame.origin.y - margin)
    }

    func resolvedStatusItemAnchorContext(for button: NSStatusBarButton?) -> PanelAnchorContext? {
        self.popoverAnchorContext ?? PanelAnchorContext.resolve(for: button)
    }
}
