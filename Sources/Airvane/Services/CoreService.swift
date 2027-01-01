import Darwin
import Foundation

enum CoreLifecycleStatus: Equatable {
    case stopped
    case starting
    case running(pid: Int32)
    case failed(reason: String)
}

protocol MihomoControlling: AnyObject, Sendable {
    var engineKind: CoreEngineKind { get set }
    var status: CoreLifecycleStatus { get }
    var isRunning: Bool { get }
    var isRunningViaPrivilegedHelper: Bool { get }
    var detectedBinaryPath: String? { get }
    func validateConfigAsync(configPath: String) async throws
    @discardableResult
    func startAsync(
        configPath: String,
        controller: String,
        preferPrivileged: Bool,
        memoryLimitBytes: Int64) async throws -> CoreLifecycleStatus
    func stop()
    func stopAsync() async
    @discardableResult
    func restartAsync(
        configPath: String,
        controller: String,
        preferPrivileged: Bool,
        memoryLimitBytes: Int64) async throws -> CoreLifecycleStatus

    func validateConfig(configPath: String) async throws
    @discardableResult
    func start(
        configPath: String,
        controller: String,
        preferPrivileged: Bool,
        memoryLimitBytes: Int64) async throws -> CoreLifecycleStatus
    func stopImmediately()
    @discardableResult
    func restart(
        configPath: String,
        controller: String,
        preferPrivileged: Bool,
        memoryLimitBytes: Int64) async throws -> CoreLifecycleStatus
}

extension MihomoControlling {
    func validateConfig(configPath: String) async throws {
        try await self.validateConfigAsync(configPath: configPath)
    }

    @discardableResult
    func start(
        configPath: String,
        controller: String,
        preferPrivileged: Bool = false,
        memoryLimitBytes: Int64 = 0) async throws -> CoreLifecycleStatus
    {
        try await self.startAsync(
            configPath: configPath,
            controller: controller,
            preferPrivileged: preferPrivileged,
            memoryLimitBytes: memoryLimitBytes)
    }

    func stopImmediately() {
        self.stop()
    }

    func stop() async {
        await self.stopAsync()
    }

    @discardableResult
    func restart(
        configPath: String,
        controller: String,
        preferPrivileged: Bool = false,
        memoryLimitBytes: Int64 = 0) async throws -> CoreLifecycleStatus
    {
        try await self.restartAsync(
            configPath: configPath,
            controller: controller,
            preferPrivileged: preferPrivileged,
            memoryLimitBytes: memoryLimitBytes)
    }
}

enum MihomoBinaryResolutionError: LocalizedError {
    case binaryNotFound(expectedBinaryName: String, expectedDirectory: String)

    var errorDescription: String? {
        switch self {
        case let .binaryNotFound(expectedBinaryName, expectedDirectory):
            "\(expectedBinaryName) binary not found. Expected an executable named '\(expectedBinaryName)' in \(expectedDirectory)."
        }
    }
}

enum MihomoConfigValidationError: LocalizedError {
    case launchFailed(String)
    case timedOut(seconds: Int, details: String)
    case failed(exitCode: Int32, details: String)

    var errorDescription: String? {
        switch self {
        case let .launchFailed(message):
            return message
        case let .timedOut(seconds, details):
            let normalizedDetails = details.trimmingCharacters(in: .whitespacesAndNewlines)
            if normalizedDetails.isEmpty {
                return "mihomo -t timed out after \(seconds) seconds."
            }
            return "mihomo -t timed out after \(seconds) seconds.\n\(normalizedDetails)"
        case let .failed(exitCode, details):
            let normalizedDetails = details.trimmingCharacters(in: .whitespacesAndNewlines)
            if normalizedDetails.isEmpty {
                return "mihomo -t exited with code \(exitCode)."
            }
            return normalizedDetails
        }
    }
}

private final class LogFloodGate: @unchecked Sendable {
    private let maxLinesPerWindow = 200
    private let windowNanoseconds: UInt64 = 1_000_000_000
    private var windowStart: UInt64 = 0
    private var emitted = 0
    private var dropped = 0
    private var lastLine: String?

