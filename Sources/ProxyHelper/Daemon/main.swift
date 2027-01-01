import Darwin
import Foundation
import ProxyHelperShared
import Security
import SystemConfiguration

private enum ProxyHelperError: LocalizedError {
    case invalidHost
    case invalidPort
    case missingPreferences
    case missingCurrentSet
    case noEnabledNetworkServices
    case systemConfigurationFailure(action: String, code: Int32, detail: String)

    var errorDescription: String? {
        switch self {
        case .invalidHost:
            "Invalid proxy host"
        case .invalidPort:
            "Invalid proxy port"
        case .missingPreferences:
            "Unable to access system network preferences"
        case .missingCurrentSet:
            "Unable to find current network set"
        case .noEnabledNetworkServices:
            "No enabled network services found"
        case let .systemConfigurationFailure(action, _, detail):
            "\(action) failed: \(detail)"
        }
    }
}

private final class SystemProxyConfigurator {
    private struct ProxyEntrySpec {
        let enableKey: String
        let hostKey: String
        let portKey: String
    }

    private static let proxyEntrySpecs: [ProxyEntrySpec] = [
        ProxyEntrySpec(
            enableKey: kSCPropNetProxiesHTTPEnable as String,
            hostKey: kSCPropNetProxiesHTTPProxy as String,
            portKey: kSCPropNetProxiesHTTPPort as String),
        ProxyEntrySpec(
            enableKey: kSCPropNetProxiesHTTPSEnable as String,
            hostKey: kSCPropNetProxiesHTTPSProxy as String,
            portKey: kSCPropNetProxiesHTTPSPort as String),
        ProxyEntrySpec(
            enableKey: kSCPropNetProxiesSOCKSEnable as String,
            hostKey: kSCPropNetProxiesSOCKSProxy as String,
            portKey: kSCPropNetProxiesSOCKSPort as String),
    ]

    func setSystemProxy(host: String, httpPort: Int, httpsPort: Int, socksPort: Int) throws {
        try self.validate(host: host)
        let ports = try validatedPorts(
            httpPort: httpPort,
            httpsPort: httpsPort,
            socksPort: socksPort,
            requiresEnabledProxy: true)

        try withMutableProxyProtocols { protocols in
            for proxyProtocol in protocols {
                var config = self.configuration(for: proxyProtocol)
                let portValues = [ports.httpPort, ports.httpsPort, ports.socksPort]
                for (spec, portValue) in zip(Self.proxyEntrySpecs, portValues) {
                    self.configureProxyEntry(
                        config: &config,
                        spec: spec,
                        host: host,
                        port: portValue)
                }

                guard SCNetworkProtocolSetConfiguration(proxyProtocol, config as CFDictionary) else {
                    throw self.systemConfigurationError(action: "Set proxy configuration")
                }
            }
        }
    }

    func clearSystemProxy() throws {
        try self.withMutableProxyProtocols { protocols in
            for proxyProtocol in protocols {
                var config = self.configuration(for: proxyProtocol)
                for spec in Self.proxyEntrySpecs {
                    self.configureProxyEntry(config: &config, spec: spec, host: "", port: 0)
                }

                guard SCNetworkProtocolSetConfiguration(proxyProtocol, config as CFDictionary) else {
                    throw self.systemConfigurationError(action: "Clear proxy configuration")
                }
            }
        }
    }

    func isSystemProxyEnabled() throws -> Bool {
        let preferences = try makePreferences()
        let protocols = try proxyProtocols(from: preferences)

        for proxyProtocol in protocols {
            let config = self.configuration(for: proxyProtocol)
            if Self.proxyEntrySpecs.contains(where: { isEnabled(config: config, key: $0.enableKey) }) {
                return true
            }
        }

        return false
    }

