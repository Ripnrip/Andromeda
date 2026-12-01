import AndromedaDomain
import AndromedaMemory
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Finite, payload-free failures. An ambiguous append poisons this queue instance.
public enum DurableRetryQueueError: Error, Sendable, Equatable {
    case encodingFailed, decodingFailed, unsupportedVersion, unavailable
    case persistenceAmbiguous, capacityExceeded, invalidEntry, staleRevision
    case drainInProgress, snapshotReplacementUnsupported
}

/// Returned only after synchronization, or deduplication against synchronized state.
public enum RetryEnqueueAcknowledgement: Sendable, Equatable {
    case synchronized
    case alreadyPending
}

/// Synchronous I/O seam: the queue owns serialization across append and sync.
/// One queue instance must exclusively own a file; no interprocess locking is implied.
public protocol RetryQueueFileIO: Sendable {
    /// Reads the entire regular-file log or throws before exceeding the byte budget.
    func read(maximumBytes: Int) throws -> Data
    /// Returns only after file/directory synchronization. `unavailable` means no bytes
    /// changed; every potentially partial or lost-sync write must throw ambiguity.
    func appendAndSynchronize(_ data: Data) throws
}

/// Native append-only adapter. Never replaces, truncates, or removes queue bytes.
public struct LocalRetryQueueFileIO: RetryQueueFileIO {
    private let fileURL: URL

    /// Binds an explicitly supplied file, never a default installed store.
    public init(fileURL: URL) { self.fileURL = fileURL }

    /// Reads one byte beyond the budget to detect oversized input without unbounded reads.
    public func read(maximumBytes: Int) throws -> Data {
        let descriptor = open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            if errno == ENOENT {
                let parent = open(fileURL.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard parent >= 0 else { throw DurableRetryQueueError.unavailable }
                _ = close(parent)
                return Data()
            }
            throw DurableRetryQueueError.unavailable
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        guard isRegularFile(descriptor) else { throw DurableRetryQueueError.unavailable }
        do {
            var data = Data()
            while true {
                let chunk = try handle.read(upToCount: min(65_536, maximumBytes + 1 - data.count)) ?? Data()
                if chunk.isEmpty { break }
                data.append(chunk)
                guard data.count <= maximumBytes else { throw DurableRetryQueueError.capacityExceeded }
            }
            return data
        } catch let error as DurableRetryQueueError { throw error }
        catch { throw DurableRetryQueueError.unavailable }
    }

    /// Synchronizes file data and the directory entry before acknowledging. Any failure
    /// after opening is conservatively ambiguous, including a failed close.
    public func appendAndSynchronize(_ data: Data) throws {
        let parent = fileURL.deletingLastPathComponent()
        // The explicit queue parent must already exist. Creating an arbitrary ancestor
        // chain here would require synchronizing every new directory before returning.
        let directory = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard directory >= 0 else { throw DurableRetryQueueError.unavailable }
        let descriptor = openat(directory, fileURL.lastPathComponent,
                                O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK, mode_t(0o600))
        guard descriptor >= 0 else {
            _ = close(directory)
            throw DurableRetryQueueError.unavailable
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard isRegularFile(descriptor) else {
            try? handle.close()
            _ = close(directory)
            throw DurableRetryQueueError.unavailable
        }
        var directoryClosed = false
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
            let synchronized = fsync(directory) == 0
            let closed = close(directory) == 0
            directoryClosed = true
            guard synchronized && closed else { throw DurableRetryQueueError.persistenceAmbiguous }
            try handle.close()
        } catch {
            try? handle.close()
            if !directoryClosed { _ = close(directory) }
            throw DurableRetryQueueError.persistenceAmbiguous
        }
    }

    /// Rejects devices, directories and pipes rather than waiting on unbounded I/O.
    private func isRegularFile(_ descriptor: Int32) -> Bool {
        var attributes = stat()
        return fstat(descriptor, &attributes) == 0 &&
            (attributes.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG)
    }
}

/// Version 2 is an append-only operation log. Legacy v1 lines remain byte-for-byte;
/// a synchronized migration marker precedes their first mutation. Acknowledgements
/// reconcile one identity/revision, never an outdated queue snapshot.
public actor DurableRetryQueue {
    public struct Entry: Codable, Sendable, Equatable {
        public struct Identity: Codable, Sendable, Hashable {
            public let memoryID: MemoryID
            public let sinkID: String
            public let checksum: String
        }
        public let memoryRecord: MemoryRecord
        public let receipt: MemoryWriteReceipt
        public let enqueuedAt: Date
        public let attempts: Int
        public let nextAttemptAt: Date
        public let revision: UInt64
        public let admissionID: UUID
        public var identity: Identity {
            Identity(memoryID: memoryRecord.memoryID, sinkID: receipt.sinkID, checksum: memoryRecord.checksum)
        }

        /// Defaults describe a newly admitted item and historical v1 accounting.
        public init(
            memoryRecord: MemoryRecord, receipt: MemoryWriteReceipt, enqueuedAt: Date,
            attempts: Int = 0, nextAttemptAt: Date? = nil, revision: UInt64 = 0,
            admissionID: UUID = UUID()
        ) {
            self.memoryRecord = memoryRecord
            self.receipt = receipt
            self.enqueuedAt = enqueuedAt
            self.attempts = attempts
            self.nextAttemptAt = nextAttemptAt ?? enqueuedAt
            self.revision = revision
            self.admissionID = admissionID
        }

        private enum CodingKeys: String, CodingKey {
            case memoryRecord, receipt, enqueuedAt, attempts, nextAttemptAt, revision, admissionID
        }

        /// Decodes old accounting without inventing consent or rewriting old bytes.
        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            memoryRecord = try values.decode(MemoryRecord.self, forKey: .memoryRecord)
            receipt = try values.decode(MemoryWriteReceipt.self, forKey: .receipt)
            enqueuedAt = try values.decode(Date.self, forKey: .enqueuedAt)
            attempts = try values.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
            nextAttemptAt = try values.decodeIfPresent(Date.self, forKey: .nextAttemptAt) ?? enqueuedAt
            revision = try values.decodeIfPresent(UInt64.self, forKey: .revision) ?? 0
            admissionID = try values.decodeIfPresent(UUID.self, forKey: .admissionID) ?? memoryRecord.eventID.rawValue
        }
    }

