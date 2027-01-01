import Foundation

public enum ProxyHelperConstants {
    public static let machServiceName = "com.airvane.helper"
    public static let daemonPlistName = "com.airvane.helper.plist"
    public static let helperBundleProgram = "Contents/Library/HelperTools/com.airvane.helper"
    public static let helperBundlePlist = "Contents/Library/LaunchDaemons/com.airvane.helper.plist"
    public static let installedHelperPath = "/Library/PrivilegedHelperTools/com.airvane.helper"
    public static let installedPlistPath = "/Library/LaunchDaemons/com.airvane.helper.plist"
    public static let installedVersionPath = "/Library/PrivilegedHelperTools/com.airvane.helper.version"
    public static let privilegedCoreRootDirectory = "/Library/Application Support/Airvane/core"
    public static let helperVersion = 3
    public static let allowedClientBundleIdentifier = "com.airvane"
    public static let allowedClientRequirement = "identifier \"\(allowedClientBundleIdentifier)\""
}

@objc(ProxyHelperProtocol)
public protocol ProxyHelperProtocol {
    func ping(completion: @escaping (Bool, String?) -> Void)
    func setSystemProxy(
        host: String,
        httpPort: Int,
        httpsPort: Int,
        socksPort: Int,
        completion: @escaping (Bool, String?) -> Void)
    func clearSystemProxy(completion: @escaping (Bool, String?) -> Void)
    func getSystemProxyState(completion: @escaping (Bool, Bool, String?) -> Void)
    func getSystemProxyActiveTarget(completion: @escaping (Bool, String?, Int, String?) -> Void)
    func isSystemProxyConfigured(
        host: String,
        httpPort: Int,
        httpsPort: Int,
        socksPort: Int,
        completion: @escaping (Bool, Bool, String?) -> Void)
    func getSystemProxyExceptions(completion: @escaping (Bool, String?, String?) -> Void)
    func setSystemProxyExceptions(serializedExceptions: String, completion: @escaping (Bool, String?) -> Void)
    func startPrivilegedCore(
        engine: String,
        configPath: String,
        workingDirectory: String,
        logPath: String,
        memoryLimitBytes: Int64,
        completion: @escaping (Bool, Int32, String?) -> Void)
    func stopPrivilegedCore(
        graceTimeoutMs: Int,
        completion: @escaping (Bool, String?) -> Void)
    func getPrivilegedCoreStatus(
        completion: @escaping (Bool, Bool, Int32, String?, Int32, String?) -> Void)
}
