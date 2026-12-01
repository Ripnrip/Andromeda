import AndromedaDomain
import AndromedaJournal
import CryptoKit
import Foundation

public actor MemoryRuntime {
    private static let operationalSinkID = "memory.operational.sqlite"
    private static let operationalSchemaVersion = "memory.operational.v1"
    /// A century of day-granularity recall is supported; larger windows are invalid, not clamped.
    public static let maximumRecencyWindowDays = 36_500

    private let journal: any EventJournal
    private let operationalStore: any MemoryOperationalStore
    private let classifier: any MemoryClassifying
    private let routingPolicy: DefaultMemoryRoutingPolicy
    private let projectionSinks: [any MemoryProjectionSink]
    private let retryQueue: (any MemoryProjectionRetryQueue)?
    private let clock: any ClockProviding
    private let uuidProvider: any UUIDProviding

    /// Injects storage, normalization and projections; none can disable the mandatory privacy floor.
    public init(
        journal: any EventJournal,
        operationalStore: any MemoryOperationalStore,
        classifier: any MemoryClassifying = DefaultMemoryClassifier(),
        routingPolicy: DefaultMemoryRoutingPolicy = .init(),
        projectionSinks: [any MemoryProjectionSink] = [],
        retryQueue: (any MemoryProjectionRetryQueue)? = nil,
        clock: any ClockProviding = LiveClock(),
        uuidProvider: any UUIDProviding = LiveUUIDProvider()
    ) {
        self.journal = journal
        self.operationalStore = operationalStore
        self.classifier = classifier
        self.routingPolicy = routingPolicy
        self.projectionSinks = projectionSinks
        self.retryQueue = retryQueue
        self.clock = clock
        self.uuidProvider = uuidProvider
    }

    public func journalBacklogCount() async throws -> Int {
        try await journal.replay(after: nil).count
    }

    /// Read-only count of records in the operational store. Snapshot source
    /// for `/control/state` — never rebuilds from the journal (a rebuild
    /// wipes the hot store mid-flight; a plain count must not mutate).
    public func operationalRecordCount() async throws -> Int {
        try await operationalStore.recordCount()
    }

    /// Appends before materializing; a retry reloads the canonical journal record, not actor-local state.
    public func remember(_ intent: RememberIntent) async throws -> MemoryRememberResponse {
        try Task.checkCancellation()
        let classification = try classifier.classify(intent)
        let privacy = MemoryPrivacyPolicy.effectivePrivacy(for: intent, classification: classification)
        if let existing = try await recordForIdempotencyKey(intent.idempotencyKey) {
            try Self.validateIdempotentReplay(intent: intent, classification: classification, existing: existing)
            return try await materialize(existing, warnings: classification.warnings + [
                "Idempotency key reused existing canonical memory.",
            ])
        }

        let memoryID = MemoryID(rawValue: await uuidProvider.makeUUID())
        let eventID = EventID(rawValue: await uuidProvider.makeUUID())
        let correlationID = await uuidProvider.makeUUID()
        let occurredAt = await clock.now()
        let checksum = Self.checksum(
            content: intent.content,
            kind: intent.kind,
            privacyLevel: privacy,
            tags: classification.tags,
            metadata: classification.metadata
        )
        let record = MemoryRecord(
            memoryID: memoryID,
            eventID: eventID,
            correlationID: correlationID,
            scope: intent.scope,
            source: intent.source,
            kind: intent.kind,
            privacyLevel: privacy,
            summary: classification.summary,
            content: intent.content.trimmingCharacters(in: .whitespacesAndNewlines),
            tags: classification.tags,
            metadata: classification.metadata,
            relatedContext: intent.relatedContext,
            checksum: checksum,
            createdAt: occurredAt
        )

        let envelope: EventEnvelope<CanonicalEventPayload> = EventEnvelope(
            id: eventID,
            correlationID: correlationID,
            occurredAt: occurredAt,
            source: EventSource(
                subsystem: intent.source.subsystem,
                actor: intent.source.actor,
                scope: intent.scope
            ),
            payload: CanonicalEventPayload.memoryRemembered(record.canonicalPayload)
        )

        try Task.checkCancellation()
        let appendReceipt: JournalAppendReceipt
        do {
            appendReceipt = try await journal.append(envelope, idempotencyKey: intent.idempotencyKey)
        } catch AndromedaRuntimeError.duplicateIdempotencyConflict {
            return try await recoverReplay(intent, classification: classification)
        }
        // A journal may report an idempotent append without throwing. Never project
        // the newly generated candidate when the journal retained a prior record.
        if !appendReceipt.inserted {
            return try await recoverReplay(intent, classification: classification)
        }

        return try await materialize(record, warnings: classification.warnings)
    }

    /// Resolves the append race from durable journal semantics and validates the complete normalized intent.
    private func recoverReplay(
        _ intent: RememberIntent,
        classification: MemoryClassification
    ) async throws -> MemoryRememberResponse {
        guard let existing = try await recordForIdempotencyKey(intent.idempotencyKey) else {
            throw AndromedaRuntimeError.invalidRuntimeRequest(
                "Canonical memory for the idempotency key could not be reloaded."
            )
        }
        try Self.validateIdempotentReplay(intent: intent, classification: classification, existing: existing)
        return try await materialize(existing, warnings: classification.warnings + [
            "Idempotency key reused existing canonical memory.",
        ])
    }

    /// Makes one attempt per configured projection, including on replay to repair interrupted delivery.
    /// Delivery is at least once; sinks must upsert by canonical identity. No receipt cache survives restart.
    private func materialize(_ canonicalRecord: MemoryRecord, warnings initialWarnings: [String]) async throws -> MemoryRememberResponse {
        try Task.checkCancellation()
        let record = MemoryPrivacyPolicy.reclassified(canonicalRecord)
        var warnings = initialWarnings
        var sinkReceipts: [MemoryWriteReceipt] = []

        do {
            try await operationalStore.upsert(record)
            sinkReceipts.append(
                MemoryWriteReceipt(
                    memoryID: record.memoryID,
                    sinkID: Self.operationalSinkID,
                    schemaVersion: Self.operationalSchemaVersion,
                    checksum: record.checksum,
                    status: .committed,
                    verification: .verified
                )
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            warnings.append("Operational store update failed; canonical memory retained for replay.")
            sinkReceipts.append(
                MemoryWriteReceipt(
                    memoryID: record.memoryID,
                    sinkID: Self.operationalSinkID,
                    schemaVersion: Self.operationalSchemaVersion,
                    checksum: record.checksum,
                    status: .retryableFailure,
                    verification: .failed
                )
            )
        }

        for sink in routingPolicy.sinks(for: record, availableSinks: projectionSinks) {
            try Task.checkCancellation()
            let receipt: MemoryWriteReceipt
            do {
                receipt = try await sink.write(record: record)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                warnings.append("Projection sink failed; canonical memory retained for replay.")
                receipt = MemoryWriteReceipt(
                    memoryID: record.memoryID,
                    sinkID: sink.sinkID,
                    schemaVersion: sink.schemaVersion,
                    checksum: record.checksum,
                    status: .retryableFailure,
                    verification: .failed
                )
            }
            try Task.checkCancellation()
            sinkReceipts.append(receipt)
            if receipt.status == .retryableFailure {
                if let retryQueue {
                    do {
                        try await retryQueue.enqueue(record: record, receipt: receipt)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        try Task.checkCancellation()
                        warnings.append("Projection retry could not be persisted; canonical replay is required.")
                    }
                } else {
                    warnings.append("Projection retry queue is unavailable; canonical replay is required.")
                }
            }
        }

        try Task.checkCancellation()
        return response(for: record, sinkReceipts: sinkReceipts, warnings: warnings)
    }

    /// Validates caller budgets before reading, then rechecks current privacy without mutating stored rows.
    public func recall(_ request: RecallRequest) async throws -> MemoryRecallResponse {
        try Task.checkCancellation()
        let query = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            throw AndromedaRuntimeError.invalidRecallQuery("Recall query must not be empty.")
        }
        guard request.resultLimit > 0 else {
            throw AndromedaRuntimeError.invalidRecallQuery("Recall result limit must be greater than zero.")
        }
        let recencyInterval = try Self.validatedRecencyInterval(days: request.recencyWindowDays)

        let allRecords = try await operationalStore.fetchAll()
        let now = await clock.now()
        var filtered: [MemoryRecord] = []
        for storedRecord in allRecords {
            try Task.checkCancellation()
            let record = MemoryPrivacyPolicy.reclassified(storedRecord)
            if scopeMatches(record.scope, requested: request.scope)
                && privacyAllows(record, requestedScope: request.scope, ceiling: request.privacyCeiling)
                && (request.kinds.isEmpty || request.kinds.contains(record.kind))
                && matchesRecency(record, interval: recencyInterval, now: now)
            {
                filtered.append(record)
            }
        }

        let ranked = filtered
            .map { record in
                MemoryRecallHit(
                    record: record,
                    score: Self.score(record: record, query: query, now: now),
                    provenance: MemoryProvenance(
                        eventID: record.eventID,
                        correlationID: record.correlationID,
                        checksum: record.checksum
                    )
                )
            }
            .filter { $0.score > 0 }
            .sorted {
                if $0.score == $1.score {
                    return $0.record.createdAt > $1.record.createdAt
                }
                return $0.score > $1.score
            }

        let hits = Array(ranked.prefix(request.resultLimit))
        let synthesizedContext = hits.isEmpty
            ? "No matching memory records were found for the requested scope."
            : hits.enumerated()
                .map { index, hit in
                    "\(index + 1). [\(hit.record.kind.rawValue)] \(hit.record.summary)"
                }
                .joined(separator: "\n")
        return MemoryRecallResponse(synthesizedContext: synthesizedContext, records: hits, warnings: [])
    }

    /// Reconciles append-only canonical records without clearing useful state before a failing or cancelled replay.
    /// This is a resumable upsert pass, not an atomic replacement or a purge of non-journal rows.
    public func rebuildOperationalStoreFromJournal() async throws -> Int {
        try Task.checkCancellation()
        let events = try await journal.replay(after: nil)
        try Task.checkCancellation()
        var restored = 0
        for event in events {
            try Task.checkCancellation()
            guard case .memoryRemembered(let payload) = event.envelope.payload else {
                continue
            }
            let canonicalRecord = payload.record(eventID: event.envelope.id, correlationID: event.envelope.correlationID)
            try await operationalStore.upsert(MemoryPrivacyPolicy.reclassified(canonicalRecord))
            restored += 1
        }
        try Task.checkCancellation()
        return restored
    }

    private func response(
        for record: MemoryRecord,
        sinkReceipts: [MemoryWriteReceipt],
        warnings: [String]
    ) -> MemoryRememberResponse {
        MemoryRememberResponse(
            memoryID: record.memoryID,
            eventID: record.eventID,
            correlationID: record.correlationID,
            sinkReceipts: sinkReceipts,
            verificationStatus: Self.aggregateVerificationStatus(from: sinkReceipts),
            warnings: warnings,
            retryStatus: sinkReceipts.contains(where: { $0.status == .retryableFailure }) ? .pending : .none
        )
    }

    /// Reads the authoritative journal on every lookup; an actor-local index would not prove restart recovery.
    private func recordForIdempotencyKey(_ key: IdempotencyKey) async throws -> MemoryRecord? {
        try Task.checkCancellation()
        let events = try await journal.replay(after: nil)
        try Task.checkCancellation()
        guard let persisted = events.first(where: { $0.idempotencyKey == key }) else {
            return nil
        }
        guard case .memoryRemembered(let payload) = persisted.envelope.payload else {
            throw AndromedaRuntimeError.invalidRuntimeRequest("Idempotency key belongs to a different event kind.")
        }
        return payload.record(
            eventID: persisted.envelope.id,
            correlationID: persisted.envelope.correlationID
        )
    }

    /// Rejects changes to persisted intent fields after normalization, including the effective privacy floor.
    /// Historical privacy is compared through current policy, never by rewriting canonical bytes/checksums.
    private static func validateIdempotentReplay(
        intent: RememberIntent,
        classification: MemoryClassification,
        existing: MemoryRecord
    ) throws {
        let trimmedContent = intent.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard existing.content == trimmedContent,
              existing.source == intent.source,
              existing.kind == intent.kind,
              MemoryPrivacyPolicy.effectivePrivacy(for: existing)
                == MemoryPrivacyPolicy.effectivePrivacy(for: intent, classification: classification),
              existing.scope == intent.scope,
              existing.tags == classification.tags,
              existing.metadata == classification.metadata,
              existing.relatedContext == intent.relatedContext
        else {
            throw AndromedaRuntimeError.invalidRuntimeRequest(
                "Idempotency key was reused with a different memory intent."
            )
        }
    }

    private func scopeMatches(_ recordScope: EventScope, requested: EventScope) -> Bool {
        if let projectID = requested.projectID, recordScope.projectID != projectID { return false }
        if let memoryID = requested.memoryID, recordScope.memoryID != memoryID { return false }
        if let repositoryID = requested.repositoryID, recordScope.repositoryID != repositoryID { return false }
        if let sessionID = requested.sessionID, recordScope.sessionID != sessionID { return false }
        if let checkpointID = requested.checkpointID, recordScope.checkpointID != checkpointID { return false }
        if let leaseID = requested.leaseID, recordScope.leaseID != leaseID { return false }
        if let environmentID = requested.environmentID, recordScope.environmentID != environmentID { return false }
        if let userID = requested.userID, recordScope.userID != userID { return false }
        if let teamID = requested.teamID, recordScope.teamID != teamID { return false }
        if let organizationID = requested.organizationID, recordScope.organizationID != organizationID { return false }
        return true
    }

    /// Requires a caller-selected ceiling plus owner scope; ingress must bind those scopes to authority.
    private func privacyAllows(
        _ record: MemoryRecord,
        requestedScope: EventScope,
        ceiling: PrivacyLevel
    ) -> Bool {
        guard record.privacyLevel <= ceiling else { return false }

        switch record.privacyLevel {
        case .public:
            return true
        case .project:
            if let recordProjectID = record.scope.projectID {
                return requestedScope.projectID == recordProjectID
            }
            return false
        case .private:
            if let sessionID = record.scope.sessionID, requestedScope.sessionID == sessionID {
                return true
            }
            if let userID = record.scope.userID, requestedScope.userID == userID {
                return true
            }
            return false
        case .internal:
            // Unlike ordinary private rows, every recorded owner dimension must be explicit and match.
            guard record.scope.sessionID != nil || record.scope.userID != nil else { return false }
            if let sessionID = record.scope.sessionID, requestedScope.sessionID != sessionID { return false }
            if let userID = record.scope.userID, requestedScope.userID != userID { return false }
            if let projectID = record.scope.projectID, requestedScope.projectID != projectID { return false }
            return true
        }
    }

    /// Rejects negative/excessive day counts before conversion or multiplication, including Int.max.
    private static func validatedRecencyInterval(days: Int?) throws -> TimeInterval? {
        guard let days else { return nil }
        guard (0...maximumRecencyWindowDays).contains(days) else {
            throw MemoryRecallValidationError.invalidRecencyWindow
        }
        return TimeInterval(days) * 86_400
    }

    /// Filters using an already validated finite interval; no caller-controlled integer arithmetic remains.
    private func matchesRecency(_ record: MemoryRecord, interval: TimeInterval?, now: Date) -> Bool {
        guard let interval else { return true }
        let cutoff = record.createdAt.addingTimeInterval(interval)
        return cutoff >= now
    }

    private static func aggregateVerificationStatus(from receipts: [MemoryWriteReceipt]) -> VerificationStatus {
        if receipts.contains(where: { $0.verification == .failed }) {
            return .failed
        }
        if receipts.contains(where: { $0.verification == .pending }) {
            return .pending
        }
        if receipts.allSatisfy({ $0.verification == .unsupported }) {
            return .unsupported
        }
        return .verified
    }

    private static func checksum(
        content: String,
        kind: MemoryKind,
        privacyLevel: PrivacyLevel,
        tags: [String],
        metadata: [String: String]
    ) -> String {
        let material = [
            content,
            kind.rawValue,
            privacyLevel.rawValue,
            tags.joined(separator: ","),
            metadata.keys.sorted().map { "\($0)=\(metadata[$0] ?? "")" }.joined(separator: ","),
        ].joined(separator: "|")
        let digest = SHA256.hash(data: Data(material.utf8))
        return "sha256:" + digest.hexLowercase
    }

    private static func score(record: MemoryRecord, query: String, now: Date) -> Double {
        let queryTerms = query
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
            .map(String.init)
        let haystack = [
            record.summary.lowercased(),
            record.content.lowercased(),
            record.tags.joined(separator: " ").lowercased(),
        ].joined(separator: " ")
        let matchCount = queryTerms.reduce(into: 0) { result, term in
            if haystack.contains(term) {
                result += 1
            }
        }
        // No lexical match means no hit — recency must never admit records on its own.
        guard matchCount > 0 else { return 0 }
        let ageDays = max(0, now.timeIntervalSince(record.createdAt) / 86_400)
        let recencyBonus = 1.0 / (1.0 + ageDays)
        return Double(matchCount) * 10.0 + recencyBonus
    }
}

