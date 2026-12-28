import Foundation

public enum PrivateIngestionError: Error {
    case invalidProject, invalidSource, unsafeDirectory, sourceConflict
}

public struct IngestionReport: Codable, Sendable {
    public var added = 0
    public var unchanged = 0
}

/// Explicit local-only ingestion. Each immutable JSON record doubles as its ledger entry.
/// Never feeds the public projection or changes source visibility.
public struct PrivateIngestion: Sendable {
    private struct Record: Codable, Equatable {
        let project: String
        let conversationID: String
        let nodeID: String
        let role: String
        let text: String
        let visibility: String
    }

    public init() {}

    /// Store selected plain-text turns in an existing user-controlled local directory.
    /// Single writer only; changed source nodes fail rather than silently replacing evidence.
    public func ingest(_ preview: ConversationPreview, project: String, into root: URL) throws -> IngestionReport {
        guard !project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PrivateIngestionError.invalidProject
        }
        guard !preview.sourceID.isEmpty else { throw PrivateIngestionError.invalidSource }
        let fm = FileManager.default
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw PrivateIngestionError.unsafeDirectory
        }
        // Use a dedicated subdirectory; never interpret source IDs as path components.
        let directory = root.appendingPathComponent("andromeda-private-records", isDirectory: true)
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        }
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw PrivateIngestionError.unsafeDirectory
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var ledger: [String: Record] = [:]
        var totalBytes = 0
        // Length-prefix each component to avoid ambiguous concatenation.
        func key(_ r: Record) -> String {
            [r.project, r.conversationID, r.nodeID].map { "\($0.utf8.count):\($0)" }.joined()
        }
        for url in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) {
            guard url.pathExtension == "json" else { continue }
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, size >= 0, size <= 64 * 1024 * 1024,
                  totalBytes <= 256 * 1024 * 1024 - size else {
                throw PrivateIngestionError.unsafeDirectory
            }
            totalBytes += size
            let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: url))
            guard record.visibility == "private", ledger.updateValue(record, forKey: key(record)) == nil else {
                throw PrivateIngestionError.sourceConflict
            }
        }
        var pending: [Record] = []
        var report = IngestionReport()
        for turn in preview.turns {
            guard !turn.sourceID.isEmpty, ["user", "assistant"].contains(turn.role) else {
                throw PrivateIngestionError.invalidSource
            }
            let record = Record(project: project, conversationID: preview.sourceID, nodeID: turn.sourceID,
                                role: turn.role, text: turn.text, visibility: "private")
            let identity = key(record)
            if let existing = ledger[identity] {
                guard existing == record else { throw PrivateIngestionError.sourceConflict }
                report.unchanged += 1
            } else {
                ledger[identity] = record
                pending.append(record)
            }
        }
        let encoded = try pending.map { try encoder.encode($0) }
        for data in encoded {
            guard data.count <= 64 * 1024 * 1024, totalBytes <= 256 * 1024 * 1024 - data.count else {
                throw PrivateIngestionError.unsafeDirectory
            }
            totalBytes += data.count
        }
        for data in encoded {
            let url = directory.appendingPathComponent(UUID().uuidString.lowercased() + ".json")
            // Create with restrictive permissions where supported. Never overwrite.
            guard !fm.fileExists(atPath: url.path),
                  fm.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
            else { throw PrivateIngestionError.unsafeDirectory }
            report.added += 1
        }
        return report
    }
}