    func accept(_ lines: [String], now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> [String] {
        var accepted: [String] = []
        for line in lines {
            if now &- self.windowStart >= self.windowNanoseconds {
                if self.dropped > 0 {
                    accepted.append("[mihomo log] dropped \(self.dropped) flooding lines")
                }
                self.windowStart = now
                self.emitted = 0
                self.dropped = 0
                self.lastLine = nil
            }
            guard line != self.lastLine, self.emitted < self.maxLinesPerWindow else {
                self.dropped += 1
                continue
            }
            self.lastLine = line
            self.emitted += 1
            accepted.append(line)
        }
        return accepted
    }
}

private final class LineAccumulator: @unchecked Sendable {
    private var carry = Data()

    func append(_ data: Data) -> [String] {
        self.carry.append(data)
        var lines: [String] = []
        while let newlineIndex = self.carry.firstIndex(of: 0x0A) {
            let lineData = self.carry.subdata(in: self.carry.startIndex..<newlineIndex)
            self.carry.removeSubrange(self.carry.startIndex...newlineIndex)
            if let line = Self.normalize(lineData) {
                lines.append(line)
            }
        }
        return lines
    }

    func flushRemaining() -> String? {
        guard !self.carry.isEmpty else { return nil }
        let tail = self.carry
        self.carry = Data()
        return Self.normalize(tail)
    }

    private static func normalize(_ data: Data) -> String? {
        guard let raw = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private final class ProcessOutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func store(_ data: Data) {
        self.lock.withLock {
            self.data = data
        }
    }

    func load() -> Data {
        self.lock.withLock {
            self.data
        }
    }
}

final class MihomoProcessManager: MihomoControlling, @unchecked Sendable {
    private var _engineKind: CoreEngineKind = .mihomo
    var engineKind: CoreEngineKind {
        get { self.lock.withLock { self._engineKind } }
        set { self.lock.withLock { self._engineKind = newValue } }
    }

    private var _status: CoreLifecycleStatus = .stopped
    var status: CoreLifecycleStatus {
        self.lock.withLock { self._status }
    }
    private var process: Process?
    private var privilegedPid: Int32?
    private var privilegedMonitorTask: Task<Void, Never>?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var intentionalStop = false
    private let lock = NSLock()
    private let fileManager: FileManager
    private let workingDirectoryManager: WorkingDirectoryManager
    private let systemProxyService: SystemProxyService
    private let lifecycleQueue: DispatchQueue
    private let validationQueue: DispatchQueue
    private let configValidationTimeout: TimeInterval

    var onLog: ((String) -> Void)?
    var onTermination: ((Int32) -> Void)?

    var detectedBinaryPath: String? {
        try? self.resolveCoreBinary(for: self.engineKind)
    }

    func detectedBinaryPathAsync() async -> String? {
        let engine = self.engineKind
        return await withCheckedContinuation { continuation in
            self.validationQueue.async {
                continuation.resume(returning: try? self.resolveCoreBinary(for: engine))
            }
        }
    }

    var isRunningViaPrivilegedHelper: Bool {
        self.lock.withLock {
            self.privilegedPid != nil
        }
    }

    var isRunning: Bool {
        self.lock.withLock {
            self.process?.isRunning == true || self.privilegedPid != nil
        }
    }

    init(
        workingDirectoryManager: WorkingDirectoryManager = WorkingDirectoryManager(),
        systemProxyService: SystemProxyService = SystemProxyService(),
        fileManager: FileManager = .default,
        configValidationTimeout: TimeInterval = 10,
        lifecycleQueue: DispatchQueue? = nil,
        validationQueue: DispatchQueue? = nil)
    {
        self.workingDirectoryManager = workingDirectoryManager
        self.systemProxyService = systemProxyService
        self.fileManager = fileManager
        self.configValidationTimeout = configValidationTimeout
        self.lifecycleQueue = lifecycleQueue
            ?? DispatchQueue(label: "com.clashbar.mihomo-process.operations", qos: .userInitiated)
        self.validationQueue = validationQueue
            ?? DispatchQueue(label: "com.clashbar.mihomo-process.validation", qos: .userInitiated)
    }