    func isSystemProxyConfigured(host: String, httpPort: Int, httpsPort: Int, socksPort: Int) throws -> Bool {
        try self.validate(host: host)
        let ports = try validatedPorts(
            httpPort: httpPort,
            httpsPort: httpsPort,
            socksPort: socksPort,
            requiresEnabledProxy: true)

        let preferences = try makePreferences()
        let protocols = try proxyProtocols(from: preferences)
        let expectedPorts = [ports.httpPort, ports.httpsPort, ports.socksPort]

        for proxyProtocol in protocols {
            let config = self.configuration(for: proxyProtocol)
            for (spec, expectedPort) in zip(Self.proxyEntrySpecs, expectedPorts) {
                guard self.proxyMatchesExpectedState(
                    config: config,
                    spec: spec,
                    expectedHost: host,
                    expectedPort: expectedPort)
                else {
                    return false
                }
            }
        }

        return true
    }

    func systemProxyActiveTarget() throws -> (host: String, port: Int)? {
        let preferences = try makePreferences()
        let protocols = try proxyProtocols(from: preferences)

        for proxyProtocol in protocols {
            let config = self.configuration(for: proxyProtocol)
            for spec in Self.proxyEntrySpecs {
                guard self.isEnabled(config: config, key: spec.enableKey) else {
                    continue
                }
                let host = (config[spec.hostKey] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !host.isEmpty else {
                    continue
                }
                guard let port = self.intValue(config[spec.portKey]), port > 0 else {
                    continue
                }
                return (host: host, port: port)
            }
        }

        return nil
    }

    func systemProxyExceptions() throws -> [String] {
        let preferences = try makePreferences()
        let protocols = try proxyProtocols(from: preferences)
        var aggregated: [String] = []
        var seen: Set<String> = []

        for proxyProtocol in protocols {
            let config = self.configuration(for: proxyProtocol)
            for value in self.exceptionsList(from: config) {
                let key = value.lowercased()
                guard seen.insert(key).inserted else { continue }
                aggregated.append(value)
            }
        }

        return aggregated
    }

    func setSystemProxyExceptions(_ exceptions: [String]) throws {
        let normalized = self.normalizedExceptions(exceptions)

        try self.withMutableProxyProtocols { protocols in
            for proxyProtocol in protocols {
                var config = self.configuration(for: proxyProtocol)
                config[kSCPropNetProxiesExceptionsList as String] = normalized
                config[kSCPropNetProxiesExcludeSimpleHostnames as String] = 0

                guard SCNetworkProtocolSetConfiguration(proxyProtocol, config as CFDictionary) else {
                    throw self.systemConfigurationError(action: "Set proxy exceptions")
                }
            }
        }
    }

    private func validate(host: String) throws {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            throw ProxyHelperError.invalidHost
        }
    }

    private func validatedPorts(
        httpPort: Int,
        httpsPort: Int,
        socksPort: Int,
        requiresEnabledProxy: Bool) throws -> (httpPort: Int, httpsPort: Int, socksPort: Int)
    {
        let httpPort = try validatedPort(httpPort)
        let httpsPort = try validatedPort(httpsPort)
        let socksPort = try validatedPort(socksPort)

        if requiresEnabledProxy, httpPort == 0, httpsPort == 0, socksPort == 0 {
            throw ProxyHelperError.invalidPort
        }

        return (httpPort: httpPort, httpsPort: httpsPort, socksPort: socksPort)
    }

    private func validatedPort(_ value: Int) throws -> Int {
        guard (0...65535).contains(value) else {
            throw ProxyHelperError.invalidPort
        }
        return value
    }

    private func configureProxyEntry(
        config: inout [String: Any],
        spec: ProxyEntrySpec,
        host: String,
        port: Int)
    {
        if port > 0 {
            config[spec.enableKey] = 1
            config[spec.hostKey] = host
            config[spec.portKey] = port
        } else {
            config[spec.enableKey] = 0
            config[spec.hostKey] = ""
            config[spec.portKey] = 0
        }
    }

    private func withMutableProxyProtocols(_ update: ([SCNetworkProtocol]) throws -> Void) throws {
        let preferences = try makePreferences()

        guard SCPreferencesLock(preferences, true) else {
            throw self.systemConfigurationError(action: "Lock system preferences")
        }
        defer { SCPreferencesUnlock(preferences) }

        let protocols = try proxyProtocols(from: preferences)
        try update(protocols)

        guard SCPreferencesCommitChanges(preferences) else {
            throw self.systemConfigurationError(action: "Commit proxy preferences")
        }
        guard SCPreferencesApplyChanges(preferences) else {
            throw self.systemConfigurationError(action: "Apply proxy preferences")
        }
    }

