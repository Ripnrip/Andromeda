import AndromedaDomain
import Foundation

/// Closed corruption categories; decoded keys, event IDs and parser diagnostics never escape.
public enum JournalCorruption: String, Sendable, Equatable {
    case invalidUTF8
    case unterminatedRecord
    case malformedRecord
    case sequenceMismatch
    case duplicateIdempotencyKey
}

/// Which fixed admission bound was reached. No bound authorizes retention or truncation.
public enum JournalResource: String, Sendable, Equatable {
    case fileBytes
    case recordBytes
    case recordCount
}

/// Finite journal failures. Cancellation is separately propagated as CancellationError.
public enum JournalFailure: Error, Sendable, Equatable, CustomStringConvertible, LocalizedError {
    case io(JournalIOOperation)
    case ambiguousAppend(JournalAppendStage)
    case blockedByAmbiguousAppend(JournalAppendStage)
    case corrupted(JournalCorruption)
    case resourceLimit(JournalResource)
    case encodingFailed
    case unsupportedSchemaVersion

    /// Supplies fixed client-safe descriptions; associated values are closed categories only.
    public var description: String {
        switch self {
        case .io: "Journal storage is unavailable."
        case .ambiguousAppend: "Journal append outcome is ambiguous; recovery is required."
        case .blockedByAmbiguousAppend: "Journal acknowledgements are blocked pending recovery."
        case .corrupted: "Journal validation failed; canonical bytes were preserved."
        case .resourceLimit: "Journal resource limit reached; canonical bytes were preserved."
        case .encodingFailed: "Journal record encoding failed."
        case .unsupportedSchemaVersion: "Journal schema version is unsupported."
        }
    }

    /// Keeps Foundation error presentation inside the same finite diagnostic vocabulary.
    public var errorDescription: String? { description }
}

/// Observable health without exposing canonical content or operation identities.
public enum JournalState: Sendable, Equatable {
    case ready
    case ambiguousAppend(JournalAppendStage)
}

/// Recovery refuses unexpected changes rather than deciding which canonical bytes to discard.
public enum JournalRecoveryBlock: String, Sendable, Equatable {
    case canonicalPrefixChanged
    case partialOrUnexpectedTail
}

/// A recovery observation is not an append receipt and never claims cross-process exactly-once.
public enum JournalRecoveryOutcome: Sendable, Equatable {
    case notRequired
    case recoveredAppend
    case confirmedNoAppend
    case blocked(JournalRecoveryBlock)
}

