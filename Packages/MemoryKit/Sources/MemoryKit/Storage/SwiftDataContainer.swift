/**
 * 🎭 The SwiftDataContainer - The Enchanted Memory Vault
 *
 * "Isolated from the mortal threads of the main actor, this background wizard
 * coordinates all transactional incantations against our SwiftData hot store,
 * ensuring ACID consistency with sub-millisecond precision."
 *
 * - The Cosmic Process Orchestrator of Anima Storage
 */

import Foundation
import SwiftData

/// 🌩️ Storage errors modeled for our memory theater
public enum AnimaStorageError: Error, LocalizedError, Sendable, Equatable {
    case recordNotFound
    case duplicateContentHash
    case fetchFailed(String)
    case saveFailed(String)

    /// Collapses provider fetch diagnostics to one finite compatibility payload.
    /// Associated-string cases remain source-compatible, but never receive raw errors here.
    static func sanitizedFetchFailure(_: any Error) -> Self {
        .fetchFailed("The local fetch could not be completed.")
    }

    /// Collapses unexpected mutation diagnostics without exposing provider details or values.
    static func sanitizedMutationFailure(_: any Error) -> Self {
        .saveFailed("The local transaction could not be committed.")
    }

    /// Ignores legacy arbitrary strings even when another caller constructs an error.
    public var errorDescription: String? {
        switch self {
        case .recordNotFound:
            return "🌩️ The sought memory neuron was not found in the vault."
        case .duplicateContentHash:
            return "🌩️ A memory with this content hash already exists."
        case .fetchFailed:
            return "The local fetch could not be completed."
        case .saveFailed:
            return "The local transaction could not be committed."
        }
    }
}

