import AppKit

@MainActor
extension AppViewModel {
    func prepareModalWindowPresentation() {
        if NSApp.isHidden {
            NSApp.unhide(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    static var alertWindowLevel: NSWindow.Level {
        NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    }

    func configureModalWindow(_ window: NSWindow) {
        window.level = Self.alertWindowLevel
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.hidesOnDeactivate = false
    }

    /// Non-blocking replacement for `NSAlert.runModal()` so a menu-bar accessory app can never
    /// wedge its main thread inside an invisible modal event loop.
    @discardableResult
    func presentAlert(
        style: NSAlert.Style,
        message: String,
        informative: String,
        buttons: [String],
        accessory: NSView? = nil,
        cancelResponse: NSApplication.ModalResponse? = nil,
        autoDismissAfter seconds: TimeInterval? = nil) async -> NSApplication.ModalResponse
    {
        self.prepareModalWindowPresentation()
        return await AlertWindowController.shared.present(
            style: style,
            message: message,
            informative: informative,
            buttons: buttons,
            accessory: accessory,
            cancelResponse: cancelResponse,
            level: Self.alertWindowLevel,
            autoDismissAfter: seconds)
    }
}

@MainActor
extension AppViewModel {
    func presentCoreFailureAlert(
        title: String,
        message: String,
        dedupeKey: String,
        style: NSAlert.Style = .warning)
    {
        let now = Date()
        if self.lastCoreFailureAlertKey == dedupeKey,
           let lastAt = self.lastCoreFailureAlertAt,
           now.timeIntervalSince(lastAt) < self.coreFailureAlertThrottleInterval
        {
            return
        }

        self.lastCoreFailureAlertKey = dedupeKey
        self.lastCoreFailureAlertAt = now

        let okTitle = self.tr("ui.action.ok")
        Task { [weak self] in
            _ = await self?.presentAlert(
                style: style,
                message: title,
                informative: message,
                buttons: [okTitle])
        }
    }

    func presentConfigValidationFailedAlert(fileName: String, details: String) {
        let trimmedDetails = details.trimmingCharacters(in: .whitespacesAndNewlines)

        var informativeParts = [tr("app.config.validation_failed.message", fileName)]
        if Self.validationFailureLooksGeoRelated(trimmedDetails) {
            informativeParts.append(tr("app.config.validation_failed.hint.geo"))
        }
        informativeParts.append(tr("app.config.validation_failed.hint.common"))
        let informative = informativeParts.joined(separator: "\n\n")
        let detailsText = trimmedDetails.isEmpty ? self.tr("ui.common.unknown") : trimmedDetails
        let title = self.tr("app.config.validation_failed.title")
        let okTitle = self.tr("ui.action.ok")
        let copyTitle = self.tr("ui.action.copy_details")

        Task { [weak self] in
            guard let self else { return }
            let accessory = Self.makeScrollableDetailsAccessory(detailsText)
            let response = await self.presentAlert(
                style: .critical,
                message: title,
                informative: informative,
                buttons: [okTitle, copyTitle],
                accessory: accessory,
                cancelResponse: .alertFirstButtonReturn)
            if response == .alertSecondButtonReturn {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(trimmedDetails, forType: .string)
            }
        }
    }

    private static func makeScrollableDetailsAccessory(_ text: String) -> NSView {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: 150))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .bezelBorder
        scrollView.autohidesScrollers = true

        let textView = NSTextView(frame: scrollView.bounds)
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.string = text
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        return scrollView
    }

    private static func validationFailureLooksGeoRelated(_ details: String) -> Bool {
        let lower = details.lowercased()
        let needles = [
            "geoip", "geosite", "mmdb", "geox-url", "geodata",
            "country.mmdb", "geosite.dat", "geoip.dat", ".metadb", "geolite", "asn",
        ]
        return needles.contains { lower.contains($0) }
    }

    func presentInitialNoCoreSetupGuideIfNeeded() {
        guard self.shouldPresentInitialNoCoreSetupGuide() else { return }
        guard !didPresentInitialNoCoreSetupGuide else { return }

        didPresentInitialNoCoreSetupGuide = true
        defaults.set(true, forKey: initialNoCoreSetupGuideShownKey)

        let title = self.tr("app.core.setup_required.title")
        let message = self.tr("app.core.setup_required.message", self.workingDirectoryManager.coreDirectoryURL.path)
        let openTitle = self.tr("ui.action.open_core_directory")
        let okTitle = self.tr("ui.action.ok")

        Task { [weak self] in
            guard let self else { return }
            let response = await self.presentAlert(
                style: .informational,
                message: title,
                informative: message,
                buttons: [openTitle, okTitle])
            if response == .alertFirstButtonReturn {
                self.showCoreDirectoryInFinder()
            }
        }
    }

    func shouldPresentInitialNoCoreSetupGuide() -> Bool {
        guard self.shouldDeferAutoStartForMissingManagedCore() else { return false }
        guard !defaults.bool(forKey: initialNoCoreSetupGuideShownKey) else { return false }
        return true
    }
}

@MainActor
private final class AlertWindowController: NSObject, NSWindowDelegate {
    static let shared = AlertWindowController()

