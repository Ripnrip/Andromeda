import AndromedaDomain
import AndromedaMemory
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum MarkdownVaultProjectionError: Error, Sendable, Equatable {
    case writeFailed
    case temporaryCleanupFailed
    case payloadTooLarge
}

/// Replayable Markdown projection. First creation and replacement are separate atomic
/// filesystem operations. Only this call's uniquely named staging file is ever removed.
public actor MarkdownVaultProjection: MemoryProjectionSink {
    public nonisolated let sinkID = "memory.projection.markdown.vault"
    public nonisolated let schemaVersion = "memory.projection.markdown.v1"
    private let vaultDirectoryURL: URL
    public private(set) var temporaryCleanupFailures = 0

    /// Creates an explicitly scoped projection; directories are made on first write.
    public init(vaultDirectoryURL: URL) { self.vaultDirectoryURL = vaultDirectoryURL }

    /// Applies the agreed credential/cloak/internal floor to direct and routed callers.
    public nonisolated func accepts(_ record: MemoryRecord) -> Bool {
        MemoryPrivacyPolicy.isExportable(record)
    }

    /// Stages a complete note, then atomically links a first destination or replaces
    /// an existing one. No await occurs inside this actor-local filesystem transaction.
    public func write(record: MemoryRecord) async throws -> MemoryWriteReceipt {
        try Task.checkCancellation()
        guard accepts(record) else { return receipt(record, status: .skipped, verification: .unsupported) }
        guard record.content.utf8.count <= 256 * 1_024,
              record.summary.utf8.count <= 16 * 1_024, record.tags.count <= 256,
              record.tags.allSatisfy({ $0.utf8.count <= 1_024 }) else {
            throw MarkdownVaultProjectionError.payloadTooLarge
        }
        let manager = FileManager.default
        let filename = "\(record.memoryID.description).md"
        let destination = vaultDirectoryURL.appendingPathComponent(filename)
        let temporary = vaultDirectoryURL.appendingPathComponent(".tmp")
            .appendingPathComponent("\(filename).\(UUID().uuidString).tmp")
        var ownsTemporary = false
        do {
            try manager.createDirectory(at: temporary.deletingLastPathComponent(), withIntermediateDirectories: true)
            let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
            guard descriptor >= 0 else { throw MarkdownVaultProjectionError.writeFailed }
            ownsTemporary = true
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            do {
                try handle.write(contentsOf: Data(Self.renderMarkdown(for: record).utf8))
                try handle.synchronize()
                try handle.close()
            } catch {
                try? handle.close()
                throw error
            }
            try Task.checkCancellation()
            if manager.fileExists(atPath: destination.path) {
                let attributes = try destination.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard attributes.isRegularFile == true, attributes.isSymbolicLink != true else {
                    throw MarkdownVaultProjectionError.writeFailed
                }
                guard rename(temporary.path, destination.path) == 0 else {
                    throw MarkdownVaultProjectionError.writeFailed
                }
            } else {
                // A hard link atomically creates only an absent destination. A racing
                // destination or cross-volume staging fails, with no copy fallback.
                guard link(temporary.path, destination.path) == 0 else {
                    throw MarkdownVaultProjectionError.writeFailed
                }
            }
        } catch {
            do { if ownsTemporary { try removeOwnedTemporary(temporary) } }
            catch {
                temporaryCleanupFailures = min(temporaryCleanupFailures, Int.max - 1) + 1
                if Task.isCancelled { throw CancellationError() }
                throw MarkdownVaultProjectionError.temporaryCleanupFailed
            }
            if error is CancellationError { throw CancellationError() }
            throw MarkdownVaultProjectionError.writeFailed
        }
        do { if ownsTemporary { try removeOwnedTemporary(temporary) } }
        catch {
            temporaryCleanupFailures = min(temporaryCleanupFailures, Int.max - 1) + 1
            throw MarkdownVaultProjectionError.temporaryCleanupFailed
        }
        // No post-commit cancellation check falsely denies an accepted projection.
        return receipt(record, status: .committed, verification: .pending)
    }

    /// Removes exactly the staging file owned by this call, never another note or directory.
    private func removeOwnedTemporary(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    /// Keeps receipts finite and independent of filesystem diagnostics.
    private func receipt(
        _ record: MemoryRecord, status: MemoryWriteStatus, verification: VerificationStatus
    ) -> MemoryWriteReceipt {
        .init(memoryID: record.memoryID, sinkID: sinkID, schemaVersion: schemaVersion,
              checksum: record.checksum, status: status, verification: verification)
    }

    /// Keeps the v1 note representation unchanged; this fix changes publication, not schema.
    private static func renderMarkdown(for record: MemoryRecord) -> String {
        renderFrontMatter(for: record) + "\n" + renderBody(for: record)
    }

    /// Renders the existing front matter fields without adding a persisted contract.
    private static func renderFrontMatter(for record: MemoryRecord) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var lines = ["---", "id: \(record.memoryID.description)", "kind: \(record.kind.rawValue)",
                     "privacy: \(record.privacyLevel.rawValue)", "tags:"]
        for tag in record.tags { lines.append("  - \(tag)") }
        lines.append("created: \(formatter.string(from: record.createdAt))")
        lines.append("checksum: \(record.checksum)")
        lines.append("---")
        return lines.joined(separator: "\n")
    }

    /// Renders the existing human-readable body format, with no logging side effects.
    private static func renderBody(for record: MemoryRecord) -> String {
        var components = ["# \(record.summary)", "", record.content]
        if !record.tags.isEmpty { components += ["", record.tags.map { "#\($0)" }.joined(separator: " ")] }
        return components.joined(separator: "\n")
    }
}
