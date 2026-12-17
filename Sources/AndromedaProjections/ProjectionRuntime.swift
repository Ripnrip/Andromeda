import AndromedaDomain
import AndromedaMemory
import Foundation
import OSLog

/// Finite reasons why retained work was not exported. No payload enters telemetry.
public enum ProjectionRetryBlock: String, Sendable, Equatable {
    case missingSink, ambiguousSink, currentPolicyUnavailable, currentRecordUnavailable
    case currentRecordChanged, policyResolverFailed, privacyRestricted, sinkRejected
    case attemptsExhausted, backoff, receiptMismatch
}

public enum ProjectionRetryDisposition: Sendable, Equatable {
    case committed
    case retryableFailure
    case sinkSkipped
    case blocked(ProjectionRetryBlock)
    case deadlineReached
}

/// A per-item result, including blocked/skipped items that remain pending.
/// Identity-bearing results are returned to the operator, never emitted as telemetry.
public struct ProjectionRetryOutcome: Sendable, Equatable {
    public let memoryID: MemoryID
    public let sinkID: String
    public let oldReceipt: MemoryWriteReceipt
    public let newReceipt: MemoryWriteReceipt
    public let disposition: ProjectionRetryDisposition

    /// Preserves the existing receipt API while exposing retained/blocked delivery.
    public init(
        memoryID: MemoryID, sinkID: String, oldReceipt: MemoryWriteReceipt,
        newReceipt: MemoryWriteReceipt, disposition: ProjectionRetryDisposition = .committed
    ) {
        self.memoryID = memoryID
        self.sinkID = sinkID
        self.oldReceipt = oldReceipt
        self.newReceipt = newReceipt
        self.disposition = disposition
    }
}

public enum ProjectionRetryError: Error, Sendable, Equatable {
    case invalidPolicy
    case deadlineExceeded
}

/// Bounded policy; no background sleeper or hidden retry loop is created.
public struct ProjectionRetryPolicy: Sendable, Equatable {
    public let maximumAttempts: Int
    public let batchSize: Int
    public let deadlineSeconds: TimeInterval
    public let initialBackoffSeconds: TimeInterval
    public let maximumBackoffSeconds: TimeInterval

    /// Defaults are conservative; validate again at the actual drain entry boundary.
    public init(
        maximumAttempts: Int = 5, batchSize: Int = 64, deadlineSeconds: TimeInterval = 30,
        initialBackoffSeconds: TimeInterval = 5, maximumBackoffSeconds: TimeInterval = 3_600
    ) {
        self.maximumAttempts = maximumAttempts
        self.batchSize = batchSize
        self.deadlineSeconds = deadlineSeconds
        self.initialBackoffSeconds = initialBackoffSeconds
        self.maximumBackoffSeconds = maximumBackoffSeconds
    }

    /// Rejects non-finite, negative, excessive and internally inconsistent budgets.
    fileprivate func validate() throws {
        guard (1...100).contains(maximumAttempts), (1...256).contains(batchSize),
              deadlineSeconds.isFinite, deadlineSeconds > 0, deadlineSeconds <= 300,
              initialBackoffSeconds.isFinite, initialBackoffSeconds >= 1,
              maximumBackoffSeconds.isFinite, maximumBackoffSeconds >= initialBackoffSeconds,
              maximumBackoffSeconds <= 86_400 else { throw ProjectionRetryError.invalidPolicy }
    }

    /// Saturates exponential growth without overflowing persisted attempt counts.
    fileprivate func backoff(after attempts: Int) -> TimeInterval {
        min(maximumBackoffSeconds, initialBackoffSeconds * pow(2, Double(min(max(attempts, 0), 30))))
    }
}

/// Counts and categories only: safe for a structured logging/metrics adapter.
public struct ProjectionRetryTelemetry: Sendable, Equatable {
    public enum State: String, Sendable { case completed, batchLimited, deadlineReached, cancelled, failed, busy }
    public let state: State
    public let considered: Int
    public let attempted: Int
    public let committed: Int
    public let retained: Int
}

