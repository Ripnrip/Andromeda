/**
 * 🎭 The CloudKitSyncEngine - The Cosmic Memory Mirror
 *
 * "One-way lanterns from the local hot store into Apple's private vault.
 * Wi-Fi, charge, and battery gates hush the ritual when the flesh is tired;
 * private and internal thoughts never leave the sanctum."
 *
 * - The Spellbinding Museum Director of Celestial Sync
 */

import Foundation
import SwiftData
import CloudKit
import OSLog

// 🛡️ The local error taxonomy for our sync rituals
public enum SyncError: Error, Sendable, LocalizedError, Equatable {
    case syncDisabled
    /// No sync transport is wired into this build; nothing was sent or received.
    case syncNotAvailable
    case networkDisconnected
    case wifiRequired
    case chargingRequired
    case batteryTooLow(currentLevel: Float)
    case cloudKitError(String)
    case serializationError(String)
    case retryLimitExceeded
    case missingContentHash
    case sealVerificationFailed(String)
    case remoteMetadataRequiresRemediation
    case exportPolicyBlocked
    case exportLimitExceeded
    case invalidConfiguration

    public var isPrerequisiteFailure: Bool {
        switch self {
        case .syncDisabled, .syncNotAvailable, .networkDisconnected, .wifiRequired, .chargingRequired, .batteryTooLow:
            return true
        default:
            return false
        }
    }

    /// 🌐 Network / CloudKit transport storms — fail-open rather than poison the hot store.
    public var isNetworkFailure: Bool {
        switch self {
        case .cloudKitError, .retryLimitExceeded:
            return true
        default:
            return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .syncDisabled:
            return "🌙 Synchronization gates are closed by user command."
        case .syncNotAvailable:
            return "Sync is not available in this build. Memories stay on this device."
        case .networkDisconnected:
            return "🌩️ The device is stranded in complete offline darkness."
        case .wifiRequired:
            return "🌊 Sync is forbidden on cellular winds; Wi-Fi is required."
        case .chargingRequired:
            return "🔌 Direct power current is required for this sync ritual."
        case .batteryTooLow:
            return "Battery level is below the safety threshold."
        case .cloudKitError:
            return "The remote transport operation failed."
        case .serializationError:
            return "The local export read or transformation failed."
        case .retryLimitExceeded:
            return "💥 Cloud sync attempt limit exceeded — failing open so the hot store stays sovereign."
        case .missingContentHash:
            return "🔏 Record lacks contentHash seal material; refusing celestial export."
        case .sealVerificationFailed:
            return "The local seal gate refused export."
        case .remoteMetadataRequiresRemediation:
            return "Export is blocked pending separately authorized remote metadata remediation."
        case .exportPolicyBlocked:
            return "The export policy refused the record."
        case .exportLimitExceeded:
            return "The export resource limit was exceeded."
        case .invalidConfiguration:
            return "The sync configuration is outside the supported limits."
        }
    }
}

/// 🌟 Outcome of a one-way local → CloudKit push (never mutates local from remote).
public enum SyncResult: Sendable, Equatable {
    /// 🎉 Everything exportable is in iCloud: `uploaded` was written by this sync, `unchanged` already
    /// matched, and cloaked rows stayed home.
    case completed(uploaded: Int, unchanged: Int = 0, skippedVisibility: Int)
    /// 🌊 Transport failed after retries — local store untouched (fail-open).
    case failedOpen(attempts: Int, reason: String)
}