    private final class AlertPanel: NSPanel {
        var onCancel: (() -> Void)?

        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }

        override func cancelOperation(_ sender: Any?) {
            self.onCancel?()
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "w"
            {
                self.onCancel?()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }

    private struct ActiveSession {
        let panel: AlertPanel
        let cancelResponse: NSApplication.ModalResponse
        var continuation: CheckedContinuation<NSApplication.ModalResponse, Never>?
        var autoDismissTask: Task<Void, Never>?
        var visibilityGuardTask: Task<Void, Never>?
    }

    private var activeSession: ActiveSession?

    func present(
        style: NSAlert.Style,
        message: String,
        informative: String,
        buttons: [String],
        accessory: NSView?,
        cancelResponse: NSApplication.ModalResponse?,
        level: NSWindow.Level,
        autoDismissAfter: TimeInterval?) async -> NSApplication.ModalResponse
    {
        if let existing = self.activeSession {
            self.finishActiveSession(with: existing.cancelResponse)
        }

        return await withCheckedContinuation { continuation in
            let buttonTitles = buttons.isEmpty ? ["OK"] : buttons
            let resolvedCancelResponse: NSApplication.ModalResponse = cancelResponse ?? (
                buttonTitles.count > 1 ? .alertSecondButtonReturn : .alertFirstButtonReturn
            )
            let cancelButtonIndex: Int? = if resolvedCancelResponse == .alertFirstButtonReturn {
                0
            } else if resolvedCancelResponse == .alertSecondButtonReturn, buttonTitles.count > 1 {
                1
            } else {
                nil
            }

            let panel = self.buildPanel(
                style: style,
                message: message,
                informative: informative,
                buttons: buttonTitles,
                cancelButtonIndex: cancelButtonIndex,
                accessory: accessory,
                level: level)

            panel.delegate = self
            panel.onCancel = { [weak self] in
                self?.finishActiveSession(with: resolvedCancelResponse)
            }

            var session = ActiveSession(
                panel: panel,
                cancelResponse: resolvedCancelResponse,
                continuation: continuation)

            if let autoDismissAfter, autoDismissAfter > 0 {
                session.autoDismissTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(autoDismissAfter * 1_000_000_000))
                    guard !Task.isCancelled, let self, let current = self.activeSession,
                          current.panel === panel
                    else { return }
                    self.finishActiveSession(with: resolvedCancelResponse)
                }
            }

            session.visibilityGuardTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self, let current = self.activeSession,
                      current.panel === panel
                else { return }
                if !current.panel.isVisible {
                    self.finishActiveSession(with: resolvedCancelResponse)
                }
            }

            self.activeSession = session
            panel.center()
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc
    private func handleButtonClick(_ sender: NSButton) {
        let response = NSApplication.ModalResponse(rawValue: sender.tag)
        self.finishActiveSession(with: response)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let session = self.activeSession,
              session.panel === window
        else { return }
        self.finishActiveSession(with: session.cancelResponse)
    }