    deinit {
        stop()
    }

    func validateConfig(configPath: String) throws {
        let engine = self.engineKind
        let capabilities = engine.capabilities
        let binary = try resolveCoreBinary(for: engine)

        let workingDirectoryURL = Self.resolveWorkingDirectoryURL(configPath: configPath)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.currentDirectoryURL = workingDirectoryURL
        proc.arguments = capabilities.validateArguments(
            workingDirectoryPath: workingDirectoryURL.path,
            configPath: configPath)

        let outputPipe = Pipe()
        proc.standardOutput = outputPipe
        proc.standardError = outputPipe

        do {
            try proc.run()
        } catch {
            try? outputPipe.fileHandleForWriting.close()
            try? outputPipe.fileHandleForReading.close()
            throw MihomoConfigValidationError.launchFailed(
                "Failed to run \(capabilities.binaryName) -t: \(error.localizedDescription)")
        }

        // Close parent's write end so the reader sees EOF immediately when the child exits.
        try? outputPipe.fileHandleForWriting.close()

        let outputBox = ProcessOutputBox()
        let outputDrainGroup = DispatchGroup()
        outputDrainGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            try? outputPipe.fileHandleForReading.close()
            outputBox.store(outputData)
            outputDrainGroup.leave()
        }

        let didExit = self.waitForProcessExit(proc, timeout: self.configValidationTimeout)
        if !didExit {
            self.onLog?("[mihomo config test] timeout after \(self.normalizedValidationTimeoutSeconds())s")
            proc.terminate()
            if !self.waitForProcessExit(proc, timeout: 1.0) {
                _ = Darwin.kill(proc.processIdentifier, SIGKILL)
                _ = self.waitForProcessExit(proc, timeout: 0.5)
            }
        }

        _ = outputDrainGroup.wait(timeout: .now() + 1.0)
        let outputData = outputBox.load()
        let outputText = String(data: outputData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard didExit else {
            throw MihomoConfigValidationError.timedOut(
                seconds: self.normalizedValidationTimeoutSeconds(),
                details: outputText)
        }

        guard proc.terminationStatus == 0 else {
            throw MihomoConfigValidationError.failed(exitCode: proc.terminationStatus, details: outputText)
        }

        if !outputText.isEmpty {
            self.onLog?("[mihomo config test] \(outputText)")
        }
    }

    func validateConfigAsync(configPath: String) async throws {
        try await self.runBlockingOperation(on: self.validationQueue) {
            try self.validateConfig(configPath: configPath)
        }
    }

    @discardableResult
    func start(
        configPath: String,
        controller: String,
        memoryLimitBytes: Int64 = 0) throws -> CoreLifecycleStatus
    {
        if let runningPid = lock.withLock({
            self.process?.isRunning == true ? self.process?.processIdentifier : self.privilegedPid
        }) {
            return .running(pid: runningPid)
        }

        let engine = self.engineKind
        let capabilities = engine.capabilities

        self.lock.withLock {
            self.intentionalStop = false
            self._status = .starting
        }

        let binary = try resolveCoreBinary(for: engine)
        let workingDirectoryURL = Self.resolveWorkingDirectoryURL(configPath: configPath)
        let effectiveConfigPath = try self.prepareEffectiveConfigPath(
            configPath: configPath,
            controller: controller,
            capabilities: capabilities)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.currentDirectoryURL = workingDirectoryURL
        proc.arguments = capabilities.launchArguments(
            workingDirectoryPath: workingDirectoryURL.path,
            configPath: effectiveConfigPath,
            controller: controller,
            memoryLimitBytes: memoryLimitBytes)

        let stdout = Pipe()
        let stderr = Pipe()
        proc.standardOutput = stdout
        proc.standardError = stderr
        self.lock.withLock {
            self.stdoutHandle = stdout.fileHandleForReading
            self.stderrHandle = stderr.fileHandleForReading
        }

        self.wireLogPipe(stdout.fileHandleForReading)
        self.wireLogPipe(stderr.fileHandleForReading)

        proc.terminationHandler = { [weak self] terminatedProcess in
            guard let self else { return }
            let code = terminatedProcess.terminationStatus
            self.handleProcessTermination(terminatedProcess, code: code)
        }

        do {
            try proc.run()
            let runningStatus = CoreLifecycleStatus.running(pid: proc.processIdentifier)
            self.lock.withLock {
                self.process = proc
                self._status = runningStatus
            }
            let startMessage =
                "[\(capabilities.binaryName) started] pid=\(proc.processIdentifier) " +
                "controller=\(controller) " +
                "binary=\(binary) " +
                "workdir=\(workingDirectoryURL.path)"
            self.onLog?(startMessage)
            return runningStatus
        } catch {
            let reason = "Failed to launch \(capabilities.binaryName): \(error.localizedDescription)"
            self.lock.withLock {
                self._status = .failed(reason: reason)
                self.intentionalStop = false
                self.releasePipeHandlesLocked()
            }
            self.onLog?("[\(capabilities.binaryName) error] \(reason)")
            throw error
        }
    }

