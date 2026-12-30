import AppKit

private enum PanelShortcutAction: Equatable {
    case closeSidePopover
    case closePanel
    case selectTab(RootTab)
    case focusSearch
}

@MainActor
extension StatusItemController {
    private static func resolveShortcutAction(
        keyCode: UInt16,
        characters: String?,
        modifiers: NSEvent.ModifierFlags,
        isPinned: Bool,
        hasAttachedSheet: Bool,
        hasSidePopover: Bool,
        isEditingText: Bool,
        currentTab: RootTab) -> PanelShortcutAction?
    {
        guard !hasAttachedSheet else { return nil }
        let relevant = modifiers.intersection([.command, .option, .control, .shift])
        let lower = characters?.lowercased()

        if relevant == .command {
            switch lower {
            case "1": return .selectTab(.proxy)
            case "2": return .selectTab(.rules)
            case "3": return .selectTab(.connections)
            case "4": return .selectTab(.logs)
            case "5": return .selectTab(.system)
            case "f":
                switch currentTab {
                case .rules, .connections, .logs:
                    return .focusSearch
                case .proxy, .system:
                    return nil
                }
            default:
                return nil
            }
        }

        if keyCode == 53, relevant.isEmpty {
            if hasSidePopover {
                return .closeSidePopover
            }
            if !isEditingText, !isPinned {
                return .closePanel
            }
        }

        return nil
    }

    func startLocalKeyMonitor() {
        self.stopLocalKeyMonitor()
        self.localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            let isEditingText = NSApp.keyWindow?.firstResponder is NSTextView
            guard let action = Self.resolveShortcutAction(
                keyCode: event.keyCode,
                characters: event.charactersIgnoringModifiers,
                modifiers: event.modifierFlags,
                isPinned: self.appViewModel.isPinned,
                hasAttachedSheet: self.panel.attachedSheet != nil,
                hasSidePopover: SideAttachedPopoverRegistry.hasActivePopover,
                isEditingText: isEditingText,
                currentTab: self.appViewModel.activeMenuTab)
            else {
                return event
            }

            switch action {
            case .closeSidePopover:
                SideAttachedPopoverRegistry.closeActiveIfNeeded()
            case .closePanel:
                self.closePopover(nil)
            case let .selectTab(tab):
                self.appViewModel.setActiveMenuTab(tab)
            case .focusSearch:
                self.appViewModel.requestSearchFocus()
            }
            return nil
        }
    }

    func stopLocalKeyMonitor() {
        guard let localKeyMonitor else { return }
        NSEvent.removeMonitor(localKeyMonitor)
        self.localKeyMonitor = nil
    }
}