// 📡 The protocol abstracting CloudKit Database operations for pure, isolated unit testing magic
public protocol CloudKitDatabase: Sendable {
    func save(_ record: CKRecord) async throws -> CKRecord
    /// Returns the complete native user-field image, including encrypted fields, not a desired-key
    /// projection. A partial record cannot establish the absence of legacy or unknown metadata.
    func record(for recordID: CKRecord.ID) async throws -> CKRecord
    func deleteRecord(withID recordID: CKRecord.ID) async throws -> CKRecord.ID
    func records(
        matching query: CKQuery,
        inZoneWith zoneID: CKRecordZone.ID?,
        desiredKeys: [CKRecord.FieldKey]?,
        resultsLimit: Int
    ) async throws -> (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?)
    /// Looks up many records in one request. Like `record(for:)`, passing nil keys returns complete records.
    func records(
        for ids: [CKRecord.ID],
        desiredKeys: [CKRecord.FieldKey]?
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>]
    /// Saves many records in one request, reporting each record's own outcome.
    func modifyRecords(
        saving recordsToSave: [CKRecord],
        deleting recordIDsToDelete: [CKRecord.ID],
        savePolicy: CKModifyRecordsOperation.RecordSavePolicy,
        atomically: Bool
    ) async throws -> (
        saveResults: [CKRecord.ID: Result<CKRecord, any Error>],
        deleteResults: [CKRecord.ID: Result<Void, any Error>]
    )
}

/// One-at-a-time fallbacks, so a database that only supports single records still works.
extension CloudKitDatabase {
    public func records(
        for ids: [CKRecord.ID],
        desiredKeys _: [CKRecord.FieldKey]?
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
        var results: [CKRecord.ID: Result<CKRecord, any Error>] = [:]
        for id in ids {
            do {
                results[id] = .success(try await record(for: id))
            } catch let error as CKError where error.code == .unknownItem {
                results[id] = .failure(error)
            }
        }
        return results
    }

    public func modifyRecords(
        saving recordsToSave: [CKRecord],
        deleting recordIDsToDelete: [CKRecord.ID],
        savePolicy _: CKModifyRecordsOperation.RecordSavePolicy,
        atomically _: Bool
    ) async throws -> (
        saveResults: [CKRecord.ID: Result<CKRecord, any Error>],
        deleteResults: [CKRecord.ID: Result<Void, any Error>]
    ) {
        var saved: [CKRecord.ID: Result<CKRecord, any Error>] = [:]
        var deleted: [CKRecord.ID: Result<Void, any Error>] = [:]
        for record in recordsToSave {
            do { saved[record.recordID] = .success(try await save(record)) } catch is CancellationError {
                throw CancellationError()
            } catch { saved[record.recordID] = .failure(error) }
        }
        for id in recordIDsToDelete {
            do {
                _ = try await deleteRecord(withID: id)
                deleted[id] = .success(())
            } catch is CancellationError {
                throw CancellationError()
            } catch { deleted[id] = .failure(error) }
        }
        return (saved, deleted)
    }
}

// 💎 Making Apple's real CKDatabase conform to our mystical protocol
extension CKDatabase: CloudKitDatabase {}

/// Why a sync stopped before everything reached iCloud. The text is fixed, so no provider message
/// or memory content can leak through a status.
public enum SyncInterruption: String, Sendable, Equatable, CaseIterable {
    case unreachable = "Not synced: iCloud can't be reached. Memories are safe on this device."
    case signedOut = "Not synced: this device isn't signed in to iCloud. Memories are safe on this device."
    case storageFull = "Not synced: iCloud storage is full. Memories are safe on this device."
    case askedToWait = "Not synced: iCloud asked this device to wait. Memories are safe on this device."
    case other = "CloudKit transport operation failed"

    /// Waiting a few seconds can't fix these; the person has to act first.
    var needsPerson: Bool { self == .signedOut || self == .storageFull }
}

/// A transport error reduced to a finite reason and the wait the server asked for.
struct SyncTransportFailure: Error, Sendable {
    let interruption: SyncInterruption
    let retryAfter: TimeInterval?