    private enum Operation: String, Codable { case upsert, acknowledge, migrateLegacy }
    private struct Header: Decodable { let version: Int? }
    private struct Frame: Codable {
        let version: Int
        let operation: Operation
        let entry: Entry?
        let identity: Entry.Identity?
        let revision: UInt64?
        var admissionID: UUID? = nil
    }
    private let io: any RetryQueueFileIO
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let maximumBytes: Int
    private let maximumEntries: Int
    private var entries: [Entry.Identity: Entry] = [:]
    private var order: [Entry.Identity] = []
    private var loaded = false
    private var poisoned = false
    private var legacyNeedsMarker = false
    private var byteCount = 0
    private var drainLease: UUID?

    /// Uses bounded defaults; capacity blocks safely rather than compacting or wiping.
    public init(fileURL: URL) {
        self.init(io: LocalRetryQueueFileIO(fileURL: fileURL))
    }

    /// Allows deterministic persistence failures without touching installed queues.
    public init(io: any RetryQueueFileIO, maximumBytes: Int = 16 * 1_024 * 1_024, maximumEntries: Int = 4_096) {
        self.io = io
        self.maximumBytes = min(max(maximumBytes, 1), 64 * 1_024 * 1_024)
        self.maximumEntries = min(max(maximumEntries, 1), 16_384)
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    /// Deduplicates pending (memory, sink, checksum), not delivered history. Checks
    /// cancellation before commit, never after a successfully synchronized append.
    @discardableResult
    public func enqueue(_ entry: Entry) throws -> RetryEnqueueAcknowledgement {
        try Task.checkCancellation()
        try load()
        try validate(entry)
        guard entry.receipt.status == .retryableFailure else { throw DurableRetryQueueError.invalidEntry }
        if entries[entry.identity] != nil {
            try migrateIfNeeded()
            // Reopened legacy/ambiguous-but-complete bytes need a real barrier too.
            try synchronize(Data())
            return .alreadyPending
        }
        guard entries.count < maximumEntries else { throw DurableRetryQueueError.capacityExceeded }
        try migrateIfNeeded()
        let admitted = Entry(memoryRecord: entry.memoryRecord, receipt: entry.receipt, enqueuedAt: entry.enqueuedAt)
        try persist(Frame(version: 2, operation: .upsert, entry: admitted, identity: nil, revision: nil))
        entries[admitted.identity] = admitted
        order.append(admitted.identity)
        return .synchronized
    }

    /// A poisoned instance cannot acknowledge cached state as if disk were known.
    public func pendingEntries() throws -> [Entry] {
        try load()
        return order.compactMap { entries[$0] }
    }

    /// Excludes overlapping drains, including runtimes sharing this queue actor.
    public func beginDrain() throws -> UUID {
        try Task.checkCancellation()
        try load()
        guard drainLease == nil else { throw DurableRetryQueueError.drainInProgress }
        let token = UUID()
        drainLease = token
        return token
    }

    /// Releases only the matching lease after all owned child work has terminated.
    public func endDrain(_ token: UUID) {
        if drainLease == token { drainLease = nil }
    }

    /// Reserves an attempt durably before invoking the sink. A crash consumes an
    /// attempt but retains the item instead of allowing unlimited redelivery.
    public func reserveAttempt(_ entry: Entry, nextAttemptAt: Date) throws -> Entry {
        try Task.checkCancellation()
        try requireCurrent(entry)
        guard entry.attempts < 1_000, entry.revision < UInt64.max else {
            throw DurableRetryQueueError.capacityExceeded
        }
        let updated = Entry(
            memoryRecord: entry.memoryRecord, receipt: entry.receipt, enqueuedAt: entry.enqueuedAt,
            attempts: entry.attempts + 1,
            nextAttemptAt: Date(timeIntervalSince1970: nextAttemptAt.timeIntervalSince1970.rounded(.up)),
            revision: entry.revision + 1,
            admissionID: entry.admissionID
        )
        try save(updated)
        return updated
    }

    /// Retains the actual returned receipt without losing attempt/backoff accounting.
    public func retain(_ entry: Entry, receipt: MemoryWriteReceipt) throws {
        try Task.checkCancellation()
        try requireCurrent(entry)
        guard receipt.memoryID == entry.memoryRecord.memoryID,
              receipt.sinkID == entry.receipt.sinkID, receipt.checksum == entry.memoryRecord.checksum,
              entry.revision < UInt64.max else { throw DurableRetryQueueError.invalidEntry }
        try save(Entry(
            memoryRecord: entry.memoryRecord, receipt: receipt, enqueuedAt: entry.enqueuedAt,
            attempts: entry.attempts, nextAttemptAt: entry.nextAttemptAt, revision: entry.revision + 1,
            admissionID: entry.admissionID
        ))
    }

    /// Acknowledges exactly one committed revision; concurrent unrelated enqueues survive.
    public func acknowledge(_ entry: Entry) throws {
        try Task.checkCancellation()
        try requireCurrent(entry)
        try migrateIfNeeded()
        try persist(Frame(version: 2, operation: .acknowledge, entry: nil, identity: entry.identity,
                          revision: entry.revision, admissionID: entry.admissionID))
        entries.removeValue(forKey: entry.identity)
        order.removeAll { $0 == entry.identity }
    }

    /// Legacy snapshot mutation fails closed, rather than silently overwriting new work.
    @available(*, deprecated, message: "Use identity/revision acknowledgement.")
    public func replace(with entries: [Entry]) throws {
        throw DurableRetryQueueError.snapshotReplacementUnsupported
    }

    /// Validates receipt binding and finite persisted fields at the trust boundary.
    private func validate(_ entry: Entry) throws {
        guard entry.receipt.memoryID == entry.memoryRecord.memoryID,
              entry.receipt.checksum == entry.memoryRecord.checksum,
              !entry.receipt.sinkID.isEmpty, entry.receipt.sinkID.utf8.count <= 256,
              entry.attempts >= 0, entry.attempts <= 1_000,
              entry.enqueuedAt.timeIntervalSince1970.isFinite,
              entry.nextAttemptAt.timeIntervalSince1970.isFinite else {
            throw DurableRetryQueueError.invalidEntry
        }
        let record = entry.memoryRecord
        guard record.tags.count <= 256, record.metadata.count <= 256,
              record.relatedContext.count <= 256 else { throw DurableRetryQueueError.capacityExceeded }
        var remaining = 192 * 1_024
        let strings = [record.content, record.summary, record.checksum, record.source.actor,
                       record.source.label, record.source.subsystem, entry.receipt.schemaVersion]
        for value in strings + record.tags {
            try consume(value, remaining: &remaining)
        }
        for (key, value) in record.metadata {
            try consume(key, remaining: &remaining)
            try consume(value, remaining: &remaining)
        }
        for (key, values) in record.relatedContext {
            guard values.count <= 256 else { throw DurableRetryQueueError.capacityExceeded }
            try consume(key, remaining: &remaining)
            for value in values { try consume(value, remaining: &remaining) }
        }
    }

    /// Bounds total retained string bytes before asking JSONEncoder to allocate a frame.
    private func consume(_ value: String, remaining: inout Int) throws {
        let count = value.utf8.count
        guard count <= remaining else { throw DurableRetryQueueError.capacityExceeded }
        remaining -= count
    }

    /// Applies the next revision only after synchronization succeeds.
    private func save(_ entry: Entry) throws {
        try validate(entry)
        try migrateIfNeeded()
        try persist(Frame(version: 2, operation: .upsert, entry: entry, identity: nil, revision: nil))
        entries[entry.identity] = entry
    }

    /// Rejects a stale drain result instead of applying it to a newer revision.
    private func requireCurrent(_ entry: Entry) throws {
        try load()
        guard entries[entry.identity]?.revision == entry.revision,
              entries[entry.identity]?.admissionID == entry.admissionID else {
            throw DurableRetryQueueError.staleRevision
        }
    }

    /// Records explicit migration, retaining every historical v1 line.
    private func migrateIfNeeded() throws {
        if legacyNeedsMarker {
            try persist(Frame(version: 2, operation: .migrateLegacy, entry: nil, identity: nil, revision: nil))
            legacyNeedsMarker = false
        }
    }

    /// Appends one bounded frame. Unknown persistence poisons the instance; a separate
    /// reopen must validate the entire unchanged log. There is no automatic repair.
    private func persist(_ frame: Frame) throws {
        guard !poisoned else { throw DurableRetryQueueError.persistenceAmbiguous }
        let data: Data
        do {
            var encoded = try encoder.encode(frame)
            encoded.append(0x0A)
            data = encoded
        } catch { throw DurableRetryQueueError.encodingFailed }
        guard data.count <= 256 * 1_024, data.count <= maximumBytes - byteCount else {
            throw DurableRetryQueueError.capacityExceeded
        }
        try synchronize(data)
        byteCount += data.count
    }

    /// Performs the explicit persistence barrier; ambiguous failures poison cached state.
    private func synchronize(_ data: Data) throws {
        do { try io.appendAndSynchronize(data) }
        catch let error as DurableRetryQueueError where error == .unavailable { throw error }
        catch {
            poisoned = true
            throw DurableRetryQueueError.persistenceAmbiguous
        }
    }

    /// Loads v1/v2 without skipping malformed/torn tails or unknown versions. Duplicate
    /// legacy pending identities collapse conservatively, with their bytes still retained.
    private func load() throws {
        guard !poisoned else { throw DurableRetryQueueError.persistenceAmbiguous }
        guard !loaded else { return }
        let data: Data
        do { data = try io.read(maximumBytes: maximumBytes) }
        catch let error as DurableRetryQueueError { throw error }
        catch { throw DurableRetryQueueError.unavailable }
        guard data.count <= maximumBytes else { throw DurableRetryQueueError.capacityExceeded }
        guard data.isEmpty || data.last == 0x0A else { throw DurableRetryQueueError.decodingFailed }
        var state: [Entry.Identity: Entry] = [:]
        var identities: [Entry.Identity] = []
        var sawLegacy = false
        var sawV2 = false
        do {
            for bytes in data.split(separator: 0x0A, omittingEmptySubsequences: false).dropLast() {
                guard !bytes.isEmpty, bytes.count <= 256 * 1_024 else { throw DurableRetryQueueError.decodingFailed }
                let line = Data(bytes)
                let header = try decoder.decode(Header.self, from: line)
                if let version = header.version {
                    guard version == 2 else { throw DurableRetryQueueError.unsupportedVersion }
                    sawV2 = true
                    let frame = try decoder.decode(Frame.self, from: line)
                    switch frame.operation {
                    case .migrateLegacy:
                        guard frame.entry == nil, frame.identity == nil, frame.revision == nil,
                              frame.admissionID == nil else {
                            throw DurableRetryQueueError.decodingFailed
                        }
                    case .upsert:
                        guard let entry = frame.entry, frame.identity == nil, frame.revision == nil else {
                            throw DurableRetryQueueError.decodingFailed
                        }
                        try validate(entry)
                        if let previous = state[entry.identity] {
                            guard previous.revision < entry.revision,
                                  previous.admissionID == entry.admissionID else {
                                throw DurableRetryQueueError.decodingFailed
                            }
                        } else { identities.append(entry.identity) }
                        state[entry.identity] = entry
                    case .acknowledge:
                        guard let identity = frame.identity, let revision = frame.revision,
                              frame.entry == nil, state[identity]?.revision == revision,
                              state[identity]?.admissionID == frame.admissionID else {
                            throw DurableRetryQueueError.decodingFailed
                        }
                        state.removeValue(forKey: identity)
                        identities.removeAll { $0 == identity }
                    }
                } else {
                    guard !sawV2 else { throw DurableRetryQueueError.decodingFailed }
                    sawLegacy = true
                    let entry = try decoder.decode(Entry.self, from: line)
                    try validate(entry)
                    if state[entry.identity] == nil {
                        identities.append(entry.identity)
                        state[entry.identity] = entry
                    }
                }
                guard state.count <= maximumEntries else { throw DurableRetryQueueError.capacityExceeded }
            }
        } catch let error as DurableRetryQueueError { throw error }
        catch { throw DurableRetryQueueError.decodingFailed }
        entries = state
        order = identities
        byteCount = data.count
        legacyNeedsMarker = sawLegacy && !sawV2
        loaded = true
    }
}