/// Bounded JSONL authority under exclusive single-owner file access. Append success includes a
/// synchronization barrier. Ambiguous I/O blocks both append and replay until explicit recovery.
public actor JSONLineEventJournal: EventJournal {
    private struct PendingAppend: Sendable {
        let record: PersistedEvent
        let encoded: Data
    }

    private enum AppendState: Sendable {
        case ready
        case ambiguous(JournalAppendStage, PendingAppend)
    }

    private let fileURL: URL
    private let supportedSchemaVersions: Set<EventSchemaVersion>
    private let fileIO: any JournalFileIO
    private let encoder: JSONEncoder
    private var records: [PersistedEvent]
    private var recordsByKey: [IdempotencyKey: PersistedEvent]
    private var canonicalBytes: Data
    private var state: AppendState = .ready

    /// Loads and validates the entire bounded canonical file without repair. Synchronizing the
    /// loaded bytes prevents reopening a complete but previously unsynchronized line from being
    /// treated as a durability acknowledgement without a fresh barrier.
    public init(
        fileURL: URL,
        supportedSchemaVersions: Set<EventSchemaVersion> = [.current],
        fileIO: any JournalFileIO = FoundationJournalFileIO()
    ) throws(JournalFailure) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            try fileIO.prepare(at: fileURL)
        } catch {
            throw Self.failure(for: error)
        }
        let bytes = try Self.read(fileIO: fileIO, at: fileURL)
        let loaded = try Self.load(bytes, supportedSchemaVersions: supportedSchemaVersions)
        do {
            try fileIO.synchronize(at: fileURL)
        } catch {
            throw Self.failure(for: error)
        }
        self.fileURL = fileURL
        self.supportedSchemaVersions = supportedSchemaVersions
        self.fileIO = fileIO
        self.encoder = encoder
        self.records = loaded.records
        self.recordsByKey = loaded.recordsByKey
        self.canonicalBytes = bytes
    }

    /// Returns a bounded-cardinality status even while acknowledgements are blocked.
    public func health() -> JournalState {
        switch state {
        case .ready: .ready
        case .ambiguous(let stage, _): .ambiguousAppend(stage)
        }
    }

    /// Admits one synchronized record without suspension between I/O and index publication.
    /// Cancellation before I/O has no effects; cancellation after successful I/O cannot negate
    /// the accepted commit. Even a duplicate-key acknowledgement is refused while ambiguous.
    public func append(
        _ envelope: EventEnvelope<CanonicalEventPayload>,
        idempotencyKey: IdempotencyKey
    ) async throws -> JournalAppendReceipt {
        try Task.checkCancellation()
        try requireReady()
        try Self.validate(envelope.schemaVersion, supportedSchemaVersions: supportedSchemaVersions)
        if let existing = recordsByKey[idempotencyKey] {
            // The receipt names only the canonical winner, never the new candidate. The runtime's
            // existing non-inserted path reloads and validates the full normalized intent.
            return JournalAppendReceipt(
                eventID: existing.envelope.id,
                sequenceNumber: existing.sequenceNumber,
                idempotencyKey: idempotencyKey,
                inserted: false
            )
        }
        guard records.count < JournalResourceLimits.maximumRecordCount else {
            throw JournalFailure.resourceLimit(.recordCount)
        }
        let record = PersistedEvent(
            sequenceNumber: Int64(records.count + 1), idempotencyKey: idempotencyKey, envelope: envelope
        )
        try Self.validateEncodingBudget(record)
        let encoded: Data
        do {
            encoded = try encoder.encode(record)
        } catch {
            throw JournalFailure.encodingFailed
        }
        guard encoded.count <= JournalResourceLimits.maximumRecordBytes else {
            throw JournalFailure.resourceLimit(.recordBytes)
        }
        guard encoded.count + 1 <= JournalResourceLimits.maximumFileBytes - canonicalBytes.count else {
            throw JournalFailure.resourceLimit(.fileBytes)
        }
        try Task.checkCancellation()
        do {
            try fileIO.appendLine(encoded, at: fileURL)
        } catch {
            switch error {
            case .ambiguousAppend(let stage):
                state = .ambiguous(stage, PendingAppend(record: record, encoded: encoded))
            case .unavailable, .readLimitExceeded:
                break
            }
            throw Self.failure(for: error)
        }
        records.append(record)
        recordsByKey[idempotencyKey] = record
        canonicalBytes.append(encoded)
        canonicalBytes.append(0x0A)
        return JournalAppendReceipt(
            eventID: envelope.id, sequenceNumber: record.sequenceNumber,
            idempotencyKey: idempotencyKey, inserted: true
        )
    }

    /// Replays the validated owner-local cache, never an implicit disk reconciliation. A poisoned
    /// cache cannot support runtime recovery lookups, so every replay is blocked while ambiguous.
    public func replay(after sequenceNumber: Int64? = nil) async throws -> [PersistedEvent] {
        try Task.checkCancellation()
        try requireReady()
        guard let sequenceNumber else { return records }
        return records.filter { $0.sequenceNumber > sequenceNumber }
    }

    /// Makes at most one bounded read and one synchronization attempt, never writes or repairs.
    /// Recovery admits only the exact prior byte prefix plus either no bytes or the complete
    /// pending JSON+LF. Any partial/unexpected suffix remains blocked for separately authorized
    /// operator investigation. Failures/cancellation retain the original ambiguous state.
    public func recoverAmbiguousAppend() async throws -> JournalRecoveryOutcome {
        try Task.checkCancellation()
        guard case .ambiguous(_, let pending) = state else { return .notRequired }
        let bytes = try Self.read(fileIO: fileIO, at: fileURL)
        guard bytes.count >= canonicalBytes.count, bytes.starts(with: canonicalBytes) else {
            return .blocked(.canonicalPrefixChanged)
        }
        let tail = bytes.dropFirst(canonicalBytes.count)
        var expectedTail = pending.encoded
        expectedTail.append(0x0A)
        let appendPresent: Bool
        if tail.isEmpty {
            appendPresent = false
        } else if tail.elementsEqual(expectedTail) {
            appendPresent = true
        } else {
            return .blocked(.partialOrUnexpectedTail)
        }
        let loaded = try Self.load(bytes, supportedSchemaVersions: supportedSchemaVersions)
        let expectedRecords = appendPresent ? records + [pending.record] : records
        guard loaded.records == expectedRecords else { return .blocked(.partialOrUnexpectedTail) }
        try Task.checkCancellation()
        do {
            try fileIO.synchronize(at: fileURL)
        } catch {
            throw Self.failure(for: error)
        }
        // Publish all three canonical views together only after the fresh barrier succeeded.
        records = loaded.records
        recordsByKey = loaded.recordsByKey
        canonicalBytes = bytes
        state = .ready
        return appendPresent ? .recoveredAppend : .confirmedNoAppend
    }

    /// Rejects stale-cache receipts before duplicate lookup, encoding or any file operation.
    private func requireReady() throws(JournalFailure) {
        if case .ambiguous(let stage, _) = state { throw .blockedByAmbiguousAppend(stage) }
    }

    /// Enforces the read budget independently of the injected adapter's implementation.
    private static func read(fileIO: any JournalFileIO, at fileURL: URL) throws(JournalFailure) -> Data {
        let bytes: Data
        do {
            bytes = try fileIO.read(at: fileURL, maximumBytes: JournalResourceLimits.maximumFileBytes)
        } catch {
            throw failure(for: error)
        }
        guard bytes.count <= JournalResourceLimits.maximumFileBytes else { throw .resourceLimit(.fileBytes) }
        return bytes
    }

    /// Validates framing, schemas, contiguous sequence and unique keys before publishing indices.
    /// Legacy blank lines and CRLF remain readable; an unterminated tail is never acknowledged.
    private static func load(
        _ bytes: Data, supportedSchemaVersions: Set<EventSchemaVersion>
    ) throws(JournalFailure) -> (records: [PersistedEvent], recordsByKey: [IdempotencyKey: PersistedEvent]) {
        guard !bytes.isEmpty else { return ([], [:]) }
        guard bytes.last == 0x0A else { throw .corrupted(.unterminatedRecord) }
        guard let text = String(data: bytes, encoding: .utf8) else { throw .corrupted(.invalidUTF8) }
        let decoder = JSONDecoder()
        var records: [PersistedEvent] = []
        var recordsByKey: [IdempotencyKey: PersistedEvent] = [:]
        for framedLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = framedLine.last == "\r" ? framedLine.dropLast() : framedLine[...]
            if line.isEmpty { continue }
            guard line.utf8.count <= JournalResourceLimits.maximumRecordBytes else {
                throw .resourceLimit(.recordBytes)
            }
            guard records.count < JournalResourceLimits.maximumRecordCount else { throw .resourceLimit(.recordCount) }
            let record: PersistedEvent
            do {
                record = try decoder.decode(PersistedEvent.self, from: Data(line.utf8))
            } catch {
                throw .corrupted(.malformedRecord)
            }
            try validate(record.envelope.schemaVersion, supportedSchemaVersions: supportedSchemaVersions)
            guard record.sequenceNumber == Int64(records.count + 1) else { throw .corrupted(.sequenceMismatch) }
            guard recordsByKey[record.idempotencyKey] == nil else { throw .corrupted(.duplicateIdempotencyKey) }
            records.append(record)
            recordsByKey[record.idempotencyKey] = record
        }
        return (records, recordsByKey)
    }

    /// Rejects unsupported schemas without reflecting caller-controlled version values.
    private static func validate(
        _ version: EventSchemaVersion, supportedSchemaVersions: Set<EventSchemaVersion>
    ) throws(JournalFailure) {
        guard supportedSchemaVersions.contains(version) else { throw .unsupportedSchemaVersion }
    }

    /// Bounds pre-encoding work as well as encoded bytes. Every variable string/collection entry
    /// consumes UTF-8 bytes plus a structural charge, so huge strings or arrays of empty values
    /// cannot cause an unbounded intermediate JSON allocation. JSON escaping may expand these
    /// admitted bytes (at most sixfold); the exact encoded record still has its separate 1 MiB cap.
    private static func validateEncodingBudget(_ record: PersistedEvent) throws(JournalFailure) {
        var budget = EncodingBudget()
        try budget.consume(record.idempotencyKey.rawValue)
        try budget.consume(record.envelope.source.subsystem)
        try budget.consume(record.envelope.source.actor)
        switch record.envelope.payload {
        case .sessionStarted(let payload): try budget.consume(payload.summary)
        case .memoryNoted(let payload): try budget.consume(payload.summary)
        case .checkpointCaptured(let payload): try budget.consume(payload.summary)
        case .runtimeHeartbeat(let payload): try budget.consume(payload.detail)
        case .memoryRemembered(let payload):
            try budget.consume(payload.sourceSubsystem)
            try budget.consume(payload.sourceActor)
            try budget.consume(payload.sourceLabel)
            try budget.consume(payload.kind)
            try budget.consume(payload.privacyLevel)
            try budget.consume(payload.summary)
            try budget.consume(payload.content)
            try budget.consume(payload.checksum)
            for tag in payload.tags { try budget.consume(tag) }
            for (key, value) in payload.metadata {
                try budget.consume(key)
                try budget.consume(value)
            }
            for (key, values) in payload.relatedContext {
                try budget.consume(key)
                for value in values { try budget.consume(value) }
            }
        }
    }

    /// Fixed-shape numeric/UUID fields need no traversal; variable strings charge at least 16
    /// units each. Reserving 4 KiB bounds the fixed envelope/schema overhead conservatively.
    private struct EncodingBudget {
        private var remaining = JournalResourceLimits.maximumRecordBytes - 4 * 1_024

        /// Stops scanning after the remaining budget rather than counting an unbounded string.
        mutating func consume(_ string: String) throws(JournalFailure) {
            guard remaining >= 16 else { throw .resourceLimit(.recordBytes) }
            let count = string.utf8.prefix(remaining - 16 + 1).count
            guard count <= remaining - 16 else { throw .resourceLimit(.recordBytes) }
            remaining -= count + 16
        }
    }

    /// Maps every adapter outcome into a closed public diagnostic without an error-string bridge.
    private static func failure(for error: JournalFileIOFailure) -> JournalFailure {
        switch error {
        case .unavailable(let operation): .io(operation)
        case .ambiguousAppend(let stage): .ambiguousAppend(stage)
        case .readLimitExceeded: .resourceLimit(.fileBytes)
        }
    }
}