    @discardableResult
    func startAsync(
        configPath: String,
        controller: String,
        preferPrivileged: Bool = false,
        memoryLimitBytes: Int64 = 0) async throws -> CoreLifecycleStatus
    {
        let engine = self.engineKind
        if preferPrivileged, engine.capabilities.tunPrivilegeModel == .privilegedHelperDaemon {
            return try await self.startViaPrivilegedHelperAsync(
                engine: engine,
                configPath: configPath,
                controller: controller,
                memoryLimitBytes: memoryLimitBytes)
        }
        return try await self.runBlockingOperation(on: self.lifecycleQueue) {
            try self.start(configPath: configPath, controller: controller, memoryLimitBytes: memoryLimitBytes)
        }
    }

    private func startViaPrivilegedHelperAsync(
        engine: CoreEngineKind,
        configPath: String,
        controller: String,
        memoryLimitBytes: Int64) async throws -> CoreLifecycleStatus
    {
        if let runningPid = lock.withLock({
            self.process?.isRunning == true ? self.process?.processIdentifier : self.privilegedPid
        }) {
            return .running(pid: runningPid)
        }

        let capabilities = engine.capabilities
        self.lock.withLock {
            self.intentionalStop = false
            self._status = .starting
        }

        do {
            try self.workingDirectoryManager.bootstrapDirectories(fileManager: self.fileManager)
            let workingDirectoryURL = Self.resolveWorkingDirectoryURL(configPath: configPath)
            let effectiveConfigPath = try self.prepareEffectiveConfigPath(
                configPath: configPath,
                controller: controller,
                capabilities: capabilities)
            let logPath = self.workingDirectoryManager.logsDirectoryURL
                .appendingPathComponent("\(capabilities.binaryName).log", isDirectory: false)
                .path

            let pid = try await self.systemProxyService.startPrivilegedCore(
                engine: engine,
                configPath: effectiveConfigPath,
                workingDirectory: workingDirectoryURL.path,
                logPath: logPath,
                memoryLimitBytes: memoryLimitBytes)

            let runningStatus = CoreLifecycleStatus.running(pid: pid)
            self.lock.withLock {
                self.privilegedPid = pid
                self._status = runningStatus
            }
            self.startPrivilegedCoreMonitor(expectedPid: pid, binaryName: capabilities.binaryName)
            let startMessage =
                "[\(capabilities.binaryName) started via helper] pid=\(pid) " +
                "controller=\(controller) " +
                "binary=\(capabilities.privilegedBinaryPath) " +
                "workdir=\(workingDirectoryURL.path)"
            self.onLog?(startMessage)
            return runningStatus
        } catch {
            let reason = "Failed to launch \(capabilities.binaryName) via helper: \(error.localizedDescription)"
            self.lock.withLock {
                self._status = .failed(reason: reason)
                self.intentionalStop = false
            }
            self.onLog?("[\(capabilities.binaryName) error] \(reason)")
            throw error
        }
    }

