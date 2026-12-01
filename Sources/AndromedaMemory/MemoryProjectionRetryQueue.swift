import Foundation

/// Allows canonical memory writes to hand failed projection receipts to recovery
/// without depending on the projection implementation or a particular backend.
public protocol MemoryProjectionRetryQueue: Sendable {
    /// Normal return explicitly acknowledges synchronized pending recovery, including
    /// deduplication against an already synchronized pending identity. A failed or
    /// ambiguous append must throw a finite error, never report attempted I/O as durable.
    /// Cancellation before commit propagates; implementations must not negate a
    /// successfully acknowledged commit by checking cancellation after it.
    ///
    /// Pending replay attempts may be deduplicated by memory/sink/checksum. This is
    /// not a success ledger: delivery remains at least once, and a lost sink or queue
    /// acknowledgement can cause redelivery. Canonical identity remains unchanged.
    /// Retry must resolve trustworthy current canonical policy and call sink acceptance
    /// again; an old queued snapshot is not continuing consent. Missing authority must
    /// retain work with an observable blocked outcome, never export unconditionally.
    func enqueue(record: MemoryRecord, receipt: MemoryWriteReceipt) async throws
}
