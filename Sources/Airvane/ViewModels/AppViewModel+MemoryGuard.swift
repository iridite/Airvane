import Foundation

/// Pure two-stage memory-guard state machine:
/// Stage 1: D=5 consecutive samples above threshold -> trigger Go runtime GC (`PUT /gc`) and wait 15s.
/// Stage 2: If usage stays above threshold after GC grace period -> restart core (600s cooldown, max M=3 restarts
/// before tripping for the current session, automatic reset after D below-threshold samples post-cooldown).
struct MemoryGuardEngine: Equatable {
    static let debounceSamples = 5
    static let gcGracePeriod: TimeInterval = 15
    static let cooldown: TimeInterval = 600
    static let maxRestarts = 3

    enum Decision: Equatable {
        case none
        case gc
        case restart
        case trip
    }

    struct State: Equatable {
        var overThresholdStreak = 0
        var belowThresholdStreak = 0
        var consecutiveRestarts = 0
        var cooldownUntil: TimeInterval = 0
        var gcSupported = true
        var gcAttemptedForCurrentSpike = false
        var gcGraceUntil: TimeInterval = 0
        var tripped = false
    }

    let thresholdBytes: Int64
    var state = State()

    mutating func markGCUnsupported() {
        self.state.gcSupported = false
        self.state.gcAttemptedForCurrentSpike = false
        self.state.gcGraceUntil = 0
    }

    mutating func ingest(_ bytes: Int64, now: TimeInterval) -> Decision {
        guard !self.state.tripped, self.thresholdBytes > 0 else { return .none }
        if bytes > self.thresholdBytes {
            self.state.belowThresholdStreak = 0
            if now < self.state.gcGraceUntil {
                return .none
            }
            self.state.overThresholdStreak += 1
            guard self.state.overThresholdStreak >= Self.debounceSamples,
                  now >= self.state.cooldownUntil
            else { return .none }

            if self.state.gcSupported, !self.state.gcAttemptedForCurrentSpike {
                self.state.gcAttemptedForCurrentSpike = true
                self.state.gcGraceUntil = now + Self.gcGracePeriod
                self.state.overThresholdStreak = 0
                return .gc
            }

            self.state.gcAttemptedForCurrentSpike = false
            self.state.gcGraceUntil = 0
            self.state.consecutiveRestarts += 1
            if self.state.consecutiveRestarts > Self.maxRestarts {
                self.state.tripped = true
                return .trip
            }
            self.state.cooldownUntil = now + Self.cooldown
            self.state.overThresholdStreak = 0
            return .restart
        }

        self.state.overThresholdStreak = 0
        self.state.gcAttemptedForCurrentSpike = false
        self.state.gcGraceUntil = 0
        guard self.state.consecutiveRestarts > 0, now >= self.state.cooldownUntil else {
            self.state.belowThresholdStreak = 0
            return .none
        }
        self.state.belowThresholdStreak += 1
        if self.state.belowThresholdStreak >= Self.debounceSamples {
            self.state.consecutiveRestarts = 0
            self.state.belowThresholdStreak = 0
        }
        return .none
    }
}

@MainActor
extension AppViewModel {
    var memoryGuardEnabled: Bool {
        self.memoryGuardThresholdMB > 0
    }

    func startMemoryGuardIfNeeded() {
        guard self.memoryGuardEnabled else { return }
        let thresholdBytes = Int64(self.memoryGuardThresholdMB) * 1_048_576
        if self.memoryGuardEngine?.thresholdBytes != thresholdBytes {
            var engine = MemoryGuardEngine(thresholdBytes: thresholdBytes)
            if !self.coreCapabilities.supportsDebugGC {
                engine.markGCUnsupported()
            }
            self.memoryGuardEngine = engine
        }
        self.updateDataAcquisitionPolicy()
    }

    func stopMemoryGuard() {
        self.memoryGuardEngine = nil
        self.updateDataAcquisitionPolicy()
    }

    func ingestMemorySample(_ bytes: Int64) {
        guard !self.isRemoteTarget, self.memoryGuardEnabled, var engine = self.memoryGuardEngine else { return }
        let decision = engine.ingest(bytes, now: Date().timeIntervalSinceReferenceDate)
        self.memoryGuardEngine = engine

        switch decision {
        case .none:
            break
        case .gc:
            let mb = self.memoryGuardThresholdMB
            self.appendLog(level: "info", message: self.tr("app.memoryguard.gc_triggered", mb))
            Task { [weak self] in
                guard let self else { return }
                let result = await self.triggerCoreGC(silent: true)
                if result == .unsupported {
                    self.memoryGuardEngine?.markGCUnsupported()
                }
            }
        case .restart:
            let mb = self.memoryGuardThresholdMB
            self.appendLog(level: "warning", message: self.tr("app.memoryguard.restarted", mb))
            self.statusItemBanner = StatusItemBanner(
                symbolName: "memorychip",
                title: self.tr("ui.banner.memory_guard.restarted"),
                primaryDetail: "\(mb) MB",
                secondaryDetail: nil)
            Task { [weak self] in
                await self?.restartCore(trigger: .restart)
            }
        case .trip:
            let mb = self.memoryGuardThresholdMB
            self.appendLog(
                level: "error",
                message: self.tr("app.memoryguard.tripped", mb, MemoryGuardEngine.maxRestarts))
            self.statusItemBanner = StatusItemBanner(
                symbolName: "exclamationmark.triangle.fill",
                title: self.tr("ui.banner.memory_guard.tripped"),
                primaryDetail: "\(mb) MB",
                secondaryDetail: nil)
        }
    }
}