    private func startPrivilegedCoreMonitor(expectedPid: Int32, binaryName: String) {
        self.lock.withLock {
            self.privilegedMonitorTask?.cancel()
            self.privilegedMonitorTask = Task.detached(priority: .utility) { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard !Task.isCancelled, let self else { return }
                    guard let status = try? await self.systemProxyService.getPrivilegedCoreStatus() else {
                        continue
                    }
                    if status.running, status.pid == expectedPid {
                        continue
                    }
                    self.handlePrivilegedTermination(
                        expectedPid: expectedPid,
                        binaryName: binaryName,
                        exitCode: status.lastExitCode)
                    return
                }
            }
        }
    }

    private func handlePrivilegedTermination(expectedPid: Int32, binaryName: String, exitCode: Int32) {
        let outcome = self.lock.withLock { () -> (handled: Bool, intentional: Bool) in
            guard self.privilegedPid == expectedPid else {
                return (false, false)
            }
            let intentional = self.intentionalStop
            self.intentionalStop = false
            self.privilegedPid = nil
            self.privilegedMonitorTask?.cancel()
            self.privilegedMonitorTask = nil
            self._status = .stopped
            return (true, intentional)
        }

        guard outcome.handled else { return }
        if outcome.intentional {
            self.onLog?("[\(binaryName) stopped] exit=\(exitCode)")
        } else {
            self.onLog?("[\(binaryName) terminated] exit=\(exitCode)")
            self.onTermination?(exitCode)
        }
    }

    func stop() {
        let (running, activePrivilegedPid): (Process?, Int32?) = self.lock.withLock {
            self.intentionalStop = true
            self.privilegedMonitorTask?.cancel()
            self.privilegedMonitorTask = nil
            return (self.process, self.privilegedPid)
        }

        if let pid = activePrivilegedPid {
            let name = self.engineKind.capabilities.binaryName
            self.onLog?("[\(name) stop via helper] pid=\(pid)")
            self.systemProxyService.stopPrivilegedCoreBlocking(graceTimeoutMs: 1500, timeout: 2.5)
            self.lock.withLock {
                self.privilegedPid = nil
                self._status = .stopped
                self.intentionalStop = false
            }
            self.onLog?("[\(name) stopped] exit=0")
        }

        guard let running else {
            self.lock.withLock {
                self._status = .stopped
                self.intentionalStop = false
                self.releasePipeHandlesLocked()
            }
            return
        }

        guard running.isRunning else {
            self.handleProcessTermination(running, code: running.terminationStatus)
            return
        }

        self.onLog?("[mihomo stop] terminate signal sent pid=\(running.processIdentifier)")
        running.terminate()

        if self.waitForProcessExit(running, timeout: 2.0) {
            self.handleProcessTermination(running, code: running.terminationStatus)
            return
        }

        self.onLog?("[mihomo stop] force kill pid=\(running.processIdentifier)")
        _ = Darwin.kill(running.processIdentifier, SIGKILL)
        _ = self.waitForProcessExit(running, timeout: 1.0)
        self.handleProcessTermination(running, code: running.terminationStatus)
    }

    func stopImmediately() {
        let (running, activePrivilegedPid): (Process?, Int32?) = self.lock.withLock {
            self.intentionalStop = true
            self.privilegedMonitorTask?.cancel()
            self.privilegedMonitorTask = nil
            return (self.process, self.privilegedPid)
        }

        if let pid = activePrivilegedPid {
            let name = self.engineKind.capabilities.binaryName
            self.onLog?("[\(name) stop via helper] pid=\(pid)")
            self.systemProxyService.stopPrivilegedCoreBlocking(graceTimeoutMs: 800, timeout: 1.2)
            self.lock.withLock {
                self.privilegedPid = nil
                self._status = .stopped
                self.intentionalStop = false
            }
        }

        guard let running, running.isRunning else {
            self.lock.withLock {
                self._status = .stopped
                self.intentionalStop = false
                self.releasePipeHandlesLocked()
            }
            return
        }

        self.onLog?("[mihomo stop] terminate signal sent pid=\(running.processIdentifier)")
        running.terminate()

        if self.waitForProcessExit(running, timeout: 0.4) {
            self.handleProcessTermination(running, code: running.terminationStatus)
            return
        }

        self.onLog?("[mihomo stop] force kill pid=\(running.processIdentifier)")
        _ = Darwin.kill(running.processIdentifier, SIGKILL)
        _ = self.waitForProcessExit(running, timeout: 0.2)
        self.handleProcessTermination(running, code: running.terminationStatus)
    }

