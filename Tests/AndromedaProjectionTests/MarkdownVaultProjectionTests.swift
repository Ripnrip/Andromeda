import AndromedaDomain
import AndromedaMemory
import Foundation
import Testing

@testable import AndromedaProjections

@Suite("AndromedaProjections.MarkdownVaultProjection")
struct MarkdownVaultProjectionTests {
    /// A scratch directory initially has no destination. Preserve all original v1
    /// representation assertions while exercising the actual first-create branch.
    @Test("writes Obsidian-compatible front matter and body")
    func frontMatterAndBody() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let projection = MarkdownVaultProjection(vaultDirectoryURL: directory)
        let record = makeRecord(privacy: .project, tags: ["runtime", "journal"])

        _ = try await projection.write(record: record)

        let fileURL = directory.appendingPathComponent("\(record.memoryID.description).md")
        let contents = try String(contentsOf: fileURL, encoding: .utf8)

        #expect(contents.contains("---"))
        #expect(contents.contains("id: \(record.memoryID.description)"))
        #expect(contents.contains("kind: \(record.kind.rawValue)"))
        #expect(contents.contains("privacy: project"))
        #expect(contents.contains("- runtime"))
        #expect(contents.contains("- journal"))
        #expect(contents.contains("checksum: \(record.checksum)"))
        #expect(contents.contains("# \(record.summary)"))
        #expect(contents.contains(record.content))
        #expect(contents.contains("#runtime #journal"))
    }

    /// Acceptance itself must reject private records; direct-write coverage below
    /// separately ensures the caller cannot bypass this predicate.
    @Test("rejects private memories")
    func privateMemoryRejected() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let projection = MarkdownVaultProjection(vaultDirectoryURL: directory)
        let record = makeRecord(privacy: .private)

        #expect(projection.accepts(record) == false)
    }

    /// Reopening a scratch file is not installed acceptance or power-loss durability.
    /// This regression verifies complete first-write bytes and owned-temp cleanup.
    @Test("writes atomically so the destination file is never partial")
    func atomicWrite() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let projection = MarkdownVaultProjection(vaultDirectoryURL: directory)
        let record = makeRecord(privacy: .project)

        _ = try await projection.write(record: record)

        let fileURL = directory.appendingPathComponent("\(record.memoryID.description).md")
        let tempDirectory = directory.appendingPathComponent(".tmp")

        #expect(FileManager.default.fileExists(atPath: fileURL.path))
        let contents = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(contents.hasPrefix("---"))
        #expect(!contents.contains("\0"))

        // The temp directory may exist but must not contain stale temp files.
        if FileManager.default.fileExists(atPath: tempDirectory.path) {
            let temps = try FileManager.default.contentsOfDirectory(atPath: tempDirectory.path)
            #expect(temps.isEmpty)
        }
    }

    /// A second full note with the same canonical ID takes the replacement branch;
    /// the final bytes contain only the new body, and no staged file remains.
    @Test func existingDestinationIsReplacedOnReplay() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let projection = MarkdownVaultProjection(vaultDirectoryURL: directory)
        let first = makeRecord(privacy: .project)
        let second = makeRecord(privacy: .project, content: "Replacement fixture body.")
        _ = try await projection.write(record: first)
        _ = try await projection.write(record: second)
        let destination = directory.appendingPathComponent("\(first.memoryID.description).md")
        let text = try String(contentsOf: destination, encoding: .utf8)
        #expect(text.contains(second.content))
        #expect(!text.contains(first.content))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent(".tmp").path).isEmpty)
    }

    /// A non-file destination fails after staging. Cleanup must remove the owned
    /// staging file only; unrelated temp content and the existing directory survive.
    @Test func failedPublicationCleansOnlyOwnedTemporary() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let projection = MarkdownVaultProjection(vaultDirectoryURL: directory)
        let item = makeRecord(privacy: .project)
        let destination = directory.appendingPathComponent("\(item.memoryID.description).md")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let sentinel = destination.appendingPathComponent("sentinel.txt")
        try Data("preserve fixture".utf8).write(to: sentinel)
        let staging = directory.appendingPathComponent(".tmp")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let unrelated = staging.appendingPathComponent("not-owned.tmp")
        try Data("unrelated fixture".utf8).write(to: unrelated)
        await #expect(throws: MarkdownVaultProjectionError.writeFailed) { try await projection.write(record: item) }
        #expect(try String(contentsOf: sentinel, encoding: .utf8) == "preserve fixture")
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == ["not-owned.tmp"])
        #expect(await projection.temporaryCleanupFailures == 0)
    }

    /// Private, internal and cloak-bearing direct calls must return skipped before
    /// making a staging directory or publishing any note in the selected scratch root.
    @Test func directWriteCannotBypassPrivacy() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let projection = MarkdownVaultProjection(vaultDirectoryURL: directory)
        for item in [makeRecord(privacy: .private), makeRecord(privacy: .internal),
                     makeRecord(privacy: .public, tags: ["cloak"])] {
            #expect(try await projection.write(record: item).status == .skipped)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    /// Self-cancellation occurs before entering the sink, with no timing assumptions.
    /// No filesystem mutation may occur, and cancellation must remain distinguishable.
    @Test func preCancelledWriteLeavesScratchUntouched() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let projection = MarkdownVaultProjection(vaultDirectoryURL: directory)
        let item = makeRecord(privacy: .project)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await projection.write(record: item)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    /// Uses synthetic canonical IDs and preserves the original v1 fixture representation.
    private func makeRecord(
        privacy: PrivacyLevel, tags: [String] = ["test"],
        content: String = "The vault projection must write complete files only."
    ) -> MemoryRecord {
        MemoryRecord(
            memoryID: MemoryID(rawValue: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1")!),
            eventID: EventID(rawValue: UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1")!),
            correlationID: UUID(uuidString: "cccccccc-cccc-cccc-cccc-ccccccccccc1")!,
            scope: EventScope(
                projectID: ProjectID(rawValue: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!),
                sessionID: SessionID(rawValue: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!)
            ),
            source: MemorySource(subsystem: "tests", actor: "projection", label: "markdown"),
            kind: .decision,
            privacyLevel: privacy,
            summary: "Atomic write decision",
            content: content,
            tags: tags,
            metadata: ["area": "vault"],
            relatedContext: [:],
            checksum: "sha256:abc123",
            createdAt: Date(timeIntervalSince1970: 1_722_000_000)
        )
    }

    /// Each test owns only its UUID-scoped scratch root and removes it on completion.
    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
