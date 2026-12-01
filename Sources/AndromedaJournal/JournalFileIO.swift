import Foundation

/// Closed I/O categories suitable for diagnostics; never contain a URL or an underlying error.
public enum JournalIOOperation: String, Sendable, Equatable {
    case prepare
    case read
    case openAppend
    case seekAppend
    case synchronize
    case close
}

/// The last attempted append step, not evidence of how many bytes reached stable storage.
public enum JournalAppendStage: String, Sendable, Equatable, CaseIterable {
    case recordWrite
    case newlineWrite
    case synchronize
    case close
}

/// A write attempt may have changed storage even when the operating system reports failure.
public enum JournalFileIOFailure: Error, Sendable, Equatable {
    case unavailable(JournalIOOperation)
    case ambiguousAppend(JournalAppendStage)
    case readLimitExceeded
}

/// Fixed admission/read bounds, not a retention policy. Reaching a bound never removes history.
public enum JournalResourceLimits {
    public static let maximumFileBytes = 64 * 1_024 * 1_024
    public static let maximumRecordBytes = 1 * 1_024 * 1_024
    public static let maximumRecordCount = 100_000
}

/// Narrow synchronous effect seam. Implementations must honor the read bound and report every
/// post-write failure as ambiguous. Calls are actor-confined with no transaction suspension.
/// A single journal owner must exclusively own the file; this is not interprocess admission.
public protocol JournalFileIO: Sendable {
    /// Creates storage if absent without replacing, truncating or repairing an existing file.
    func prepare(at fileURL: URL) throws(JournalFileIOFailure)

    /// Reads at most the supplied positive byte budget, failing rather than returning a prefix.
    func read(at fileURL: URL, maximumBytes: Int) throws(JournalFileIOFailure) -> Data

    /// Writes JSON, then LF, synchronizes, and closes before returning an acknowledgement.
    func appendLine(_ record: Data, at fileURL: URL) throws(JournalFileIOFailure)

    /// Establishes a fresh synchronization barrier without changing any canonical bytes.
    func synchronize(at fileURL: URL) throws(JournalFileIOFailure)
}

/// Foundation I/O with finite errors, bounded reads and a synchronized append acknowledgement.
public struct FoundationJournalFileIO: JournalFileIO {
    /// Constructs the stateless adapter; all handles are scoped to individual calls.
    public init() {}

    /// Preserves existing bytes and reports directory/file creation failures without raw diagnostics.
    public func prepare(at fileURL: URL) throws(JournalFileIOFailure) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                guard FileManager.default.createFile(atPath: fileURL.path, contents: nil) else {
                    throw JournalFileIOFailure.unavailable(.prepare)
                }
            }
        } catch {
            throw .unavailable(.prepare)
        }
    }

    /// Uses bounded chunks and a one-byte overflow probe; never reads the entire unbounded file.
    public func read(at fileURL: URL, maximumBytes: Int) throws(JournalFileIOFailure) -> Data {
        guard maximumBytes > 0, maximumBytes <= JournalResourceLimits.maximumFileBytes else {
            throw .readLimitExceeded
        }
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: fileURL)
        } catch {
            throw .unavailable(.read)
        }
        var closed = false
        // On an earlier read failure, close is cleanup only; the primary finite failure wins.
        defer { if !closed { try? handle.close() } }
        var result = Data()
        while result.count <= maximumBytes {
            let chunk: Data
            do {
                chunk = try handle.read(upToCount: min(64 * 1_024, maximumBytes - result.count + 1)) ?? Data()
            } catch {
                throw .unavailable(.read)
            }
            if chunk.isEmpty {
                do {
                    try handle.close()
                    closed = true
                } catch {
                    throw .unavailable(.close)
                }
                return result
            }
            guard chunk.count <= maximumBytes - result.count else { throw .readLimitExceeded }
            result.append(chunk)
        }
        throw .readLimitExceeded
    }

    /// A pre-write open/seek failure is retryable; every failure after starting a write is ambiguous.
    public func appendLine(_ record: Data, at fileURL: URL) throws(JournalFileIOFailure) {
        let handle: FileHandle
        do {
            handle = try FileHandle(forWritingTo: fileURL)
        } catch {
            throw .unavailable(.openAppend)
        }
        var closed = false
        // A failed attempt still releases its owned handle; cleanup cannot negate ambiguity.
        defer { if !closed { try? handle.close() } }
        do {
            try handle.seekToEnd()
        } catch {
            throw .unavailable(.seekAppend)
        }
        do {
            try handle.write(contentsOf: record)
        } catch {
            throw .ambiguousAppend(.recordWrite)
        }
        do {
            try handle.write(contentsOf: Data([0x0A]))
        } catch {
            throw .ambiguousAppend(.newlineWrite)
        }
        do {
            try handle.synchronize()
        } catch {
            throw .ambiguousAppend(.synchronize)
        }
        do {
            try handle.close()
            closed = true
        } catch {
            throw .ambiguousAppend(.close)
        }
    }

    /// Synchronizes an already validated snapshot; callers must retain exclusive file ownership.
    public func synchronize(at fileURL: URL) throws(JournalFileIOFailure) {
        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            var closed = false
            defer { if !closed { try? handle.close() } }
            try handle.synchronize()
            try handle.close()
            closed = true
        } catch {
            throw .unavailable(.synchronize)
        }
    }
}