    func stopAsync() async {
        let hasPrivileged = self.lock.withLock { () -> Bool in
            guard self.privilegedPid != nil else { return false }
            self.intentionalStop = true
            self.privilegedMonitorTask?.cancel()
            self.privilegedMonitorTask = nil
            return true
        }
        if hasPrivileged {
            let name = self.engineKind.capabilities.binaryName
            try? await self.systemProxyService.stopPrivilegedCore(graceTimeoutMs: 1500)
            self.lock.withLock {
                self.privilegedPid = nil
                self._status = .stopped
                self.intentionalStop = false
            }
            self.onLog?("[\(name) stopped] exit=0")
        }
        await self.runBlockingOperation(on: self.lifecycleQueue) {
            self.stop()
        }
    }

    @discardableResult
    func restartAsync(
        configPath: String,
        controller: String,
        preferPrivileged: Bool = false,
        memoryLimitBytes: Int64 = 0) async throws -> CoreLifecycleStatus
    {
        await self.stopAsync()
        return try await self.startAsync(
            configPath: configPath,
            controller: controller,
            preferPrivileged: preferPrivileged,
            memoryLimitBytes: memoryLimitBytes)
    }

    private func handleProcessTermination(_ terminatedProcess: Process, code: Int32) {
        let outcome = self.lock.withLock { () -> (handled: Bool, intentional: Bool) in
            guard let current = process, current === terminatedProcess else {
                return (false, false)
            }

            let intentional = self.intentionalStop
            self.intentionalStop = false
            self.process = nil
            self._status = .stopped
            self.releasePipeHandlesLocked()
            return (true, intentional)
        }

        guard outcome.handled else { return }

        if outcome.intentional {
            self.onLog?("[mihomo stopped] exit=\(code)")
        } else {
            self.onLog?("[mihomo terminated] exit=\(code)")
            self.onTermination?(code)
        }
    }

    private func waitForProcessExit(_ process: Process, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline {
            usleep(50000)
        }
        return !process.isRunning
    }

    private func runBlockingOperation<Value: Sendable>(
        on queue: DispatchQueue,
        _ operation: @escaping @Sendable () throws -> Value) async throws -> Value
    {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    try continuation.resume(returning: operation())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func runBlockingOperation(
        on queue: DispatchQueue,
        _ operation: @escaping @Sendable () -> Void) async
    {
        await withCheckedContinuation { continuation in
            queue.async {
                operation()
                continuation.resume()
            }
        }
    }

    private func normalizedValidationTimeoutSeconds() -> Int {
        max(1, Int(self.configValidationTimeout.rounded(.awayFromZero)))
    }

    private func prepareEffectiveConfigPath(
        configPath: String,
        controller: String,
        capabilities: CoreCapabilities) throws -> String
    {
        guard !capabilities.supportsExternalControllerFlag else {
            return configPath
        }
        let raw = try String(contentsOfFile: configPath, encoding: .utf8)
        let hasExternalController = raw
            .split(whereSeparator: \.isNewline)
            .contains { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return false }
                let hasNoIndent = !line.hasPrefix(" ") && !line.hasPrefix("\t")
                return hasNoIndent && trimmed.hasPrefix("external-controller:")
            }
        guard !hasExternalController else {
            return configPath
        }

        // ponytail: concord run has no -ext-ctl flag; prepend controller into a disposable runtime copy only when missing.
        try self.workingDirectoryManager.bootstrapDirectories(fileManager: self.fileManager)
        let runtimeURL = self.workingDirectoryManager.concordRuntimeConfigURL
        let synthesized = "external-controller: \"\(controller)\"\n" + raw
        try synthesized.write(to: runtimeURL, atomically: true, encoding: .utf8)
        return runtimeURL.path
    }