    init(_ error: any Error) {
        guard let error = error as? CKError else {
            self.init(interruption: .other, retryAfter: nil)
            return
        }
        if error.code == .partialFailure, let parts = error.partialErrorsByItemID?.values, !parts.isEmpty {
            self.init(merging: parts.map { SyncTransportFailure($0) })
            return
        }
        let interruption: SyncInterruption = switch error.code {
        case .networkUnavailable, .networkFailure: .unreachable
        case .notAuthenticated, .accountTemporarilyUnavailable: .signedOut
        case .quotaExceeded: .storageFull
        case .requestRateLimited, .zoneBusy, .serviceUnavailable: .askedToWait
        default: .other
        }
        let wait = error.retryAfterSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.init(interruption: interruption, retryAfter: wait)
    }

    /// Several records can fail differently: keep the reason that needs a person, and the longest wait.
    init(merging failures: [SyncTransportFailure]) {
        let reason = failures.first { $0.interruption.needsPerson } ?? failures.first { $0.interruption != .other }
        self.init(interruption: reason?.interruption ?? .other, retryAfter: failures.compactMap(\.retryAfter).max())
    }

    private init(interruption: SyncInterruption, retryAfter: TimeInterval?) {
        self.interruption = interruption
        self.retryAfter = retryAfter
    }
}