/// In-memory operation evidence, not a durable receipt or a snapshot of the entire backlog.
public struct ProjectionRetryPass: Sendable, Equatable {
    public let outcomes: [ProjectionRetryOutcome]
    public let summary: ProjectionRetryTelemetry
}

/// Owns at-least-once projection recovery. An absent trusted current-record resolver
/// fails closed; a queued payload is never treated as continuing export consent.
public actor ProjectionRuntime: MemoryProjectionRetryQueue {
    public typealias CurrentMemoryResolver = @Sendable (MemoryID) async throws -> MemoryRecord?
    private let sinks: [any MemoryProjectionSink]
    private let queue: DurableRetryQueue
    private let currentRecord: CurrentMemoryResolver?
    private let policy: ProjectionRetryPolicy
    private let now: @Sendable () -> Date
    private let uptime: @Sendable () -> TimeInterval
    private let telemetry: @Sendable (ProjectionRetryTelemetry) -> Void
    private static let logger = Logger(subsystem: "AndromedaProjections", category: "retry")
    private var nextBatchOffset = 0
    public private(set) var lastDrain: ProjectionRetryTelemetry?

    /// The composition root must inject a trustworthy canonical/current-policy resolver.
    /// Default nil deliberately preserves construction compatibility, not old unsafe export.
    public init(
        sinks: [any MemoryProjectionSink], queue: DurableRetryQueue,
        currentRecord: CurrentMemoryResolver? = nil, policy: ProjectionRetryPolicy = .init(),
        now: @escaping @Sendable () -> Date = { Date() },
        uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        telemetry: @escaping @Sendable (ProjectionRetryTelemetry) -> Void = { _ in }
    ) {
        self.sinks = sinks
        self.queue = queue
        self.currentRecord = currentRecord
        self.policy = policy
        self.now = now
        self.uptime = uptime
        self.telemetry = telemetry
    }

    /// Protocol compatibility: normal return acknowledges synchronized pending recovery.
    public func enqueue(record: MemoryRecord, receipt: MemoryWriteReceipt) async throws {
        _ = try await enqueueAcknowledged(record: record, receipt: receipt)
    }

    /// Exposes an explicit synchronized/deduplicated acknowledgement to direct callers.
    public func enqueueAcknowledged(
        record: MemoryRecord, receipt: MemoryWriteReceipt
    ) async throws -> RetryEnqueueAcknowledgement {
        try Task.checkCancellation()
        return try await queue.enqueue(.init(memoryRecord: record, receipt: receipt, enqueuedAt: now()))
    }

    /// Processes at most one bounded batch under an exclusive queue-level lease. A
    /// concurrent drain gets a finite busy error, never overlapping sink side effects.
    /// Deadlines require cooperative injected sinks/resolvers: structured scope waits
    /// for cancelled children rather than leaking unowned work to fake hard termination.
    public func retryPending() async throws -> [ProjectionRetryOutcome] {
        try await retryPendingPass().outcomes
    }

    /// Binds operation counts to their own outcomes; lastDrain is advisory status only.
    /// Retained counts cover considered entries, not unprocessed/new concurrent admissions.
    public func retryPendingPass() async throws -> ProjectionRetryPass {
        try Task.checkCancellation()
        try policy.validate()
        let token: UUID
        do { token = try await queue.beginDrain() }
        catch DurableRetryQueueError.drainInProgress {
            emit(state: .busy, considered: 0, attempted: 0, committed: 0)
            throw DurableRetryQueueError.drainInProgress
        }
        var outcomes: [ProjectionRetryOutcome] = []
        var attempted = 0
        var committed = 0
        do {
            let start = uptime()
            guard start.isFinite else { throw ProjectionRetryError.invalidPolicy }
            let deadline = start + policy.deadlineSeconds
            let pending = try await queue.pendingEntries()
            var deadlineReached = false
            let offset = nextBatchOffset % max(pending.count, 1)
            let indexes = (0..<min(policy.batchSize, pending.count)).map { (offset + $0) % pending.count }
            nextBatchOffset = (offset + indexes.count) % max(pending.count, 1)
            for index in indexes {
                let entry = pending[index]
                try Task.checkCancellation()
                guard remaining(until: deadline) > 0 else { deadlineReached = true; break }
                if entry.attempts >= policy.maximumAttempts {
                    outcomes.append(outcome(entry, .blocked(.attemptsExhausted)))
                    continue
                }
                let currentTime = now()
                guard currentTime.timeIntervalSince1970.isFinite else { throw ProjectionRetryError.invalidPolicy }
                if entry.nextAttemptAt > currentTime {
                    outcomes.append(outcome(entry, .blocked(.backoff)))
                    continue
                }
                let matches = sinks.filter { $0.sinkID == entry.receipt.sinkID }
                guard matches.count == 1, let sink = matches.first else {
                    outcomes.append(outcome(entry, .blocked(matches.isEmpty ? .missingSink : .ambiguousSink)))
                    continue
                }
                guard let currentRecord else {
                    outcomes.append(outcome(entry, .blocked(.currentPolicyUnavailable)))
                    continue
                }
                let resolved: MemoryRecord?
                do {
                    resolved = try await Self.withDeadline(seconds: remaining(until: deadline)) {
                        try await currentRecord(entry.memoryRecord.memoryID)
                    }
                } catch is CancellationError { throw CancellationError() }
                catch ProjectionRetryError.deadlineExceeded {
                    outcomes.append(outcome(entry, .deadlineReached))
                    deadlineReached = true
                    break
                } catch {
                    try Task.checkCancellation()
                    outcomes.append(outcome(entry, .blocked(.policyResolverFailed)))
                    continue
                }
                try Task.checkCancellation()
                guard let record = resolved else {
                    outcomes.append(outcome(entry, .blocked(.currentRecordUnavailable)))
                    continue
                }
                guard record.memoryID == entry.memoryRecord.memoryID,
                      record.eventID == entry.memoryRecord.eventID,
                      record.checksum == entry.memoryRecord.checksum else {
                    outcomes.append(outcome(entry, .blocked(.currentRecordChanged)))
                    continue
                }
                guard MemoryPrivacyPolicy.isExportable(record) else {
                    outcomes.append(outcome(entry, .blocked(.privacyRestricted)))
                    continue
                }
                guard sink.accepts(record) else {
                    outcomes.append(outcome(entry, .blocked(.sinkRejected)))
                    continue
                }
                guard remaining(until: deadline) > 0 else { deadlineReached = true; break }
                let reserved = try await queue.reserveAttempt(
                    entry, nextAttemptAt: currentTime.addingTimeInterval(policy.backoff(after: entry.attempts))
                )
                try Task.checkCancellation()
                let seconds = remaining(until: deadline)
                guard seconds > 0 else { deadlineReached = true; break }
                attempted += 1
                let receipt: MemoryWriteReceipt
                do {
                    receipt = try await Self.withDeadline(seconds: seconds) {
                        try Task.checkCancellation()
                        return try await sink.write(record: record)
                    }
                } catch is CancellationError { throw CancellationError() }
                catch ProjectionRetryError.deadlineExceeded {
                    outcomes.append(outcome(entry, .deadlineReached))
                    deadlineReached = true
                    break
                } catch {
                    try Task.checkCancellation()
                    let failure = MemoryWriteReceipt(
                        memoryID: record.memoryID, sinkID: sink.sinkID, schemaVersion: sink.schemaVersion,
                        checksum: record.checksum, status: .retryableFailure, verification: .failed
                    )
                    try await queue.retain(reserved, receipt: failure)
                    outcomes.append(outcome(entry, .retryableFailure, receipt: failure))
                    continue
                }
                // Cancellation after a possibly accepted sink write retains the item:
                // redelivery is safer than pretending an unacknowledged item committed.
                try Task.checkCancellation()
                guard receipt.memoryID == record.memoryID, receipt.sinkID == sink.sinkID,
                      receipt.checksum == record.checksum, receipt.schemaVersion == sink.schemaVersion else {
                    outcomes.append(outcome(entry, .blocked(.receiptMismatch)))
                    continue
                }
                switch receipt.status {
                case .committed:
                    try await queue.acknowledge(reserved)
                    committed += 1
                    outcomes.append(outcome(entry, .committed, receipt: receipt))
                case .retryableFailure:
                    try await queue.retain(reserved, receipt: receipt)
                    outcomes.append(outcome(entry, .retryableFailure, receipt: receipt))
                case .skipped:
                    try await queue.retain(reserved, receipt: receipt)
                    outcomes.append(outcome(entry, .sinkSkipped, receipt: receipt))
                }
            }
            await queue.endDrain(token)
            let summary = emit(
                state: deadlineReached ? .deadlineReached : (pending.count > policy.batchSize ? .batchLimited : .completed),
                considered: outcomes.count, attempted: attempted, committed: committed
            )
            return ProjectionRetryPass(outcomes: outcomes, summary: summary)
        } catch {
            await queue.endDrain(token)
            emit(state: error is CancellationError ? .cancelled : .failed,
                 considered: outcomes.count, attempted: attempted, committed: committed)
            throw error
        }
    }

    /// Reports pending state without delivering or reconciling anything.
    public func pendingCount() async throws -> Int { try await queue.pendingEntries().count }

    /// Builds a typed result while keeping original receipts on blocked paths.
    private func outcome(
        _ entry: DurableRetryQueue.Entry, _ disposition: ProjectionRetryDisposition,
        receipt: MemoryWriteReceipt? = nil
    ) -> ProjectionRetryOutcome {
        .init(memoryID: entry.memoryRecord.memoryID, sinkID: entry.receipt.sinkID,
              oldReceipt: entry.receipt, newReceipt: receipt ?? entry.receipt, disposition: disposition)
    }

    /// Invalid clock observations exhaust the budget instead of extending it indefinitely.
    private func remaining(until deadline: TimeInterval) -> TimeInterval {
        let current = uptime()
        guard current.isFinite, current <= deadline else { return 0 }
        return min(policy.deadlineSeconds, deadline - current)
    }

    /// Publishes bounded counts and categories only; never IDs, errors, or payloads.
    @discardableResult
    private func emit(state: ProjectionRetryTelemetry.State, considered: Int, attempted: Int,
                      committed: Int) -> ProjectionRetryTelemetry {
        let event = ProjectionRetryTelemetry(
            state: state, considered: considered, attempted: attempted, committed: committed,
            retained: max(0, considered - committed)
        )
        lastDrain = event
        telemetry(event)
        Self.logger.info("Projection retry state=\(state.rawValue, privacy: .public) considered=\(considered) attempted=\(attempted) committed=\(committed)")
        return event
    }

    /// Races one cooperative operation against the remaining budget. Both children are
    /// cancelled and joined on every exit; no detached or fire-and-forget delivery exists.
    private nonisolated static func withDeadline<Value: Sendable>(
        seconds: TimeInterval, operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        guard seconds.isFinite, seconds > 0, seconds <= 300 else { throw ProjectionRetryError.deadlineExceeded }
        return try await withThrowingTaskGroup(of: Value.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw ProjectionRetryError.deadlineExceeded
            }
            defer { group.cancelAll() }
            guard let value = try await group.next() else { throw ProjectionRetryError.deadlineExceeded }
            return value
        }
    }
}
