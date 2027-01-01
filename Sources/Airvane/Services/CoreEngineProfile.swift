import Foundation
import ProxyHelperShared

enum CoreEngineKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case mihomo
    case concord

    var id: String {
        self.rawValue
    }

    var displayName: String {
        switch self {
        case .mihomo:
            "Mihomo"
        case .concord:
            "Concord"
        }
    }

    var capabilities: CoreCapabilities {
        switch self {
        case .mihomo:
            CoreCapabilities(
                kind: .mihomo,
                binaryName: "mihomo",
                patchableConfigKeys: [
                    "mode",
                    "allow-lan",
                    "ipv6",
                    "tcp-concurrent",
                    "log-level",
                    "tun",
                    "port",
                    "socks-port",
                    "mixed-port",
                    "redir-port",
                    "tproxy-port",
                ],
                tunPrivilegeModel: .setuidBinary,
                supportsExternalControllerFlag: true,
                supportsCoreUpgrade: true,
                supportsGeoUpgrade: true,
                supportsExternalUIUpgrade: true,
                supportsDebugGC: true,
                supportsAllTunStacksWithoutVersionCheck: false,
                groupDelayTimeoutFloorSeconds: nil)
        case .concord:
            CoreCapabilities(
                kind: .concord,
                binaryName: "concord",
                patchableConfigKeys: [
                    "mode",
                    "allow-lan",
                    "ipv6",
                    "tcp-concurrent",
                    "log-level",
                    "tun",
                    "mixed-port",
                ],
                tunPrivilegeModel: .privilegedHelperDaemon,
                supportsExternalControllerFlag: false,
                supportsCoreUpgrade: false,
                supportsGeoUpgrade: false,
                supportsExternalUIUpgrade: false,
                supportsDebugGC: false,
                supportsAllTunStacksWithoutVersionCheck: true,
                groupDelayTimeoutFloorSeconds: 180)
        }
    }
}

enum CoreTunPrivilegeModel: Sendable, Equatable {
    case setuidBinary
    case privilegedHelperDaemon
}

struct CoreCapabilities: Sendable, Equatable {
    let kind: CoreEngineKind
    let binaryName: String
    let patchableConfigKeys: Set<String>
    let tunPrivilegeModel: CoreTunPrivilegeModel
    let supportsExternalControllerFlag: Bool
    let supportsCoreUpgrade: Bool
    let supportsGeoUpgrade: Bool
    let supportsExternalUIUpgrade: Bool
    let supportsDebugGC: Bool
    let supportsAllTunStacksWithoutVersionCheck: Bool
    let groupDelayTimeoutFloorSeconds: TimeInterval?

    var privilegedBinaryPath: String {
        (ProxyHelperConstants.privilegedCoreRootDirectory as NSString)
            .appendingPathComponent(self.binaryName)
    }

    func supportsPatchingConfigKey(_ key: String) -> Bool {
        self.patchableConfigKeys.contains(key)
    }

    func validateArguments(workingDirectoryPath: String, configPath: String) -> [String] {
        switch self.kind {
        case .mihomo:
            ["-d", workingDirectoryPath, "-f", configPath, "-t"]
        case .concord:
            // Verified against concord v0.1.1+3: `-t` accepts only `-c <file>`, never `-d`/`-f`.
            ["-t", "-c", configPath]
        }
    }

    func launchArguments(
        workingDirectoryPath: String,
        configPath: String,
        controller: String,
        memoryLimitBytes: Int64 = 0) -> [String]
    {
        switch self.kind {
        case .mihomo:
            return ["-d", workingDirectoryPath, "-f", configPath, "-ext-ctl", controller]
        case .concord:
            var args = ["run", "-d", workingDirectoryPath, "-f", configPath]
            if memoryLimitBytes > 0 {
                args.append(contentsOf: ["--memory-limit", String(memoryLimitBytes)])
            }
            return args
        }
    }
}