// 🎬 The Star of the Show: Our modern, actor-isolated Synchronization Engine
public actor CloudKitSyncEngine {
    /// 📜 Canonical CloudKit record type for episodic cold replicas.
    public static let recordType = "AnimaEpisodicRecord"

    /// Diagnostics carry only finite event kinds and counts, never records or transport messages.
    private enum Event: Sendable {
        case started
        case alreadyInProgress
        case completed(uploaded: Int, unchanged: Int, skippedVisibility: Int)
        case retry(attempt: Int, limit: Int)
        case failedOpen(attempts: Int)
        case cancelled
        case blocked

        /// Render only locally owned constants and aggregate counters for the logging bridge.
        var summary: String {
            switch self {
            case .started:
                return "CloudKit push started"
            case .alreadyInProgress:
                return "CloudKit push already in progress"
            case .completed(let uploaded, let unchanged, let skipped):
                return "CloudKit push completed; uploaded=\(uploaded) unchanged=\(unchanged) skippedVisibility=\(skipped)"
            case .retry(let attempt, let limit):
                return "CloudKit transport retry; attempt=\(attempt) limit=\(limit)"
            case .failedOpen(let attempts):
                return "CloudKit transport failed open; attempts=\(attempts)"
            case .cancelled:
                return "CloudKit push cancelled"
            case .blocked:
                return "CloudKit export blocked by policy or schema"
            }
        }
    }

    private static let logger = Logger(subsystem: "Andromeda.MemoryKit", category: "CloudKitSync")

    /// Emit privacy-safe sync decisions through a single structured logging bridge.
    private static func log(_ event: Event) {
        switch event {
        case .retry, .failedOpen, .blocked:
            logger.warning("🛡️ \(event.summary, privacy: .public)")
        case .started, .alreadyInProgress, .completed, .cancelled:
            logger.info("🛡️ \(event.summary, privacy: .public)")
        }
    }

    /// 🏠 Canonical package home for MemoryKit (Andromeda mirrors this tree).
    public static let packageHomeMarker = "Packages/MemoryKit"

    /// Longest server-requested wait to sit out inside one `sync()`; longer ones end the sync instead.
    static let maximumInlineWait: TimeInterval = 60

    // 🌟 The local container holding all our episodic records
    private let modelContainer: ModelContainer

    // 🌟 The database gateway to Apple's private CloudKit vault (private DB only)
    private let ckDatabase: any CloudKitDatabase

    // 🌟 The device state monitor watching physical constraints
    private let deviceMonitor: any DeviceStateMonitoring

    // 🌟 The celestial synchronization settings
    private var syncConfig: SyncConfig

    // 🌟 Optional seal verifier — when set, unsigned / broken chains refuse export
    private let sealVerifier: (@Sendable ([AnimaEpisodicRecordSnapshot]) -> Result<Void, SyncError>)?

    // 🌟 State ledgers to keep our console illuminated
    public private(set) var isSyncingInProgress: Bool = false
    public private(set) var lastSyncDate: Date? = nil
    public private(set) var lastSyncResult: SyncResult? = nil
    /// 🔮 True when the last transport attempt failed open (satellites may be stale).
    public private(set) var isCloudDirty: Bool = false
    /// Records the latest sync wrote to iCloud, including one that stopped partway.
    public private(set) var lastUploadedCount: Int = 0
    /// Set when iCloud asked for a pause. Until then `sync()` returns without contacting it.
    public private(set) var nextSyncAllowedAt: Date? = nil

    /// Identities written during the current `sync()`, so a retry doesn't count them twice.
    private var uploadedThisSync: Set<UUID> = []
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    public init(
        modelContainer: ModelContainer,
        ckDatabase: any CloudKitDatabase,
        deviceMonitor: any DeviceStateMonitoring,
        syncConfig: SyncConfig = SyncConfig(),
        sealVerifier: (@Sendable ([AnimaEpisodicRecordSnapshot]) -> Result<Void, SyncError>)? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.modelContainer = modelContainer
        self.now = now
        self.sleep = sleep
        self.ckDatabase = ckDatabase
        self.deviceMonitor = deviceMonitor
        self.syncConfig = syncConfig
        self.sealVerifier = sealVerifier
    }

    // 🌟 Dynamic tuning of our cosmic configuration
    public func updateConfig(_ newConfig: SyncConfig) {
        self.syncConfig = newConfig
    }

    // 🌟 Check whether the physical tides allow synchronization to proceed
    private func verifySyncPrerequisites() throws {
        guard syncConfig.isSyncEnabled else {
            throw SyncError.syncDisabled
        }

        // Validate before converting delay to nanoseconds or initiating any transport.
        guard (1...5).contains(syncConfig.maxRetryAttempts),
              syncConfig.retryDelay.isFinite, (0...60).contains(syncConfig.retryDelay),
              syncConfig.minBatteryLevel.isFinite, (0...1).contains(syncConfig.minBatteryLevel) else {
            throw SyncError.invalidConfiguration
        }

        let connection = deviceMonitor.currentConnectionStatus()
        guard connection != .disconnected else {
            throw SyncError.networkDisconnected
        }

        if syncConfig.syncOnlyOnWifi && connection == .cellular {
            throw SyncError.wifiRequired
        }

        let battery = deviceMonitor.currentBatteryState()
        switch battery {
        case .charging, .full:
            break
        case .discharging(let level):
            if syncConfig.syncOnlyWhileCharging {
                throw SyncError.chargingRequired
            }
            if level < syncConfig.minBatteryLevel {
                throw SyncError.batteryTooLow(currentLevel: level)
            }
        case .unknown:
            if syncConfig.syncOnlyWhileCharging {
                throw SyncError.chargingRequired
            }
        }
    }

    /// 🔏 Fail-closed gates: missing hash or AnimaSeal refusal must never soft-open.
    private static func isSealOrSchemaFailure(_ error: SyncError) -> Bool {
        switch error {
        case .missingContentHash, .sealVerificationFailed, .remoteMetadataRequiresRemediation,
             .exportPolicyBlocked, .exportLimitExceeded, .invalidConfiguration:
            return true
        default:
            return false
        }
    }

    /// 🌟 Execute the one-way local → CloudKit private DB push.
    /// Prerequisite, schema and policy failures throw. Transient transport failures return failedOpen.
    /// This is a per-record push, not an atomic batch or a receipt of remote revocation.
    @discardableResult
    public func sync() async throws -> SyncResult {
        try Task.checkCancellation()
        guard !isSyncingInProgress else {
            Self.log(.alreadyInProgress)
            if let last = lastSyncResult {
                return last
            }
            return .failedOpen(attempts: 0, reason: "sync already in progress")
        }

        isSyncingInProgress = true
        defer { isSyncingInProgress = false }

        Self.log(.started)

        try verifySyncPrerequisites()
        uploadedThisSync = []
        lastUploadedCount = 0
        if let allowed = nextSyncAllowedAt, now() < allowed {
            return failOpen(attempts: 0, .askedToWait)
        }

        var attempts = 0

        while attempts < syncConfig.maxRetryAttempts {
            do {
                try Task.checkCancellation()
                try verifySyncPrerequisites()

                let outcome = try await performOneWayPushRitual()
                lastSyncDate = Date()
                lastSyncResult = outcome
                isCloudDirty = false
                nextSyncAllowedAt = nil
                if case .completed(let uploaded, let unchanged, let skipped) = outcome {
                    Self.log(.completed(uploaded: uploaded, unchanged: unchanged, skippedVisibility: skipped))
                }
                return outcome
            } catch is CancellationError {
                Self.log(.cancelled)
                throw CancellationError()
            } catch let error as SyncError where error.isPrerequisiteFailure {
                throw error
            } catch let error as SyncError where Self.isSealOrSchemaFailure(error) {
                // No cleanup, schema downgrade, or retry can grant export authorization.
                isCloudDirty = true
                Self.log(.blocked)
                throw error
            } catch {
                try Task.checkCancellation()
                // updateConfig may have run while transport was suspended. Validate again
                // before using the current retry delay in an integer conversion.
                try verifySyncPrerequisites()
                attempts += 1
                let failure = error as? SyncTransportFailure ?? SyncTransportFailure(error)
                if let wait = failure.retryAfter { nextSyncAllowedAt = now().addingTimeInterval(wait) }
                Self.log(.retry(attempt: attempts, limit: syncConfig.maxRetryAttempts))

                let wait = max(syncConfig.retryDelay, failure.retryAfter ?? 0)
                guard attempts < syncConfig.maxRetryAttempts,
                      !failure.interruption.needsPerson,
                      wait <= Self.maximumInlineWait else {
                    return failOpen(attempts: attempts, failure.interruption)
                }
                try await sleep(wait)
            }
        }

        return failOpen(attempts: attempts, .other)
    }

    /// Ends a sync that didn't finish. Local memories are untouched and the next sync picks up the rest.
    private func failOpen(attempts: Int, _ interruption: SyncInterruption) -> SyncResult {
        Self.log(.failedOpen(attempts: attempts))
        let result = SyncResult.failedOpen(attempts: attempts, reason: interruption.rawValue)
        lastSyncResult = result
        isCloudDirty = true
        return result
    }

    /// Conservatively reclassify every local text field, including metadata omitted from the wire;
    /// a stale public label cannot override content restrictions. No local record is rewritten.
    private static func exportVisibility(
        of snapshot: AnimaEpisodicRecordSnapshot, using patterns: VisibilityFilter.Patterns
    ) -> String {
        let textFields = [
            snapshot.contentHash, snapshot.project, snapshot.agent,
            snapshot.narrative, snapshot.provenance, snapshot.materializedPath ?? ""
        ]
        return VisibilityFilter.determineVisibility(
            for: textFields.joined(separator: "\n"),
            suggestedVisibility: snapshot.visibility,
            tags: snapshot.tags,
            using: patterns
        )
    }

    /// Push immutable, reclassified snapshots only; never pull or merge remote content locally.
    /// The whole store is checked before any transport, then read again page by page to upload, so
    /// neither memory use nor a request grows with the size of the store.
    private func performOneWayPushRitual() async throws -> SyncResult {
        try Task.checkCancellation()
        var verified: [UUID: AnimaEpisodicRecordSnapshot]?
        if let sealVerifier {
            // A seal covers the whole chain, so it needs every record at once.
            let identifiers = try localIdentifiers()
            guard identifiers.count <= CloudKitWireMetadata.maximumSealedRecords else {
                throw SyncError.exportLimitExceeded
            }
            let sealed = try snapshots(for: identifiers)
            if case .failure(let sealError) = sealVerifier(sealed) {
                throw sealError
            }
            verified = Dictionary(uniqueKeysWithValues: sealed.map { ($0.id, $0) })
        }

        let patterns = VisibilityFilter.Patterns()
        var skippedVisibility = 0
        var candidates: [PersistentIdentifier] = []
        for page in try localIdentifiers().chunked(into: CloudKitWireMetadata.maximumBatchRecords) {
            try Task.checkCancellation()
            // Checking a large store is CPU work with nothing to wait for, so let other tasks run.
            await Task.yield()
            let context = ModelContext(modelContainer)
            for row in try rows(for: page, in: context) {
                let local = row.toSnapshot
                try CloudKitWireMetadata.validateSize(of: local)
                guard Self.isExportable(local, using: patterns) else {
                    skippedVisibility += 1
                    continue
                }
                guard !local.contentHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw SyncError.missingContentHash
                }
                candidates.append(row.persistentModelID)
            }
        }

        var unchanged = 0
        for page in candidates.chunked(into: CloudKitWireMetadata.maximumBatchRecords) {
            // Rows may have changed since the check above, so classify what was just read.
            var ready: [AnimaEpisodicRecordSnapshot] = []
            for local in try snapshots(for: page) {
                // The seal vouches only for what it saw. The next sync verifies the new contents.
                if let verified, verified[local.id] != local {
                    throw SyncError.sealVerificationFailed("A memory changed after its seal was checked")
                }
                try CloudKitWireMetadata.validateSize(of: local)
                if Self.isExportable(local, using: patterns) {
                    ready.append(local)
                } else {
                    skippedVisibility += 1
                }
            }
            for batch in CloudKitWireMetadata.batches(of: ready) {
                unchanged += try await push(batch, using: patterns)
            }
        }
        return .completed(
            uploaded: uploadedThisSync.count, unchanged: unchanged, skippedVisibility: skippedVisibility
        )
    }

    /// Writes the records that differ from iCloud and returns how many already matched before this sync.
    private func push(
        _ batch: [AnimaEpisodicRecordSnapshot], using patterns: VisibilityFilter.Patterns
    ) async throws -> Int {
        try Task.checkCancellation()
        try verifySyncPrerequisites()
        let existing = try await loadRecords(for: batch)
        try Task.checkCancellation()
        try verifySyncPrerequisites()

        var unchanged = 0
        var outgoing: [CKRecord] = []
        var identities: [CKRecord.ID: UUID] = [:]
        for local in batch {
            // Recheck the same immutable snapshot immediately before transport, not mutable
            // model objects or uninspected fields fetched from the remote record.
            let visibility = Self.exportVisibility(of: local, using: patterns)
            guard VisibilityFilter.isAllowed(visibility: visibility, target: .cloudKit) else {
                throw SyncError.exportPolicyBlocked
            }
            let recordID = CKRecord.ID(recordName: local.id.uuidString)
            let record = existing[recordID] ?? CKRecord(recordType: Self.recordType, recordID: recordID)
            if CloudKitWireMetadata.matches(record, snapshot: local, visibility: visibility) {
                if !uploadedThisSync.contains(local.id) { unchanged += 1 }
                continue
            }
            try CloudKitWireMetadata.populate(record, from: local, visibility: visibility)
            outgoing.append(record)
            identities[recordID] = local.id
        }
        guard !outgoing.isEmpty else { return unchanged }

        let results: [CKRecord.ID: Result<CKRecord, any Error>]
        do {
            // The default zone can't save atomically; every record reports its own outcome.
            results = try await ckDatabase.modifyRecords(
                saving: outgoing, deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false
            ).saveResults
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SyncTransportFailure(error)
        }
        var failures: [SyncTransportFailure] = []
        for (recordID, identity) in identities {
            switch results[recordID] {
            case .success: uploadedThisSync.insert(identity)
            case .failure(let error): failures.append(SyncTransportFailure(error))
            case nil: failures.append(SyncTransportFailure(SyncError.cloudKitError("No save outcome")))
            }
        }
        lastUploadedCount = uploadedThisSync.count
        try Task.checkCancellation()
        guard failures.isEmpty else { throw SyncTransportFailure(merging: failures) }
        return unchanged
    }

    /// Finds the batch's existing records and validates every one before any of the batch is written.
    /// Only an explicit missing-item outcome allows creating a record; any other failure stops the sync.
    private func loadRecords(for batch: [AnimaEpisodicRecordSnapshot]) async throws -> [CKRecord.ID: CKRecord] {
        let ids = batch.map { CKRecord.ID(recordName: $0.id.uuidString) }
        let results: [CKRecord.ID: Result<CKRecord, any Error>]
        do {
            results = try await ckDatabase.records(for: ids, desiredKeys: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SyncTransportFailure(error)
        }
        var records: [CKRecord.ID: CKRecord] = [:]
        var failures: [SyncTransportFailure] = []
        for id in ids {
            switch results[id] {
            case .success(let record):
                guard record.recordID == id else { throw SyncError.remoteMetadataRequiresRemediation }
                try CloudKitWireMetadata.validateExisting(record)
                records[id] = record
            case .failure(let error as CKError) where error.code == .unknownItem:
                continue
            case .failure(let error):
                failures.append(SyncTransportFailure(error))
            case nil:
                failures.append(SyncTransportFailure(SyncError.cloudKitError("No lookup outcome")))
            }
        }
        guard failures.isEmpty else { throw SyncTransportFailure(merging: failures) }
        return records
    }

    private static func isExportable(
        _ snapshot: AnimaEpisodicRecordSnapshot, using patterns: VisibilityFilter.Patterns
    ) -> Bool {
        VisibilityFilter.isAllowed(visibility: exportVisibility(of: snapshot, using: patterns), target: .cloudKit)
    }

    // MARK: - Local reads

    /// Identities only, so listing a large store stays cheap.
    private func localIdentifiers() throws -> [PersistentIdentifier] {
        do {
            return try ModelContext(modelContainer).fetchIdentifiers(FetchDescriptor<AnimaEpisodicRecord>())
        } catch {
            throw SyncError.serializationError("Local export read failed")
        }
    }

    /// A fresh context per read sees edits made since the last page and releases rows afterwards.
    private func snapshots(for identifiers: [PersistentIdentifier]) throws -> [AnimaEpisodicRecordSnapshot] {
        try rows(for: identifiers, in: ModelContext(modelContainer)).map(\.toSnapshot)
    }

    private func rows(
        for identifiers: [PersistentIdentifier], in context: ModelContext
    ) throws -> [AnimaEpisodicRecord] {
        do {
            return try context.fetch(FetchDescriptor<AnimaEpisodicRecord>(
                predicate: #Predicate { identifiers.contains($0.persistentModelID) }
            ))
        } catch {
            throw SyncError.serializationError("Local export read failed")
        }
    }
}

