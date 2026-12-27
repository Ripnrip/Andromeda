import Foundation

/// Explicitly reviewed projection input, not a second authoritative memory store.
public struct ReviewedMemory: Codable, Sendable {
    public let id: UUID
    public let project: String
    public let visibility: String
    public let narrative: String
    public let provenance: String
    public let relationships: [UUID]
    public init(id: UUID, project: String, visibility: String, narrative: String, provenance: String, relationships: [UUID] = []) {
        self.id = id
        self.project = project
        self.visibility = visibility
        self.narrative = narrative
        self.provenance = provenance
        self.relationships = relationships
    }
}

public enum VaultError: Error {
    case invalidScope, unsafeDestination, duplicateID, existingNoteConflict
}
public struct ExportReport: Codable, Sendable {
    public var written = 0
    public var unchanged = 0
    public var excluded = 0
}

/// A deliberately narrow, public-only, additive projection of reviewed records.
public struct VaultExporter: Sendable {
    public init() {}
    /// Export selected records without replacing an existing note.
    public func export(_ records: [ReviewedMemory], project: String, to root: URL) throws -> ExportReport {
        guard !project.isEmpty else { throw VaultError.invalidScope }
        let fm = FileManager.default
        let directory = root.appendingPathComponent("Andromeda-Generated", isDirectory: true)
        let selected = records.filter { $0.project == project && $0.visibility == "public" }
        guard Set(selected.map(\.id)).count == selected.count else { throw VaultError.duplicateID }
        let allowed = Set(selected.map(\.id))
        var report = ExportReport()
        report.excluded = records.count - selected.count
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        if (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw VaultError.unsafeDestination
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func quoted(_ text: String) throws -> String {
            String(decoding: try encoder.encode(text), as: UTF8.self)
        }
        var pending: [(URL, Data)] = []
        for record in selected.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            let id = record.id.uuidString.lowercased()
            let url = directory.appendingPathComponent(id + ".md")
            let links = Set(record.relationships).intersection(allowed).subtracting([record.id])
                .map { "[[Andromeda-Generated/" + $0.uuidString.lowercased() + "]]" }.sorted().joined(separator: "\n")
            let body = "---\nid: " + id + "\nproject: " + (try quoted(record.project))
                + "\nvisibility: public\nprovenance: " + (try quoted(record.provenance))
                + "\n---\n\n" + record.narrative + "\n\n## Connections\n" + links + "\n"
            let data = Data(body.utf8)
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                throw VaultError.unsafeDestination
            }
            if fm.fileExists(atPath: url.path) {
                guard try Data(contentsOf: url) == data else { throw VaultError.existingNoteConflict }
                report.unchanged += 1
            } else { pending.append((url, data)) }
        }
        for (url, data) in pending {
            try data.write(to: url, options: [.withoutOverwriting])
            report.written += 1
        }
        return report
    }
}
