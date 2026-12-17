import CryptoKit
import Foundation
#if os(macOS)
import Darwin
import Security
#endif

/// Attests the running macOS application bundle and its sealed build revision without reading Git.
/// Local executable replacement races fail closed by verifying Security static/dynamic validity
/// and `(st_dev, st_ino, st_size)` continuity both before and after streaming the digest.
public enum MemoryV1BuildAttestation: Sendable {
    /// Info.plist key sealed into the `.app` bundle signature by `AppBundleInstaller`.
    public static let revisionInfoKey = "AndromedaBuildRevision"
    private static let maximumExecutableBytes: Int64 = 256 * 1024 * 1024

    /// Verifies the currently running process via `SecCodeCopySelf` and extracts its sealed
    /// build revision and verified main-executable SHA-256 digest.
    public static func currentRunningBuild(expectedBundleIdentifier: String? = nil) throws -> MemoryV1RunningBuild {
        #if os(macOS)
        var dynamicCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &dynamicCode) == errSecSuccess, let dynamicCode else {
            throw MemoryV1InstalledFailure.notReady
        }
        guard SecCodeCheckValidity(dynamicCode, SecCSFlags(), nil) == errSecSuccess else {
            throw MemoryV1InstalledFailure.notReady
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(dynamicCode, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else {
            throw MemoryV1InstalledFailure.notReady
        }
        let attested = try verifyStaticCode(staticCode, expectedBundleIdentifier: expectedBundleIdentifier)
        // Re-check dynamic validity after hashing so a concurrent replacement fails closed.
        guard SecCodeCheckValidity(dynamicCode, SecCSFlags(), nil) == errSecSuccess else {
            throw MemoryV1InstalledFailure.notReady
        }
        return attested
        #else
        throw MemoryV1InstalledFailure.notReady
        #endif
    }

    /// Verifies an installed signed `.app` bundle on disk using Security strict validation.
    /// Useful for independent tooling and focused unit tests over signed bundle fixtures.
    public static func verifyBundle(at bundleURL: URL, expectedBundleIdentifier: String? = nil) throws -> MemoryV1RunningBuild {
        #if os(macOS)
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundleURL as CFURL, SecCSFlags(), &staticCode) == errSecSuccess,
              let staticCode else {
            throw MemoryV1InstalledFailure.notReady
        }
        return try verifyStaticCode(staticCode, expectedBundleIdentifier: expectedBundleIdentifier)
        #else
        throw MemoryV1InstalledFailure.notReady
        #endif
    }

    #if os(macOS)
    private static func verifyStaticCode(
        _ staticCode: SecStaticCode,
        expectedBundleIdentifier: String?
    ) throws -> MemoryV1RunningBuild {
        let strictFlags = SecCSFlags(rawValue: UInt32(kSecCSStrictValidate) | UInt32(kSecCSCheckNestedCode))
        guard SecStaticCodeCheckValidity(staticCode, strictFlags, nil) == errSecSuccess else {
            throw MemoryV1InstalledFailure.notReady
        }

        var cfInfo: CFDictionary?
        let infoFlags = SecCSFlags(rawValue: UInt32(kSecCSSigningInformation))
        guard SecCodeCopySigningInformation(staticCode, infoFlags, &cfInfo) == errSecSuccess,
              let info = cfInfo as? [String: Any] else {
            throw MemoryV1InstalledFailure.notReady
        }

        if let expectedBundleIdentifier {
            guard let signingIdentifier = info[kSecCodeInfoIdentifier as String] as? String,
                  signingIdentifier == expectedBundleIdentifier else {
                throw MemoryV1InstalledFailure.notReady
            }
        }

        guard let plist = info[kSecCodeInfoPList as String] as? [String: Any],
              let revision = plist[revisionInfoKey] as? String else {
            throw MemoryV1InstalledFailure.notReady
        }
        if let expectedBundleIdentifier {
            guard let plistIdentifier = plist["CFBundleIdentifier"] as? String,
                  plistIdentifier == expectedBundleIdentifier else {
                throw MemoryV1InstalledFailure.notReady
            }
        }

        guard let executableURL = info[kSecCodeInfoMainExecutable as String] as? URL else {
            throw MemoryV1InstalledFailure.notReady
        }

        let digestHex = try hashVerifiedExecutable(at: executableURL)

        // Re-verify the sealed bundle after hashing to close any local replacement race.
        guard SecStaticCodeCheckValidity(staticCode, strictFlags, nil) == errSecSuccess else {
            throw MemoryV1InstalledFailure.notReady
        }

        do {
            return try MemoryV1RunningBuild(binarySHA256: digestHex, revision: revision)
        } catch {
            throw MemoryV1InstalledFailure.notReady
        }
    }

    private static func hashVerifiedExecutable(at url: URL) throws -> String {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else {
            throw MemoryV1InstalledFailure.notReady
        }
        defer { _ = Darwin.close(fd) }

        var beforeStat = stat()
        guard Darwin.fstat(fd, &beforeStat) == 0,
              (beforeStat.st_mode & S_IFMT) == S_IFREG,
              beforeStat.st_size >= 4,
              beforeStat.st_size <= maximumExecutableBytes else {
            throw MemoryV1InstalledFailure.notReady
        }

        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var totalRead: Int64 = 0
        while true {
            let amount = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }
            if amount > 0 {
                totalRead += Int64(amount)
                guard totalRead <= beforeStat.st_size else {
                    throw MemoryV1InstalledFailure.notReady
                }
                buffer.withUnsafeBytes { raw in
                    if let base = raw.baseAddress {
                        hasher.update(bufferPointer: UnsafeRawBufferPointer(start: base, count: amount))
                    }
                }
            } else if amount == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                throw MemoryV1InstalledFailure.notReady
            }
        }
        guard totalRead == beforeStat.st_size else {
            throw MemoryV1InstalledFailure.notReady
        }

        var afterFDStat = stat()
        var afterPathStat = stat()
        guard Darwin.fstat(fd, &afterFDStat) == 0,
              Darwin.lstat(url.path, &afterPathStat) == 0,
              beforeStat.st_dev == afterFDStat.st_dev,
              beforeStat.st_ino == afterFDStat.st_ino,
              beforeStat.st_size == afterFDStat.st_size,
              beforeStat.st_dev == afterPathStat.st_dev,
              beforeStat.st_ino == afterPathStat.st_ino,
              beforeStat.st_size == afterPathStat.st_size else {
            throw MemoryV1InstalledFailure.notReady
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
    #endif
}
