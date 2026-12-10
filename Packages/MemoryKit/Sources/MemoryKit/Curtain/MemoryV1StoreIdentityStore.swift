import Foundation
#if canImport(CoreData)
import CoreData
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Versioned on-disk sidecar recording one opaque store UUID pinned to the underlying
/// CoreData/SwiftData persistent store's `NSStoreUUID`.
/// Never derived from a path or check key; never silently created during observation.
public struct MemoryV1StoreIdentityRecord: Codable, Equatable, Sendable {
    public let version: Int
    public let storeID: UUID
    public let backingStoreUUID: UUID

    public init(storeID: UUID, backingStoreUUID: UUID) {
        version = 1
        self.storeID = storeID
        self.backingStoreUUID = backingStoreUUID
    }
}

/// Manages explicit, versioned, `NSStoreUUID`-pinned store-identity sidecars without mutating
/// SwiftData schemas. Missing metadata remains absent (`nil`) on normal observation; swapping or
/// recreating the underlying store fails closed with `identityMismatch`.
public enum MemoryV1StoreIdentityStore: Sendable {
    public typealias BackingUUIDReader = @Sendable (URL) throws -> UUID

    private static let maximumBytes = 4_096

    /// Derives the adjacent sidecar path for a specific on-disk store file.
    public static func sidecarURL(for storeURL: URL) -> URL {
        storeURL
            .deletingLastPathComponent()
            .appendingPathComponent(storeURL.lastPathComponent + ".identity.json", isDirectory: false)
    }

    /// Reads the physical store's CoreData `NSStoreUUID` using the public
    /// `NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at:)` API.
    /// Fails closed on platforms without CoreData or when `NSStoreUUIDKey` is missing/malformed.
    public static func defaultBackingStoreUUID(for storeURL: URL) throws -> UUID {
        #if canImport(CoreData)
        let metadata: [String: Any]
        do {
            metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
                type: .sqlite,
                at: storeURL
            )
        } catch {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        guard let rawUUID = metadata[NSStoreUUIDKey] as? String,
              let parsed = UUID(uuidString: rawUUID) else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        return parsed
        #else
        throw MemoryV1InstalledFailure.storageUnavailable
        #endif
    }