/// 🌟 SwiftDataContainer - An actor-isolated container that runs on a background thread/actor,
/// managing database initializations, ACID transactions, and queries under strict Swift 6 concurrency.
@available(macOS 14.0, iOS 17.0, *)
public actor SwiftDataContainer: ModelActor {
    public nonisolated let modelContainer: ModelContainer
    public nonisolated let modelExecutor: any ModelExecutor

    /// Binds the serial executor; individual operations own short-lived explicit-save contexts.
    public init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false // 🔮 No automatic sorcery! Explicit ACID commits only.
        self.modelExecutor = DefaultSerialModelExecutor(modelContext: context)
    }

    // 🛡️ Every configuration below passes `cloudKitDatabase: .none`. Without it SwiftData infers a
    // CloudKit container from the host app's entitlements and mirrors the whole store, private rows
    // included, around `VisibilityFilter`. Export belongs to `CloudKitSyncEngine` alone.

    /// 💎 Create an in-memory database vault - perfect for transient testing rites
    public static func createInMemory() throws -> SwiftDataContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: AnimaEpisodicRecord.self, configurations: configuration)
        return SwiftDataContainer(modelContainer: container)
    }

    /// 💎 Create an on-disk database vault - for enduring memories on the persistent stage
    public static func createOnDisk(at url: URL? = nil) throws -> SwiftDataContainer {
        let configuration: ModelConfiguration
        if let url = url {
            configuration = ModelConfiguration(url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(cloudKitDatabase: .none)
        }
        let container = try ModelContainer(for: AnimaEpisodicRecord.self, configurations: configuration)
        return SwiftDataContainer(modelContainer: container)
    }

    // MARK: - Transactional Rites (CRUD)

    /// 📥 Insert a new episodic snapshot into our persistent neuron array.
    /// Since the contentHash unique constraint behaves like an upsert under default SwiftData configs,
    /// we can check for duplicate contentHash beforehand if strict "throw on duplicate" is needed.
    public func insert(_ snapshot: AnimaEpisodicRecordSnapshot, checkUniqueHash: Bool = false) throws {
        try checkCancellation(for: .insert)
        let context = makeContext()
        if checkUniqueHash {
            let hash = snapshot.contentHash
            let descriptor = FetchDescriptor<AnimaEpisodicRecord>(
                predicate: #Predicate<AnimaEpisodicRecord> { $0.contentHash == hash }
            )
            let existingCount: Int
            do {
                existingCount = try context.fetchCount(descriptor)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw AnimaStorageError.sanitizedFetchFailure(error)
            }
            if existingCount > 0 {
                emitTransaction(.insert, outcome: .rejected)
                throw AnimaStorageError.duplicateContentHash
            }
        }
        let record = AnimaEpisodicRecord(snapshot: snapshot)
        context.insert(record)
        try commit(.insert, in: context)
    }

    /// 🔍 Fetch a specific episodic snapshot by its unique UUID
    public func fetch(id: UUID) throws -> AnimaEpisodicRecordSnapshot? {
        let context = makeContext()
        var descriptor = FetchDescriptor<AnimaEpisodicRecord>(
            predicate: #Predicate<AnimaEpisodicRecord> { $0.id == id }
        )
        descriptor.fetchLimit = 1
        do {
            let records = try context.fetch(descriptor)
            return records.first?.toSnapshot
        } catch {
            throw AnimaStorageError.sanitizedFetchFailure(error)
        }
    }

    /// 🔍 Fetch a specific episodic snapshot by its unique content hash
    public func fetchByContentHash(_ hash: String) throws -> AnimaEpisodicRecordSnapshot? {
        let context = makeContext()
        var descriptor = FetchDescriptor<AnimaEpisodicRecord>(
            predicate: #Predicate<AnimaEpisodicRecord> { $0.contentHash == hash }
        )
        descriptor.fetchLimit = 1
        do {
            let records = try context.fetch(descriptor)
            return records.first?.toSnapshot
        } catch {
            throw AnimaStorageError.sanitizedFetchFailure(error)
        }
    }

    /// 🌐 Fetch all memories residing in the vault
    public func fetchAll() throws -> [AnimaEpisodicRecordSnapshot] {
        let context = makeContext()
        let descriptor = FetchDescriptor<AnimaEpisodicRecord>(
            sortBy: [SortDescriptor(\.createdAt, order: .forward)]
        )
        do {
            let records = try context.fetch(descriptor)
            return records.map { $0.toSnapshot }
        } catch {
            throw AnimaStorageError.sanitizedFetchFailure(error)
        }
    }

    /// 🎨 Filter memories by project, agent, and/or visibility
    public func fetchWithFilters(
        project: String? = nil,
        agent: String? = nil,
        visibility: String? = nil
    ) throws -> [AnimaEpisodicRecordSnapshot] {
        // SwiftData Predicates require fully static resolution.
        // We fetch all (since count is small on capture) and filter on actor.
        let all = try fetchAll()
        return all.filter { record in
            if let project = project, record.project != project { return false }
            if let agent = agent, record.agent != agent { return false }
            if let visibility = visibility, record.visibility != visibility { return false }
            return true
        }
    }

    /// 💅 Update an existing record in the vault
    public func update(_ snapshot: AnimaEpisodicRecordSnapshot) throws {
        try checkCancellation(for: .update)
        let context = makeContext()
        let id = snapshot.id
        let descriptor = FetchDescriptor<AnimaEpisodicRecord>(
            predicate: #Predicate<AnimaEpisodicRecord> { $0.id == id }
        )
        do {
            if let record = try context.fetch(descriptor).first {
                record.contentHash = snapshot.contentHash
                record.createdAt = snapshot.createdAt
                record.project = snapshot.project
                record.agent = snapshot.agent
                record.narrative = snapshot.narrative
                record.visibility = snapshot.visibility
                record.provenance = snapshot.provenance
                record.tags = snapshot.tags
                record.materializedPath = snapshot.materializedPath
                try commit(.update, in: context)
            } else {
                emitTransaction(.update, outcome: .rejected)
                throw AnimaStorageError.recordNotFound
            }
        } catch let error as AnimaStorageError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AnimaStorageError.sanitizedMutationFailure(error)
        }
    }

    /// 🩹 Delete a specific memory neuron from the vault
    public func delete(id: UUID) throws {
        try checkCancellation(for: .delete)
        let context = makeContext()
        let descriptor = FetchDescriptor<AnimaEpisodicRecord>(
            predicate: #Predicate<AnimaEpisodicRecord> { $0.id == id }
        )
        do {
            if let record = try context.fetch(descriptor).first {
                context.delete(record)
                try commit(.delete, in: context)
            } else {
                emitTransaction(.delete, outcome: .rejected)
                throw AnimaStorageError.recordNotFound
            }
        } catch let error as AnimaStorageError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AnimaStorageError.sanitizedMutationFailure(error)
        }
    }

    /// 🧹 Cleanse the entire temple - erase all stored memories
    public func clearAll() throws {
        try checkCancellation(for: .clearAll)
        let context = makeContext()
        let descriptor = FetchDescriptor<AnimaEpisodicRecord>()
        do {
            let records = try context.fetch(descriptor)
            for record in records {
                context.delete(record)
            }
            try commit(.clearAll, in: context)
        } catch let error as AnimaStorageError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AnimaStorageError.sanitizedMutationFailure(error)
        }
    }

    /// 🧮 Count the total number of memories currently lingering
    public func count() throws -> Int {
        let context = makeContext()
        let descriptor = FetchDescriptor<AnimaEpisodicRecord>()
        do {
            return try context.fetchCount(descriptor)
        } catch {
            throw AnimaStorageError.sanitizedFetchFailure(error)
        }
    }

    private enum Mutation: String, Sendable {
        case insert, update, delete, clearAll
    }

    private enum TransactionOutcome: String, Sendable {
        case committed, rolledBack, cancelled, rejected
    }

    /// Keeps rejected mutable models out of subsequent operations, even when a failed
    /// SwiftData save leaves cached values visible after rollback. Only snapshots escape.
    private func makeContext() -> ModelContext {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        return context
    }

    /// Rejects cancellation before mutation, with no retry or pending model changes.
    private func checkCancellation(for mutation: Mutation) throws {
        guard !Task.isCancelled else {
            emitTransaction(mutation, outcome: .cancelled)
            throw CancellationError()
        }
    }

    /// Commits once or restores the context before reporting failure to the caller.
    /// Cancellation is checked before save, never after a successful durable commit.
    private func commit(_ mutation: Mutation, in context: ModelContext) throws {
        do {
            try Task.checkCancellation()
            try context.save()
        } catch is CancellationError {
            context.rollback()
            emitTransaction(mutation, outcome: .cancelled)
            throw CancellationError()
        } catch {
            // A failed save leaves inserted/updated/deleted objects pending. Without rollback,
            // later reads can expose rejected data and a later save can accidentally commit it.
            context.rollback()
            emitTransaction(mutation, outcome: .rolledBack)
            throw AnimaStorageError.saveFailed("The local transaction could not be committed.")
        }
        emitTransaction(mutation, outcome: .committed)
    }

    /// Emits bounded outcomes only: no record IDs, hashes, paths, payloads, or raw errors.
    private func emitTransaction(_ mutation: Mutation, outcome: TransactionOutcome) {
        TelemetryHub.emit(TelemetryEvent(
            name: "memory.storage.transaction",
            attributes: ["operation": mutation.rawValue, "outcome": outcome.rawValue, "glyph": "💾"]
        ))
    }
}