    private func makePreferences() throws -> SCPreferences {
        guard let preferences = SCPreferencesCreate(nil, "com.airvane.helper" as CFString, nil) else {
            throw ProxyHelperError.missingPreferences
        }
        return preferences
    }

    private func proxyProtocols(from preferences: SCPreferences) throws -> [SCNetworkProtocol] {
        guard let currentSet = SCNetworkSetCopyCurrent(preferences) else {
            throw ProxyHelperError.missingCurrentSet
        }

        guard let services = SCNetworkSetCopyServices(currentSet) as? [SCNetworkService] else {
            throw ProxyHelperError.noEnabledNetworkServices
        }

        let protocols = services.compactMap { service -> SCNetworkProtocol? in
            guard SCNetworkServiceGetEnabled(service) else {
                return nil
            }
            return SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies)
        }

        guard !protocols.isEmpty else {
            throw ProxyHelperError.noEnabledNetworkServices
        }

        return protocols
    }

    private func configuration(for proxyProtocol: SCNetworkProtocol) -> [String: Any] {
        (SCNetworkProtocolGetConfiguration(proxyProtocol) as? [String: Any]) ?? [:]
    }

    private func exceptionsList(from config: [String: Any]) -> [String] {
        let key = kSCPropNetProxiesExceptionsList as String

        if let values = config[key] as? [String] {
            return self.normalizedExceptions(values)
        }

        if let values = config[key] as? [NSString] {
            return self.normalizedExceptions(values.map(String.init))
        }

        if let values = config[key] as? [Any] {
            let strings = values.compactMap { value -> String? in
                if let string = value as? String {
                    return string
                }
                if let string = value as? NSString {
                    return String(string)
                }
                return nil
            }
            return self.normalizedExceptions(strings)
        }

        return []
    }

    private func normalizedExceptions(_ values: [String]) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []

        for value in values {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            guard seen.insert(key).inserted else { continue }
            result.append(trimmed)
        }

        return result
    }

    private func isEnabled(config: [String: Any], key: String) -> Bool {
        if let value = config[key] as? NSNumber {
            return value.intValue != 0
        }
        if let value = config[key] as? Int {
            return value != 0
        }
        if let value = config[key] as? Bool {
            return value
        }
        return false
    }

    private func proxyHostAndPortMatch(
        config: [String: Any],
        spec: ProxyEntrySpec,
        expectedHost: String,
        expectedPort: Int) -> Bool
    {
        let currentHost = (config[spec.hostKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        let normalizedExpectedHost = expectedHost
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard currentHost == normalizedExpectedHost else {
            return false
        }

        return self.intValue(config[spec.portKey]) == expectedPort
    }

    private func proxyMatchesExpectedState(
        config: [String: Any],
        spec: ProxyEntrySpec,
        expectedHost: String,
        expectedPort: Int) -> Bool
    {
        let enabled = self.isEnabled(config: config, key: spec.enableKey)
        if expectedPort == 0 {
            return !enabled
        }
        guard enabled else {
            return false
        }
        return self.proxyHostAndPortMatch(
            config: config,
            spec: spec,
            expectedHost: expectedHost,
            expectedPort: expectedPort)
    }

    private func intValue(_ value: Any?) -> Int? {
        if let intValue = value as? Int {
            return intValue
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let string = value as? String {
            return Int(string)
        }
        return nil
    }

    private func systemConfigurationError(action: String) -> ProxyHelperError {
        let code = SCError()
        let detail = String(cString: SCErrorString(code))
        return .systemConfigurationFailure(action: action, code: code, detail: detail)
    }
}

private final class PrivilegedCoreController: @unchecked Sendable {
    private enum CoreError: LocalizedError {
        case unsupportedEngine(String)
        case invalidPath(String)
        case insecureBinary(String)
        case launchFailed(String)

        var errorDescription: String? {
            switch self {
            case let .unsupportedEngine(engine):
                "Unsupported privileged core engine: \(engine)"
            case let .invalidPath(detail):
                "Invalid privileged core path: \(detail)"
            case let .insecureBinary(detail):
                "Privileged core binary failed security check: \(detail)"
            case let .launchFailed(detail):
                "Failed to launch privileged core: \(detail)"
            }
        }
    }

    // ponytail: only concord uses daemon-managed elevation today; widen when another core needs it.
    private static let allowedEngines: Set<String> = ["concord"]
    private let lock = NSLock()
    private var process: Process?
    private var runningEngine: String?
    private var lastExitCode: Int32 = 0
    private var logHandle: FileHandle?

    func start(
        engine: String,
        configPath: String,
        workingDirectory: String,
        logPath: String,
        memoryLimitBytes: Int64) throws -> Int32
    {
        let normalizedEngine = engine.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.allowedEngines.contains(normalizedEngine) else {
            throw CoreError.unsupportedEngine(engine)
        }

        let binaryPath = try self.validatedPrivilegedBinaryPath(engine: normalizedEngine)
        let validatedWorkdir = try self.validatedExistingPath(workingDirectory, expectDirectory: true)
        let validatedConfig = try self.validatedExistingPath(configPath, expectDirectory: false)
        let validatedLogPath = try self.validatedLogFilePath(logPath)

        self.stop(graceTimeoutMs: 1500)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.currentDirectoryURL = URL(fileURLWithPath: validatedWorkdir)
        var arguments = ["run", "-d", validatedWorkdir, "-f", validatedConfig]
        if memoryLimitBytes > 0 {
            arguments.append(contentsOf: ["--memory-limit", String(memoryLimitBytes)])
        }
        proc.arguments = arguments

        let outputHandle = try self.openAppendLogHandle(at: validatedLogPath)
        proc.standardOutput = outputHandle
        proc.standardError = outputHandle

        proc.terminationHandler = { [weak self] terminated in
            guard let self else { return }
            self.lock.lock()
            if self.process === terminated {
                self.lastExitCode = terminated.terminationStatus
                self.process = nil
                self.runningEngine = nil
                try? self.logHandle?.close()
                self.logHandle = nil
            }
            self.lock.unlock()
        }

        do {
            try proc.run()
        } catch {
            try? outputHandle.close()
            throw CoreError.launchFailed(error.localizedDescription)
        }

        let pid = proc.processIdentifier
        self.lock.lock()
        self.process = proc
        self.runningEngine = normalizedEngine
        self.lastExitCode = 0
        self.logHandle = outputHandle
        self.lock.unlock()
        return pid
    }

    func stop(graceTimeoutMs: Int) {
        let clampedGraceSeconds = max(0.2, min(10.0, Double(graceTimeoutMs) / 1000.0))

        self.lock.lock()
        let activeProcess = self.process
        self.lock.unlock()

        guard let activeProcess else { return }

        if activeProcess.isRunning {
            activeProcess.terminate()
            let deadline = Date().addingTimeInterval(clampedGraceSeconds)
            while activeProcess.isRunning, Date() < deadline {
                usleep(50_000)
            }
            if activeProcess.isRunning {
                _ = Darwin.kill(activeProcess.processIdentifier, SIGKILL)
                let killDeadline = Date().addingTimeInterval(0.5)
                while activeProcess.isRunning, Date() < killDeadline {
                    usleep(25_000)
                }
            }
        }

        self.lock.lock()
        if self.process === activeProcess {
            self.lastExitCode = activeProcess.terminationStatus
            self.process = nil
            self.runningEngine = nil
            try? self.logHandle?.close()
            self.logHandle = nil
        }
        self.lock.unlock()
    }

    func status() -> (running: Bool, pid: Int32, engine: String?, lastExitCode: Int32) {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let process, process.isRunning {
            return (true, process.processIdentifier, self.runningEngine, 0)
        }
        return (false, 0, self.runningEngine, self.lastExitCode)
    }

    private func validatedPrivilegedBinaryPath(engine: String) throws -> String {
        let rootDir = ProxyHelperConstants.privilegedCoreRootDirectory
        let parentDir = (rootDir as NSString).deletingLastPathComponent
        let binaryPath = (rootDir as NSString).appendingPathComponent(engine)

        try self.verifyRootOwnedNonWritableDirectory(parentDir)
        try self.verifyRootOwnedNonWritableDirectory(rootDir)

        var st = stat()
        guard lstat(binaryPath, &st) == 0 else {
            throw CoreError.insecureBinary("missing binary at \(binaryPath)")
        }
        let fileType = st.st_mode & S_IFMT
        guard fileType == S_IFREG else {
            throw CoreError.insecureBinary("not a regular file: \(binaryPath)")
        }
        guard st.st_uid == 0 else {
            throw CoreError.insecureBinary("must be owned by root: \(binaryPath)")
        }
        guard (st.st_mode & 0o022) == 0 else {
            throw CoreError.insecureBinary("must not be writable by group/others: \(binaryPath)")
        }
        guard (st.st_mode & 0o100) != 0 else {
            throw CoreError.insecureBinary("must be executable by root: \(binaryPath)")
        }
        guard (st.st_mode & 0o4000) == 0 else {
            throw CoreError.insecureBinary("must not have setuid bit: \(binaryPath)")
        }
        return binaryPath
    }

    private func verifyRootOwnedNonWritableDirectory(_ path: String) throws {
        var st = stat()
        guard lstat(path, &st) == 0 else {
            throw CoreError.insecureBinary("missing directory: \(path)")
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else {
            throw CoreError.insecureBinary("not a directory: \(path)")
        }
        guard st.st_uid == 0 else {
            throw CoreError.insecureBinary("directory must be owned by root: \(path)")
        }
        guard (st.st_mode & 0o022) == 0 else {
            throw CoreError.insecureBinary("directory must not be writable by group/others: \(path)")
        }
    }

    private func validatedExistingPath(_ path: String, expectDirectory: Bool) throws -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.split(separator: "/").contains("..") else {
            throw CoreError.invalidPath(path)
        }
        var st = stat()
        guard lstat(trimmed, &st) == 0 else {
            throw CoreError.invalidPath("not found: \(trimmed)")
        }
        let expectedType = expectDirectory ? S_IFDIR : S_IFREG
        guard (st.st_mode & S_IFMT) == expectedType else {
            throw CoreError.invalidPath("unexpected file type: \(trimmed)")
        }
        return trimmed
    }

    private func validatedLogFilePath(_ path: String) throws -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.split(separator: "/").contains("..") else {
            throw CoreError.invalidPath(path)
        }
        let parent = (trimmed as NSString).deletingLastPathComponent
        _ = try self.validatedExistingPath(parent, expectDirectory: true)
        var st = stat()
        if lstat(trimmed, &st) == 0, (st.st_mode & S_IFMT) != S_IFREG {
            throw CoreError.invalidPath("log path is not a regular file: \(trimmed)")
        }
        return trimmed
    }

    private func openAppendLogHandle(at path: String) throws -> FileHandle {
        let fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o644)
        guard fd >= 0 else {
            throw CoreError.launchFailed("unable to open log file \(path) (errno=\(errno))")
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
}

private final class ProxyHelperService: NSObject, ProxyHelperProtocol {
    private let configurator = SystemProxyConfigurator()
    fileprivate let coreController = PrivilegedCoreController()

    func ping(completion: @escaping (Bool, String?) -> Void) {
        completion(true, nil)
    }

    func setSystemProxy(
        host: String,
        httpPort: Int,
        httpsPort: Int,
        socksPort: Int,
        completion: @escaping (Bool, String?) -> Void)
    {
        do {
            try self.configurator.setSystemProxy(
                host: host,
                httpPort: httpPort,
                httpsPort: httpsPort,
                socksPort: socksPort)
            completion(true, nil)
        } catch {
            completion(false, error.localizedDescription)
        }
    }

    func clearSystemProxy(completion: @escaping (Bool, String?) -> Void) {
        do {
            try self.configurator.clearSystemProxy()
            completion(true, nil)
        } catch {
            completion(false, error.localizedDescription)
        }
    }

    func getSystemProxyState(completion: @escaping (Bool, Bool, String?) -> Void) {
        do {
            let enabled = try configurator.isSystemProxyEnabled()
            completion(true, enabled, nil)
        } catch {
            completion(false, false, error.localizedDescription)
        }
    }

    func getSystemProxyActiveTarget(completion: @escaping (Bool, String?, Int, String?) -> Void) {
        do {
            let target = try configurator.systemProxyActiveTarget()
            completion(true, target?.host, target?.port ?? 0, nil)
        } catch {
            completion(false, nil, 0, error.localizedDescription)
        }
    }

    func isSystemProxyConfigured(
        host: String,
        httpPort: Int,
        httpsPort: Int,
        socksPort: Int,
        completion: @escaping (Bool, Bool, String?) -> Void)
    {
        do {
            let configured = try configurator.isSystemProxyConfigured(
                host: host,
                httpPort: httpPort,
                httpsPort: httpsPort,
                socksPort: socksPort)
            completion(true, configured, nil)
        } catch {
            completion(false, false, error.localizedDescription)
        }
    }

    func getSystemProxyExceptions(completion: @escaping (Bool, String?, String?) -> Void) {
        do {
            let exceptions = try self.configurator.systemProxyExceptions()
            completion(true, exceptions.joined(separator: "\n"), nil)
        } catch {
            completion(false, nil, error.localizedDescription)
        }
    }

    func setSystemProxyExceptions(serializedExceptions: String, completion: @escaping (Bool, String?) -> Void) {
        do {
            let exceptions = serializedExceptions.components(separatedBy: .newlines)
            try self.configurator.setSystemProxyExceptions(exceptions)
            completion(true, nil)
        } catch {
            completion(false, error.localizedDescription)
        }
    }

    func startPrivilegedCore(
        engine: String,
        configPath: String,
        workingDirectory: String,
        logPath: String,
        memoryLimitBytes: Int64,
        completion: @escaping (Bool, Int32, String?) -> Void)
    {
        do {
            let pid = try self.coreController.start(
                engine: engine,
                configPath: configPath,
                workingDirectory: workingDirectory,
                logPath: logPath,
                memoryLimitBytes: memoryLimitBytes)
            completion(true, pid, nil)
        } catch {
            completion(false, 0, error.localizedDescription)
        }
    }

    func stopPrivilegedCore(
        graceTimeoutMs: Int,
        completion: @escaping (Bool, String?) -> Void)
    {
        self.coreController.stop(graceTimeoutMs: graceTimeoutMs)
        completion(true, nil)
    }

    func getPrivilegedCoreStatus(
        completion: @escaping (Bool, Bool, Int32, String?, Int32, String?) -> Void)
    {
        let current = self.coreController.status()
        completion(true, current.running, current.pid, current.engine, current.lastExitCode, nil)
    }
}

private final class ProxyHelperListenerDelegate: NSObject, NSXPCListenerDelegate {
    fileprivate let service = ProxyHelperService()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: ProxyHelperProtocol.self)
        newConnection.exportedObject = self.service
        newConnection.resume()
        return true
    }
}

@main
private struct AirvaneProxyHelperMain {
    static func main() {
        let delegate = ProxyHelperListenerDelegate()
        let listener = NSXPCListener(machServiceName: ProxyHelperConstants.machServiceName)
        listener.delegate = delegate
        listener.setConnectionCodeSigningRequirement(self.buildClientRequirement())

        signal(SIGTERM, SIG_IGN)
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global(qos: .userInitiated))
        termSource.setEventHandler {
            delegate.service.coreController.stop(graceTimeoutMs: 1500)
            exit(0)
        }
        termSource.resume()

        listener.resume()
        withExtendedLifetime((delegate, listener, termSource)) {
            dispatchMain()
        }
    }

    private static func buildClientRequirement() -> String {
        let base = ProxyHelperConstants.allowedClientRequirement
        guard let teamID = selfTeamIdentifier(), !teamID.isEmpty else {
            return base
        }
        return "\(base) and certificate leaf[subject.OU] = \"\(teamID)\""
    }

    private static func selfTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess,
              let staticCode
        else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &info) == errSecSuccess,
            let dict = info as? [String: Any]
        else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