extension Array {
    /// Splits into consecutive runs of at most `size` elements.
    fileprivate func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

/// Versioned user-field contract, not a local model migration or remote cleanup tool.
/// Opaque record identity remains in CKRecord.ID; operational metadata stays local.
enum CloudKitWireMetadata {
    static let version = 1
    /// Most records a seal verifier is given at once. Unsealed syncs are paged and have no total limit.
    static let maximumSealedRecords = 1_000
    /// CloudKit accepts at most 400 records and 2 MB per request; both limits here stay well inside.
    static let maximumBatchRecords = 100
    static let maximumBatchTextBytes = 1_048_576
    static let maximumTextBytes = 262_144
    static let maximumTags = 128

    enum Field: String, CaseIterable, Sendable {
        case metadataVersion = "metadataVersion"
        case createdAt = "createdAt"
        case narrative = "narrative"
        case visibility = "visibility"
    }

    /// Checks byte/count ceilings before joining policy input or creating outgoing user fields.
    static func validateSize(of snapshot: AnimaEpisodicRecordSnapshot) throws {
        guard snapshot.tags.count <= maximumTags else { throw SyncError.exportLimitExceeded }
        let fields = [snapshot.contentHash, snapshot.project, snapshot.agent, snapshot.narrative,
                      snapshot.provenance, snapshot.materializedPath ?? ""] + snapshot.tags
        var remaining = maximumTextBytes
        for field in fields {
            let count = field.utf8.count
            guard count <= remaining else { throw SyncError.exportLimitExceeded }
            remaining -= count
        }
    }