    private func resolveCoreBinary(for engine: CoreEngineKind) throws -> String {
        try self.workingDirectoryManager.bootstrapDirectories(fileManager: self.fileManager)

        let binaryName = engine.capabilities.binaryName
        let managedBinaryPath = self.workingDirectoryManager.managedCoreBinaryURL(for: engine).path

        if self.fileManager.fileExists(atPath: managedBinaryPath) {
            try self.ensureExecutableIfNeeded(at: managedBinaryPath)
            if self.fileManager.isExecutableFile(atPath: managedBinaryPath) {
                try self.validateBinarySecurity(at: managedBinaryPath)
                return managedBinaryPath
            }
        }

        if engine == .mihomo {
            if let bundledBinaryPath = self.firstBundledExecutableBinaryPath() {
                try self.validateBinarySecurity(at: bundledBinaryPath)
                let migratedBinaryPath = try self.copyBundledBinaryToManagedCore(
                    bundledPath: bundledBinaryPath,
                    managedPath: managedBinaryPath)
                try self.validateBinarySecurity(at: migratedBinaryPath)
                return migratedBinaryPath
            }

            if let bundledCompressedBinaryPath = self.firstBundledCompressedBinaryPath() {
                try self.validateBinarySecurity(at: bundledCompressedBinaryPath)
                let migratedBinaryPath = try self.decompressBundledBinaryToManagedCore(
                    compressedPath: bundledCompressedBinaryPath,
                    managedPath: managedBinaryPath)
                try self.validateBinarySecurity(at: migratedBinaryPath)
                return migratedBinaryPath
            }
        }

        throw MihomoBinaryResolutionError.binaryNotFound(
            expectedBinaryName: binaryName,
            expectedDirectory: self.workingDirectoryManager.coreDirectoryURL.path)
    }

    private func firstBundledExecutableBinaryPath() -> String? {
        for candidate in self.bundledBinaryCandidates() where self.fileManager.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return nil
    }

    private func firstBundledCompressedBinaryPath() -> String? {
        for candidate in self.bundledCompressedBinaryCandidates() where self.fileManager.fileExists(atPath: candidate) {
            return candidate
        }
        return nil
    }

    private func bundledBinaryCandidates() -> [String] {
        Self.bundledBinaryCandidates(binaryName: "mihomo")
    }

    private func bundledCompressedBinaryCandidates() -> [String] {
        Self.bundledBinaryCandidates(binaryName: "mihomo.gz")
    }

    private static func bundledBinaryCandidates(binaryName: String) -> [String] {
        let resourceRoots = AppResourceBundleLocator.candidateResourceRoots()
        let relativeLayouts = ["bin/\(binaryName)", "Resources/bin/\(binaryName)", binaryName]

        var deduplicated: [String] = []
        var seen = Set<String>()
        for root in resourceRoots {
            for relative in relativeLayouts {
                let normalized = root.appendingPathComponent(relative).standardizedFileURL.path
                if seen.insert(normalized).inserted {
                    deduplicated.append(normalized)
                }
            }
        }
        return deduplicated
    }

    private func copyBundledBinaryToManagedCore(bundledPath: String, managedPath: String) throws -> String {
        if self.fileManager.fileExists(atPath: managedPath) {
            try self.fileManager.removeItem(atPath: managedPath)
        }

        do {
            try self.fileManager.copyItem(atPath: bundledPath, toPath: managedPath)
            self.onLog?("[mihomo binary] copied bundled core to \(managedPath)")
            try self.ensureExecutableIfNeeded(at: managedPath)
            return managedPath
        } catch {
            throw NSError(
                domain: "Airvane.Core",
                code: 500,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "failed to migrate mihomo binary to \(managedPath): \(error.localizedDescription)",
                ])
        }
    }

