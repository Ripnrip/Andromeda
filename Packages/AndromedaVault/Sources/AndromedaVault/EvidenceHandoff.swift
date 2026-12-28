import Foundation

/// A private evidence index, not a synthesized summary or an authorization to act.
public enum EvidenceHandoff {
    private struct Record: Decodable {
        let project: String
        let conversationID: String
        let nodeID: String
        let role: String
        let visibility: String
    }

    /// Produce a Markdown draft containing references only, without transcript text.
    public static func render(project: String, from root: URL) throws -> String {
        guard !project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PrivateIngestionError.invalidProject
        }
        let fm = FileManager.default
        let directory = root.appendingPathComponent("andromeda-private-records", isDirectory: true)
        for folder in [root, directory] {
            let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw PrivateIngestionError.unsafeDirectory
            }
        }
        var references: [String] = []
        var identities = Set<[String]>()
        for url in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) {
            guard url.pathExtension == "json" else { continue }
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, size <= 64 * 1024 * 1024,
                  UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil else {
                throw PrivateIngestionError.unsafeDirectory
            }
            let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: url))
            guard record.visibility == "private" else { throw PrivateIngestionError.sourceConflict }
            guard record.project == project else { continue }
            guard identities.insert([record.conversationID, record.nodeID]).inserted else {
                throw PrivateIngestionError.sourceConflict
            }
            references.append("- `andromeda-private-records/" + url.lastPathComponent + "`")
        }
        return HandoffTemplate.render() + "\n\n## Private evidence index\n\n"
            + "References are relative to the private ingestion root, not the vault. "
            + "They are unordered and do not imply relevance or verified facts. Do not share this index.\n\n"
            + references.sorted().joined(separator: "\n") + "\n"
    }
}