    /// Groups snapshots so each request stays inside the record and byte limits.
    static func batches(of snapshots: [AnimaEpisodicRecordSnapshot]) -> [[AnimaEpisodicRecordSnapshot]] {
        var batches: [[AnimaEpisodicRecordSnapshot]] = []
        var bytes = 0
        for snapshot in snapshots {
            let size = snapshot.narrative.utf8.count
            if batches.isEmpty || batches[batches.count - 1].count == maximumBatchRecords
                || bytes + size > maximumBatchTextBytes {
                batches.append([])
                bytes = 0
            }
            batches[batches.count - 1].append(snapshot)
            bytes += size
        }
        return batches
    }

    /// True when iCloud already holds exactly what would be sent. Dates come back rounded, so they
    /// match within two milliseconds.
    static func matches(_ record: CKRecord, snapshot: AnimaEpisodicRecordSnapshot, visibility: String) -> Bool {
        guard let createdAt = record[Field.createdAt.rawValue] as? Date,
              (record[Field.metadataVersion.rawValue] as? NSNumber)?.intValue == version else { return false }
        return abs(createdAt.timeIntervalSince(snapshot.createdAt)) < 0.002
            && record[Field.narrative.rawValue] as? String == snapshot.narrative
            && record[Field.visibility.rawValue] as? String == visibility
    }