    /// Reads and verifies an already-provisioned sidecar record against the physical store's
    /// `NSStoreUUID` without creating or modifying any file.
    /// Returns `nil` when the store or sidecar does not yet exist; throws `identityMismatch` if
    /// the underlying SQLite store was swapped or recreated; fails closed on symlinks, unsafe
    /// permissions, unknown versions, or corrupt metadata.
    public static func loadRecord(
        for storeURL: URL,
        backingUUIDReader: BackingUUIDReader = defaultBackingStoreUUID
    ) throws -> MemoryV1StoreIdentityRecord? {
        guard let beforeStore = try regularOwnedStoreStat(at: storeURL) else { return nil }

        let sidecar = sidecarURL(for: storeURL)
        let fd = openNoFollow(sidecar.path, flags: O_RDONLY)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        defer { _ = closeFD(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0 else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        guard (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(),
              (info.st_mode & mode_t(0o077)) == 0,
              info.st_size > 0,
              info.st_size <= maximumBytes else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }

        let data = try readExact(fd: fd, byteCount: Int(info.st_size))
        let record: MemoryV1StoreIdentityRecord
        do {
            record = try JSONDecoder().decode(MemoryV1StoreIdentityRecord.self, from: data)
        } catch {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        guard record.version == 1 else {
            throw MemoryV1InstalledFailure.unsupportedVersion
        }

        let liveBackingUUID = try readStableBackingUUID(
            at: storeURL,
            expectedBefore: beforeStore,
            reader: backingUUIDReader
        )
        guard record.backingStoreUUID == liveBackingUUID else {
            throw MemoryV1InstalledFailure.identityMismatch
        }
        return record
    }

    /// Convenience wrapper returning only the verified opaque `storeID` (or `nil` if unprovisioned).
    public static func load(
        for storeURL: URL,
        backingUUIDReader: BackingUUIDReader = defaultBackingStoreUUID
    ) throws -> UUID? {
        try loadRecord(for: storeURL, backingUUIDReader: backingUUIDReader)?.storeID
    }

    /// Explicitly provisions a new version-1 `NSStoreUUID`-pinned identity sidecar for an existing
    /// on-disk store. Publishes atomically via sibling temp file (`0600`) + `fsync` + `link()` +
    /// directory `fsync` so concurrent readers never see partial writes and an existing sidecar is
    /// never overwritten (`receiptMismatch`).
    @discardableResult
    public static func provision(
        for storeURL: URL,
        storeID: UUID = UUID(),
        backingUUIDReader: BackingUUIDReader = defaultBackingStoreUUID
    ) throws -> MemoryV1StoreIdentityRecord {
        guard let beforeStore = try regularOwnedStoreStat(at: storeURL) else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        let backingUUID = try readStableBackingUUID(
            at: storeURL,
            expectedBefore: beforeStore,
            reader: backingUUIDReader
        )

        let record = MemoryV1StoreIdentityRecord(storeID: storeID, backingStoreUUID: backingUUID)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload: Data
        do {
            payload = try encoder.encode(record)
        } catch {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        guard payload.count > 0, payload.count <= maximumBytes else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }

        let sidecar = sidecarURL(for: storeURL)
        let tempURL = sidecar
            .deletingLastPathComponent()
            .appendingPathComponent(".\(sidecar.lastPathComponent).\(UUID().uuidString).tmp", isDirectory: false)

        let fd = openCreateExclusive(tempURL.path, mode: mode_t(0o600))
        guard fd >= 0 else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }

        var tempStillExists = true
        var fdOpen = true
        defer {
            if fdOpen {
                _ = closeFD(fd)
            }
            if tempStillExists {
                _ = unlink(tempURL.path)
            }
        }

        do {
            try writeAll(fd: fd, data: payload)
            guard fsync(fd) == 0 else {
                throw MemoryV1InstalledFailure.storageUnavailable
            }
            fdOpen = false
            guard closeFD(fd) == 0 else {
                throw MemoryV1InstalledFailure.storageUnavailable
            }
        } catch let failure as MemoryV1InstalledFailure {
            throw failure
        } catch {
            throw MemoryV1InstalledFailure.storageUnavailable
        }

        if link(tempURL.path, sidecar.path) != 0 {
            if errno == EEXIST {
                throw MemoryV1InstalledFailure.receiptMismatch
            }
            throw MemoryV1InstalledFailure.storageUnavailable
        }

        _ = unlink(tempURL.path)
        tempStillExists = false

        let dirFD = openNoFollow(sidecar.deletingLastPathComponent().path, flags: O_RDONLY)
        if dirFD >= 0 {
            _ = fsync(dirFD)
            _ = closeFD(dirFD)
        }
        return record
    }

    // MARK: - POSIX helpers

    private struct StoreStatIdentity {
        let dev: dev_t
        let ino: ino_t
    }

    private static func regularOwnedStoreStat(at url: URL) throws -> StoreStatIdentity? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid() else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        return StoreStatIdentity(dev: info.st_dev, ino: info.st_ino)
    }

    private static func readStableBackingUUID(
        at storeURL: URL,
        expectedBefore: StoreStatIdentity,
        reader: BackingUUIDReader
    ) throws -> UUID {
        let uuid = try reader(storeURL)
        guard let afterStore = try regularOwnedStoreStat(at: storeURL),
              afterStore.dev == expectedBefore.dev,
              afterStore.ino == expectedBefore.ino else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        return uuid
    }

    private static func openNoFollow(_ path: String, flags: Int32) -> Int32 {
        #if canImport(Darwin)
        Darwin.open(path, flags | O_NOFOLLOW)
        #elseif canImport(Glibc)
        Glibc.open(path, flags | O_NOFOLLOW)
        #else
        -1
        #endif
    }

    private static func openCreateExclusive(_ path: String, mode: mode_t) -> Int32 {
        #if canImport(Darwin)
        Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        #elseif canImport(Glibc)
        Glibc.open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        #else
        -1
        #endif
    }

    private static func closeFD(_ fd: Int32) -> Int32 {
        #if canImport(Darwin)
        Darwin.close(fd)
        #elseif canImport(Glibc)
        Glibc.close(fd)
        #else
        0
        #endif
    }

    private static func readExact(fd: Int32, byteCount: Int) throws -> Data {
        var buffer = [UInt8](repeating: 0, count: byteCount)
        var offset = 0
        while offset < byteCount {
            let received = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                #if canImport(Darwin)
                return Darwin.read(fd, base.advanced(by: offset), byteCount - offset)
                #elseif canImport(Glibc)
                return Glibc.read(fd, base.advanced(by: offset), byteCount - offset)
                #else
                return -1
                #endif
            }
            if received > 0 {
                offset += received
            } else if received < 0 && errno == EINTR {
                continue
            } else {
                throw MemoryV1InstalledFailure.storageUnavailable
            }
        }
        return Data(buffer)
    }

    private static func writeAll(fd: Int32, data: Data) throws {
        let bytes = Array(data)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                #if canImport(Darwin)
                return Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
                #elseif canImport(Glibc)
                return Glibc.write(fd, base.advanced(by: offset), bytes.count - offset)
                #else
                return -1
                #endif
            }
            if written > 0 {
                offset += written
            } else if written < 0 && errno == EINTR {
                continue
            } else {
                throw MemoryV1InstalledFailure.storageUnavailable
            }
        }
    }
}