    private func finishActiveSession(with response: NSApplication.ModalResponse) {
        guard var session = self.activeSession else { return }
        self.activeSession = nil
        session.autoDismissTask?.cancel()
        session.visibilityGuardTask?.cancel()
        session.panel.delegate = nil
        session.panel.orderOut(nil)
        let continuation = session.continuation
        session.continuation = nil
        continuation?.resume(returning: response)
    }

    private func buildPanel(
        style: NSAlert.Style,
        message: String,
        informative: String,
        buttons: [String],
        cancelButtonIndex: Int?,
        accessory: NSView?,
        level: NSWindow.Level) -> AlertPanel
    {
        let contentWidth: CGFloat = max(380, (accessory?.frame.width ?? 0) + 40)
        let horizontalPadding: CGFloat = 20
        let innerWidth = contentWidth - horizontalPadding * 2

        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 12
        rootStack.edgeInsets = NSEdgeInsets(top: 20, left: horizontalPadding, bottom: 16, right: horizontalPadding)
        rootStack.translatesAutoresizingMaskIntoConstraints = false

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .top
        headerRow.spacing = 12

        let iconView = NSImageView()
        iconView.image = self.iconImage(for: style)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 36),
            iconView.heightAnchor.constraint(equalToConstant: 36),
        ])

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 6

        let titleLabel = NSTextField(wrappingLabelWithString: message)
        titleLabel.font = .boldSystemFont(ofSize: 13)
        titleLabel.textColor = .labelColor
        titleLabel.preferredMaxLayoutWidth = innerWidth - 48
        textStack.addArrangedSubview(titleLabel)

        if !informative.isEmpty {
            let infoLabel = NSTextField(wrappingLabelWithString: informative)
            infoLabel.font = .systemFont(ofSize: 12)
            infoLabel.textColor = .secondaryLabelColor
            infoLabel.preferredMaxLayoutWidth = innerWidth - 48
            textStack.addArrangedSubview(infoLabel)
        }

        headerRow.addArrangedSubview(iconView)
        headerRow.addArrangedSubview(textStack)
        rootStack.addArrangedSubview(headerRow)

        if let accessory {
            accessory.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                accessory.widthAnchor.constraint(equalToConstant: max(innerWidth, accessory.frame.width)),
                accessory.heightAnchor.constraint(equalToConstant: max(24, accessory.frame.height)),
            ])
            rootStack.addArrangedSubview(accessory)
        }

        let buttonRow = NSStackView()
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 8
        buttonRow.translatesAutoresizingMaskIntoConstraints = false

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        buttonRow.addArrangedSubview(spacer)

        for (index, title) in buttons.enumerated().reversed() {
            let button = NSButton(title: title, target: self, action: #selector(self.handleButtonClick(_:)))
            button.bezelStyle = .rounded
            button.tag = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index
            if index == 0 {
                button.keyEquivalent = "\r"
            } else if index == cancelButtonIndex {
                button.keyEquivalent = "\u{1b}"
            }
            buttonRow.addArrangedSubview(button)
        }

        rootStack.addArrangedSubview(buttonRow)
        NSLayoutConstraint.activate([
            buttonRow.widthAnchor.constraint(equalToConstant: innerWidth),
        ])

        let container = NSView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: 180))
        container.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: container.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        container.layoutSubtreeIfNeeded()
        let fitted = container.fittingSize
        let finalSize = NSSize(width: max(contentWidth, fitted.width), height: max(120, fitted.height))

        let panel = AlertPanel(
            contentRect: NSRect(origin: .zero, size: finalSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        panel.title = "MihomoBar"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = level
        panel.collectionBehavior.insert(.moveToActiveSpace)
        panel.contentView = container
        panel.setContentSize(finalSize)
        return panel
    }

    private func iconImage(for style: NSAlert.Style) -> NSImage? {
        switch style {
        case .critical:
            return NSImage(systemSymbolName: "xmark.octagon.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.systemRed]))
        case .warning:
            return NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.systemOrange]))
        case .informational:
            return BrandIcon.image ?? NSImage(systemSymbolName: "info.circle.fill", accessibilityDescription: nil)
        @unknown default:
            return BrandIcon.image
        }
    }
}
