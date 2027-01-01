import CryptoKit
import Darwin
import Foundation
import ProxyHelperShared

enum TunPermissionServiceError: LocalizedError {
    case coreBinaryNotFound
    case coreBinaryNotExecutable
    case permissionMissing
    case authorizationCancelled
    case authorizationFailed(String)
    case permissionVerificationFailed

    var errorDescription: String? {
        switch self {
        case .coreBinaryNotFound:
            "mihomo binary not found."
        case .coreBinaryNotExecutable:
            "mihomo binary is not executable."
        case .permissionMissing:
            "mihomo binary does not have required TUN privileges."
        case .authorizationCancelled:
            "Administrator authorization was cancelled."
        case let .authorizationFailed(message):
            "Failed to authorize TUN privileges: \(message)"
        case .permissionVerificationFailed:
            "TUN privileges were not applied successfully."
        }
    }
}

struct TunPermissionService {
    func hasRequiredPermissions(binaryPath: String, engine: CoreEngineKind = .mihomo) -> Bool {
        let normalizedPath = binaryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedPath.isEmpty else { return false }

        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: normalizedPath) else { return false }

        switch engine.capabilities.tunPrivilegeModel {
        case .setuidBinary:
            return self.hasSetuidRootPermissions(at: normalizedPath)
        case .privilegedHelperDaemon:
            let privilegedPath = engine.capabilities.privilegedBinaryPath
            return self.hasLockedPrivilegedBinary(at: privilegedPath)
                && self.filesHaveMatchingSHA256(normalizedPath, privilegedPath)
        }
    }

    func grantPermissions(binaryPath: String, engine: CoreEngineKind = .mihomo) async throws {
        let resolvedBinaryPath = try validateBinaryPath(binaryPath)
        try await Task.detached(priority: .userInitiated) {
            switch engine.capabilities.tunPrivilegeModel {
            case .setuidBinary:
                try self.grantSetuidPermissionsSynchronously(binaryPath: resolvedBinaryPath)
            case .privilegedHelperDaemon:
                try self.installPrivilegedBinarySynchronously(
                    sourceBinaryPath: resolvedBinaryPath,
                    destinationBinaryPath: engine.capabilities.privilegedBinaryPath)
            }
        }.value
    }

    func validateCurrentPermissions(binaryPath: String, engine: CoreEngineKind = .mihomo) throws {
        let resolvedBinaryPath = try validateBinaryPath(binaryPath)
        guard self.hasRequiredPermissions(binaryPath: resolvedBinaryPath, engine: engine) else {
            throw TunPermissionServiceError.permissionMissing
        }
    }

    private func hasSetuidRootPermissions(at path: String) -> Bool {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            let ownerID = (attributes[.ownerAccountID] as? NSNumber)?.intValue
            let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0

            let hasRootOwner = ownerID == 0
            let hasSetuid = (mode & 0o4000) != 0
            let ownerExecutable = (mode & 0o100) != 0
            return hasRootOwner && hasSetuid && ownerExecutable
        } catch {
            return false
        }
    }

    private func hasLockedPrivilegedBinary(at path: String) -> Bool {
        let rootDir = ProxyHelperConstants.privilegedCoreRootDirectory
        let parentDir = (rootDir as NSString).deletingLastPathComponent
        guard self.isRootOwnedNonWritableDirectory(parentDir),
              self.isRootOwnedNonWritableDirectory(rootDir)
        else {
            return false
        }

        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        let isRegular = (st.st_mode & S_IFMT) == S_IFREG
        let isRootOwned = st.st_uid == 0
        let notGroupOrOtherWritable = (st.st_mode & 0o022) == 0
        let rootExecutable = (st.st_mode & 0o100) != 0
        let notSetuid = (st.st_mode & 0o4000) == 0
        return isRegular && isRootOwned && notGroupOrOtherWritable && rootExecutable && notSetuid
    }

    private func isRootOwnedNonWritableDirectory(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR && st.st_uid == 0 && (st.st_mode & 0o022) == 0
    }

    private func filesHaveMatchingSHA256(_ lhsPath: String, _ rhsPath: String) -> Bool {
        guard let lhs = self.sha256Hex(at: lhsPath), let rhs = self.sha256Hex(at: rhsPath) else {
            return false
        }
        return lhs == rhs
    }

    private func sha256Hex(at path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else {
            return nil
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func validateBinaryPath(_ binaryPath: String) throws -> String {
        let resolvedBinaryPath = binaryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedBinaryPath.isEmpty else {
            throw TunPermissionServiceError.coreBinaryNotFound
        }

        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: resolvedBinaryPath) else {
            throw TunPermissionServiceError.coreBinaryNotFound
        }
        guard fileManager.isExecutableFile(atPath: resolvedBinaryPath) else {
            throw TunPermissionServiceError.coreBinaryNotExecutable
        }
        return resolvedBinaryPath
    }

    private func grantSetuidPermissionsSynchronously(binaryPath: String) throws {
        let escapedPath = AdministratorShell.shellQuoted(binaryPath)
        try AdministratorShell.run(
            "/usr/sbin/chown root:admin \(escapedPath) && /bin/chmod u+s \(escapedPath)",
            cancelled: TunPermissionServiceError.authorizationCancelled,
            failed: TunPermissionServiceError.authorizationFailed)

        guard self.hasRequiredPermissions(binaryPath: binaryPath, engine: .mihomo) else {
            throw TunPermissionServiceError.permissionVerificationFailed
        }
    }

    private func installPrivilegedBinarySynchronously(
        sourceBinaryPath: String,
        destinationBinaryPath: String) throws
    {
        let rootDir = ProxyHelperConstants.privilegedCoreRootDirectory
        let parentDir = (rootDir as NSString).deletingLastPathComponent
        let qParent = AdministratorShell.shellQuoted(parentDir)
        let qRoot = AdministratorShell.shellQuoted(rootDir)
        let qSource = AdministratorShell.shellQuoted(sourceBinaryPath)
        let qDest = AdministratorShell.shellQuoted(destinationBinaryPath)
        let qTemp = AdministratorShell.shellQuoted(destinationBinaryPath + ".tmp")

        let command = """
        set -e
        /bin/mkdir -p \(qRoot)
        /usr/sbin/chown root:wheel \(qParent) \(qRoot)
        /bin/chmod 755 \(qParent) \(qRoot)
        /bin/cp -f \(qSource) \(qTemp)
        /usr/sbin/chown root:wheel \(qTemp)
        /bin/chmod 755 \(qTemp)
        /usr/bin/xattr -d com.apple.quarantine \(qTemp) 2>/dev/null || true
        /bin/mv -f \(qTemp) \(qDest)
        """
        try AdministratorShell.run(
            command,
            cancelled: TunPermissionServiceError.authorizationCancelled,
            failed: TunPermissionServiceError.authorizationFailed)

        guard self.hasLockedPrivilegedBinary(at: destinationBinaryPath),
              self.filesHaveMatchingSHA256(sourceBinaryPath, destinationBinaryPath)
        else {
            throw TunPermissionServiceError.permissionVerificationFailed
        }
    }
}
