import AppKit

@MainActor
private final class QuickMenuActionTarget: NSObject {
    private var actions: [Int: @MainActor () -> Void] = [:]
    private var nextTag = 1

    func makeItem(
        title: String,
        symbol: String? = nil,
        isOn: Bool = false,
        isEnabled: Bool = true,
        action: @escaping @MainActor () -> Void) -> NSMenuItem
    {
        let item = NSMenuItem(title: title, action: #selector(self.invoke(_:)), keyEquivalent: "")
        item.target = self
        item.tag = self.nextTag
        item.state = isOn ? .on : .off
        item.isEnabled = isEnabled
        if let symbol {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        self.actions[self.nextTag] = action
        self.nextTag += 1
        return item
    }

    @objc
    private func invoke(_ sender: NSMenuItem) {
        self.actions[sender.tag]?()
    }
}

@MainActor
extension StatusItemController {
    static func isStatusItemContextEvent(_ type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags) -> Bool {
        type == .rightMouseUp
            || type == .rightMouseDown
            || ((type == .leftMouseUp || type == .leftMouseDown) && modifiers.contains(.control))
    }

    func presentStatusItemQuickMenu(relativeTo button: NSStatusBarButton) {
        let menu = NSMenu()
        let target = QuickMenuActionTarget()
        let vm = self.appViewModel

        menu.addItem(target.makeItem(title: vm.tr("ui.action.open_panel"), symbol: "macwindow") { [weak self] in
            self?.presentPopover()
        })
        menu.addItem(.separator())

        for (mode, key) in [(CoreMode.rule, "ui.mode.rule"), (.global, "ui.mode.global"), (.direct, "ui.mode.direct")] {
            menu.addItem(target.makeItem(
                title: vm.tr(key),
                isOn: vm.currentMode == mode,
                isEnabled: vm.isModeSwitchEnabled)
            {
                Task { await vm.switchMode(to: mode) }
            })
        }

        menu.addItem(.separator())
        menu.addItem(target.makeItem(
            title: vm.tr("ui.quick.system_proxy"),
            isOn: vm.isSystemProxyEnabled,
            isEnabled: !vm.proxyStore.isProxySyncing)
        {
            let next = !vm.isSystemProxyEnabled
            Task { await vm.toggleSystemProxy(next) }
        })
        menu.addItem(target.makeItem(
            title: vm.tr("ui.quick.tun_mode"),
            isOn: vm.isTunEnabled,
            isEnabled: vm.isTunToggleEnabled)
        {
            let next = !vm.isTunEnabled
            Task { await vm.toggleTunMode(next) }
        })

        menu.addItem(.separator())
        menu.addItem(target.makeItem(
            title: vm.primaryCoreActionLabel,
            symbol: vm.primaryCoreActionIconName,
            isEnabled: (!vm.isRemoteTarget || vm.isRuntimeRunning) && vm.isPrimaryCoreActionEnabled)
        {
            Task { await vm.performPrimaryCoreAction() }
        })
        if vm.isRuntimeRunning {
            menu.addItem(target.makeItem(
                title: vm.tr("ui.action.stop"),
                symbol: "stop.circle",
                isEnabled: !vm.isRemoteTarget && !vm.isCoreActionProcessing)
            {
                Task { await vm.stopCore() }
            })
        }

        menu.addItem(.separator())
        menu.addItem(target.makeItem(title: vm.tr("ui.action.quit"), symbol: "power") {
            Task { await vm.quitApp() }
        })

        withExtendedLifetime(target) {
            let location = NSPoint(x: 0, y: button.bounds.height + 4)
            menu.popUp(positioning: nil, at: location, in: button)
        }
    }
}
