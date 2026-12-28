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
    /// 🎉 Uploaded exportable records; cloaked rows stayed home.
    case completed(uploaded: Int, skippedVisibility: Int)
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
}

// 💎 Making Apple's real CKDatabase conform to our mystical protocol
extension CKDatabase: CloudKitDatabase {}

// 🎬 The Star of the Show: Our modern, actor-isolated Synchronization Engine
public actor CloudKitSyncEngine {
    /// 📜 Canonical CloudKit record type for episodic cold replicas.
    public static let recordType = "AnimaEpisodicRecord"

    /// Diagnostics carry only finite event kinds and counts, never records or transport messages.
    private enum Event: Sendable {
        case started
        case alreadyInProgress
        case completed(uploaded: Int, skippedVisibility: Int)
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
            case .completed(let uploaded, let skipped):
                return "CloudKit push completed; uploaded=\(uploaded) skippedVisibility=\(skipped)"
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

    // 🌟 The local container holding all our episodic records
    private let modelContainer: ModelContainer

    // 🌟 Actor-isolated ModelContext for database transactions
    private let modelContext: ModelContext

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

    public init(
        modelContainer: ModelContainer,
        ckDatabase: any CloudKitDatabase,
        deviceMonitor: any DeviceStateMonitoring,
        syncConfig: SyncConfig = SyncConfig(),
        sealVerifier: (@Sendable ([AnimaEpisodicRecordSnapshot]) -> Result<Void, SyncError>)? = nil
    ) {
        self.modelContainer = modelContainer
        self.modelContext = ModelContext(modelContainer)
        self.modelContext.autosaveEnabled = false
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

        var attempts = 0
        let transportReason = "CloudKit transport operation failed"

        while attempts < syncConfig.maxRetryAttempts {
            do {
                try Task.checkCancellation()
                try verifySyncPrerequisites()

                let outcome = try await performOneWayPushRitual()
                lastSyncDate = Date()
                lastSyncResult = outcome
                isCloudDirty = false
                if case .completed(let uploaded, let skipped) = outcome {
                    Self.log(.completed(uploaded: uploaded, skippedVisibility: skipped))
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
                Self.log(.retry(attempt: attempts, limit: syncConfig.maxRetryAttempts))

                if attempts >= syncConfig.maxRetryAttempts {
                    Self.log(.failedOpen(attempts: attempts))
                    let open = SyncResult.failedOpen(attempts: attempts, reason: transportReason)
                    lastSyncResult = open
                    isCloudDirty = true
                    return open
                }

                try await Task.sleep(nanoseconds: UInt64(syncConfig.retryDelay * 1_000_000_000))
            }
        }

        Self.log(.failedOpen(attempts: attempts))
        let open = SyncResult.failedOpen(attempts: attempts, reason: transportReason)
        lastSyncResult = open
        isCloudDirty = true
        return open
    }

    /// Conservatively reclassify every local text field, including metadata omitted from the wire;
    /// a stale public label cannot override content restrictions. No local record is rewritten.
    private static func exportVisibility(of snapshot: AnimaEpisodicRecordSnapshot) -> String {
        let textFields = [
            snapshot.contentHash, snapshot.project, snapshot.agent,
            snapshot.narrative, snapshot.provenance, snapshot.materializedPath ?? ""
        ]
        return VisibilityFilter.determineVisibility(
            for: textFields.joined(separator: "\n"),
            suggestedVisibility: snapshot.visibility,
            tags: snapshot.tags
        )
    }

    /// Push immutable, reclassified snapshots only; never pull or merge remote content locally.
    private func performOneWayPushRitual() async throws -> SyncResult {
        try Task.checkCancellation()
        var descriptor = FetchDescriptor<AnimaEpisodicRecord>()
        descriptor.fetchLimit = CloudKitWireMetadata.maximumRecords + 1
        let localRecords: [AnimaEpisodicRecord]
        do {
            localRecords = try modelContext.fetch(descriptor)
        } catch {
            throw SyncError.serializationError("Local export read failed")
        }
        guard localRecords.count <= CloudKitWireMetadata.maximumRecords else {
            throw SyncError.exportLimitExceeded
        }
        let snapshots = localRecords.map(\.toSnapshot)

        if let sealVerifier {
            switch sealVerifier(snapshots) {
            case .success:
                break
            case .failure(let sealError):
                throw sealError
            }
        }

        var skippedVisibility = 0
        var candidates: [AnimaEpisodicRecordSnapshot] = []

        for local in snapshots {
            try Task.checkCancellation()
            try CloudKitWireMetadata.validateSize(of: local)
            guard VisibilityFilter.isAllowed(
                visibility: Self.exportVisibility(of: local),
                target: .cloudKit
            ) else {
                skippedVisibility += 1
                continue
            }

            guard !local.contentHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SyncError.missingContentHash
            }

            candidates.append(local)
        }

        var uploaded = 0
        for local in candidates {
            try Task.checkCancellation()
            try verifySyncPrerequisites()
            let recordID = CKRecord.ID(recordName: local.id.uuidString)
            let ckRecord = try await loadOrCreateRecord(recordID: recordID)
            try Task.checkCancellation()
            try verifySyncPrerequisites()
            // Recheck the same immutable snapshot immediately before transport, not mutable
            // model objects or uninspected fields fetched from the remote record.
            let visibility = Self.exportVisibility(of: local)
            guard VisibilityFilter.isAllowed(visibility: visibility, target: .cloudKit) else {
                throw SyncError.exportPolicyBlocked
            }
            try CloudKitWireMetadata.populate(ckRecord, from: local, visibility: visibility)

            do {
                _ = try await ckDatabase.save(ckRecord)
                try Task.checkCancellation()
                uploaded += 1
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw SyncError.cloudKitError("CloudKit save failed")
            }
        }

        return .completed(uploaded: uploaded, skippedVisibility: skippedVisibility)
    }

    /// Preserve record identity on replay, creating only when CloudKit reports a missing item.
    /// Lookup failures and cancellation must not silently turn into attempted writes.
    private func loadOrCreateRecord(recordID: CKRecord.ID) async throws -> CKRecord {
        do {
            let record = try await ckDatabase.record(for: recordID)
            guard record.recordID == recordID else {
                throw SyncError.remoteMetadataRequiresRemediation
            }
            try CloudKitWireMetadata.validateExisting(record)
            return record
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as SyncError {
            throw error
        } catch let error as CKError where error.code == .unknownItem {
            return CKRecord(recordType: Self.recordType, recordID: recordID)
        } catch {
            throw SyncError.cloudKitError("CloudKit lookup failed")
        }
    }
}

/// Versioned user-field contract, not a local model migration or remote cleanup tool.
/// Opaque record identity remains in CKRecord.ID; operational metadata stays local.
enum CloudKitWireMetadata {
    static let version = 1
    static let maximumRecords = 1_000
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
