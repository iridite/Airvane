import Foundation

@MainActor
extension AppViewModel {
    func configureManagedProcessCallbacks() {
        if let managedProcess = self.processManager as? MihomoProcessManager {
            managedProcess.onLog = { [weak self] line in
                Task { @MainActor in
                    guard self?.isRemoteTarget != true else { return }
                    self?.appendMihomoLog(level: "info", message: line)
                }
            }
            managedProcess.onTermination = { [weak self] code in
                Task { @MainActor in
                    guard let self, !self.isRemoteTarget else { return }
                    self.handleUnexpectedCoreTermination(code: code)
                }
            }
        }
    }

    func resolveMihomoBinaryPathInBackground() async {
        guard let managedProcess = self.processManager as? MihomoProcessManager else {
            self.mihomoBinaryPath = self.processManager.detectedBinaryPath ?? "-"
            return
        }

        let resolved = await managedProcess.detectedBinaryPathAsync()
        let next = resolved ?? "-"
        if self.mihomoBinaryPath != next {
            self.mihomoBinaryPath = next
        }
    }

    func bootstrapDirectoriesAndLogs() {
        do {
            try self.workingDirectoryManager.bootstrapDirectories()
            ensureLogFileExists()
            seedBundledConfigIfNeeded()
        } catch {
            appendLog(level: "error", message: tr("log.working_dir_init_failed", error.localizedDescription))
        }
    }

    func start() {
        guard !self.didStart else { return }
        self.didStart = true
        self.bootstrapDirectoriesAndLogs()
        self.performDeferredInitialization()
        self.startMemoryGuardIfNeeded()
    }

    private func performDeferredInitialization() {
        restoreSavedConfigDirectory()
        restoreLastSuccessfulConfigIfAvailable()
        self.remoteConfigSubscriptions = loadPersistedRemoteConfigSubscriptions()
        pruneRemoteConfigSubscriptionsIfNeeded()
        restartRemoteConfigBackgroundTasksIfNeeded()
        self.ssidStrategyRules = loadPersistedSSIDStrategyRules()
        self.pruneSSIDStrategyRulesIfNeeded()
        self.remoteMachineStore.resetActiveTarget()
        if let configPath = self.configService.selectedConfig?.path {
            _ = self.applyExternalControllerFromSelectedConfigFile(configPath: configPath)
        } else {
            self.refreshControllerUIURL()
        }
        if let persisted = loadPersistedEditableSettingsSnapshot() {
            applyEditableSettingsSnapshotToUI(persisted)
            self.preserveLocalSettingsOnNextSync = true
            self.pendingAppLaunchOverlaySettings = persisted
        }
        let persistedSystemProxyExceptions = loadPersistedSystemProxyExceptions() ?? Self.defaultSystemProxyExceptions
        self.replaceSystemProxyExceptionsDraft(with: persistedSystemProxyExceptions)
        self.lastSavedSystemProxyExceptions = self.normalizedSystemProxyExceptionValues(persistedSystemProxyExceptions)

        self.startupRefreshTask = Task { [weak self] in
            guard let self else { return }
            await self.resolveMihomoBinaryPathInBackground()
            await self.refreshFromAPI(includeSlowCalls: true)
            await self.applyPendingAppLaunchSettingsOverlayIfNeeded()
            self.seedCoreFeatureRecoveryFromPersistedQuitState()
            if self.hasSystemProxyOpenIntent {
                await self.refreshSystemProxyHelperStatus()
                await self.refreshSystemProxyStatus()
                await self.ensureSystemProxyConsistencyOnFirstLaunchIfNeeded()
            } else {
                self.resetSystemProxyObservedState()
                self.didCheckSystemProxyConsistencyOnLaunch = true
            }
        }

        self.startConfigDirectoryMonitoringIfNeeded()
        if self.autoStartCore {
            if !self.shouldDeferAutoStartForMissingManagedCore() {
                self.autoStartTask = Task { [weak self] in
                    await self?.attemptAutoStartIfNeeded()
                }
            }
        }

        self.refreshSSIDStrategyState(requestAuthorizationIfNeeded: self.ssidStrategyEnabled)
        self.updateNetworkReachabilityMonitoringState()
        self.refreshMenuBarDisplaySnapshotIfNeeded()
    }
}

extension AppViewModel {
    static func migrateLegacyPreferencesIfNeeded(defaults: UserDefaults = .standard) {
        let migrationFlag = "airvane.migration.legacy_clashbar_defaults.v1"
        guard !defaults.bool(forKey: migrationFlag) else { return }
        defer { defaults.set(true, forKey: migrationFlag) }

        guard let legacyDefaults = UserDefaults(suiteName: "com.clashbar") else { return }
        let legacyDict = legacyDefaults.dictionaryRepresentation()
        for (key, value) in legacyDict where key.hasPrefix("clashbar.") {
            guard defaults.object(forKey: key) == nil else { continue }
            if key == "clashbar.last.success.config.path", let path = value as? String {
                let migratedPath = path.replacingOccurrences(
                    of: "/Library/Application Support/clashbar/",
                    with: "/Library/Application Support/airvane/")
                defaults.set(migratedPath, forKey: key)
            } else {
                defaults.set(value, forKey: key)
            }
        }
    }

    static func resolveBundledMihomoCoreFlag() -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: "AirvaneBundlesMihomoCore")
            ?? Bundle.main.object(forInfoDictionaryKey: "ClashBarBundlesMihomoCore")
        guard let value else {
            return true
        }

        if let number = value as? NSNumber {
            return number.boolValue
        }
        if let string = value as? String {
            return NSString(string: string).boolValue
        }
        return true
    }

    func hasInstalledManagedMihomoCore() -> Bool {
        FileManager.default.fileExists(
            atPath: workingDirectoryManager.managedCoreBinaryURL(for: self.coreEngine).path)
    }

    func shouldDeferAutoStartForMissingManagedCore() -> Bool {
        let bundlesSelectedCore = self.coreEngine == .mihomo && self.bundlesMihomoCore
        return !bundlesSelectedCore && !self.hasInstalledManagedMihomoCore()
    }

    func coreErrorMessage(_ error: Error) -> String {
        if let binaryResolutionError = error as? MihomoBinaryResolutionError {
            switch binaryResolutionError {
            case let .binaryNotFound(expectedBinaryName, expectedDirectory):
                if expectedBinaryName == CoreEngineKind.mihomo.capabilities.binaryName {
                    return tr("app.core.error.binary_not_found", expectedDirectory)
                }
                return binaryResolutionError.localizedDescription
            }
        }

        return error.localizedDescription
    }
}