    private func decompressBundledBinaryToManagedCore(compressedPath: String, managedPath: String) throws -> String {
        let temporaryPath = managedPath + ".tmp"
        if self.fileManager.fileExists(atPath: temporaryPath) {
            try self.fileManager.removeItem(atPath: temporaryPath)
        }
        if self.fileManager.fileExists(atPath: managedPath) {
            try self.fileManager.removeItem(atPath: managedPath)
        }

        self.fileManager.createFile(atPath: temporaryPath, contents: nil)
        let outputURL = URL(fileURLWithPath: temporaryPath)
        let outputHandle = try FileHandle(forWritingTo: outputURL)
        let errorPipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        process.arguments = ["-c", compressedPath]
        process.standardOutput = outputHandle
        process.standardError = errorPipe

        do {
            try process.run()
            process.waitUntilExit()
            try outputHandle.close()

            guard process.terminationStatus == 0 else {
                let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                let errorText = String(data: errorData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown error"
                try? self.fileManager.removeItem(atPath: temporaryPath)
                throw NSError(
                    domain: "Airvane.Core",
                    code: 500,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "failed to decompress bundled mihomo binary from \(compressedPath): \(errorText)",
                    ])
            }

            try self.fileManager.moveItem(atPath: temporaryPath, toPath: managedPath)
            self.onLog?("[mihomo binary] decompressed bundled core to \(managedPath)")
            try self.ensureExecutableIfNeeded(at: managedPath)
            return managedPath
        } catch {
            try? outputHandle.close()
            try? self.fileManager.removeItem(atPath: temporaryPath)
            if let error = error as NSError?, error.domain == "Airvane.Core" {
                throw error
            }
            throw NSError(
                domain: "Airvane.Core",
                code: 500,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "failed to migrate compressed mihomo binary to \(managedPath): \(error.localizedDescription)",
                ])
        }
    }

    private func ensureExecutableIfNeeded(at path: String) throws {
        guard self.fileManager.fileExists(atPath: path) else {
            throw NSError(
                domain: "Airvane.Core",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "mihomo binary not found at \(path)"])
        }

        guard !self.fileManager.isExecutableFile(atPath: path) else { return }
        try self.fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    }

    private func validateBinarySecurity(at path: String) throws {
        let url = URL(fileURLWithPath: path)
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])

        if values.isSymbolicLink == true {
            throw NSError(
                domain: "Airvane.Core",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "mihomo binary path must not be a symbolic link: \(path)"])
        }
        if values.isRegularFile != true {
            throw NSError(
                domain: "Airvane.Core",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "mihomo binary must be a regular file: \(path)"])
        }

        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        let uid = Int(getuid())
        if let owner = attrs[.ownerAccountID] as? NSNumber {
            let ownerID = owner.intValue
            if ownerID != 0, ownerID != uid {
                throw NSError(
                    domain: "Airvane.Core",
                    code: 403,
                    userInfo: [NSLocalizedDescriptionKey: "mihomo binary owner must be current user or root: \(path)"])
            }
        }

        if let perm = attrs[.posixPermissions] as? NSNumber {
            let mode = perm.intValue
            if (mode & 0o022) != 0 {
                throw NSError(
                    domain: "Airvane.Core",
                    code: 403,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "mihomo binary permissions are too permissive " +
                            "(writable by group/others): \(path)",
                    ])
            }
        }
    }

    private static func resolveWorkingDirectoryURL(configPath: String) -> URL {
        let configDirectoryURL = URL(fileURLWithPath: configPath)
            .standardizedFileURL
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
        if configDirectoryURL.lastPathComponent == "config" {
            return configDirectoryURL.deletingLastPathComponent()
        }
        return configDirectoryURL
    }

    private func wireLogPipe(_ handle: FileHandle) {
        let accumulator = LineAccumulator()
        let gate = LogFloodGate()
        handle.readabilityHandler = { [weak self] readable in
            let data = readable.availableData
            if data.isEmpty {
                if let tail = accumulator.flushRemaining() {
                    self?.onLog?(tail)
                }
                return
            }
            for line in gate.accept(accumulator.append(data)) {
                self?.onLog?(line)
            }
        }
    }

    private func releasePipeHandlesLocked() {
        self.stdoutHandle?.readabilityHandler = nil
        self.stderrHandle?.readabilityHandler = nil
        self.stdoutHandle?.closeFile()
        self.stderrHandle?.closeFile()
        self.stdoutHandle = nil
        self.stderrHandle = nil
    }
}