    /// Refuses populated legacy, unknown or encrypted fields without modifying the fetched object.
    /// Empty user-field shells need only additive population: there are no old fields to clear.
    /// Nonempty v1 records must contain exactly the contract; populate overwrites every field.
    static func validateExisting(_ record: CKRecord) throws {
        let allowed = Set(Field.allCases.map(\.rawValue))
        guard record.recordType == CloudKitSyncEngine.recordType,
              record.parent == nil, record.share == nil,
              record.encryptedValues.allKeys().isEmpty,
              record.encryptedValues.changedKeys().isEmpty,
              Set(record.changedKeys()).isSubset(of: allowed) else {
            throw SyncError.remoteMetadataRequiresRemediation
        }
        let keys = Set(record.allKeys())
        if keys.isEmpty { return }
        guard keys == allowed,
              let version = record[Field.metadataVersion.rawValue] as? NSNumber,
              version.doubleValue == Double(Self.version) else {
            throw SyncError.remoteMetadataRequiresRemediation
        }
    }

    /// Emits exactly four allowlisted fields. No deletion, replacement-record or field merge
    /// exports raw attribution, provenance, tags, paths, hashes or seals as user metadata.
    static func populate(
        _ record: CKRecord,
        from snapshot: AnimaEpisodicRecordSnapshot,
        visibility: String
    ) throws {
        try validateExisting(record)
        record[Field.metadataVersion.rawValue] = NSNumber(value: version)
        record[Field.createdAt.rawValue] = snapshot.createdAt as CKRecordValue
        record[Field.narrative.rawValue] = snapshot.narrative as CKRecordValue
        record[Field.visibility.rawValue] = visibility as CKRecordValue
    }
}