extension MemoryRecord {
    var canonicalPayload: MemoryRememberedPayload {
        MemoryRememberedPayload(
            memoryID: memoryID,
            scope: scope,
            sourceSubsystem: source.subsystem,
            sourceActor: source.actor,
            sourceLabel: source.label,
            kind: kind.rawValue,
            privacyLevel: privacyLevel.rawValue,
            summary: summary,
            content: content,
            tags: tags,
            metadata: metadata,
            relatedContext: relatedContext,
            checksum: checksum,
            createdAt: createdAt
        )
    }
}

extension MemoryRememberedPayload {
    /// Reconstructs the canonical label without rewriting history; consumers apply the current policy view.
    fileprivate func record(eventID: EventID, correlationID: UUID) -> MemoryRecord {
        MemoryRecord(
            memoryID: memoryID,
            eventID: eventID,
            correlationID: correlationID,
            scope: scope,
            source: MemorySource(
                subsystem: sourceSubsystem,
                actor: sourceActor,
                label: sourceLabel
            ),
            kind: MemoryKind(rawValue: kind) ?? .note,
            privacyLevel: PrivacyLevel(rawValue: privacyLevel) ?? .private,
            summary: summary,
            content: content,
            tags: tags,
            metadata: metadata,
            relatedContext: relatedContext,
            checksum: checksum,
            createdAt: createdAt
        )
    }
}
