import CloudKit
import Foundation
import MemoryKit

private enum Command: String, CaseIterable { case offline, idle, upload, bulk, interrupt, resume, cleanup }

private enum ProbeError: Error {
    case usage
    case accountUnavailable(CKAccountStatus)
    case runAlreadySeeded
    case runNotSeeded
    case neverInterrupted
    case cleanupNotConfirmed
    case unreadableRecord
}

/// A copy of one iCloud record, written to disk before that record is deleted.
private struct RecordBackup: Codable {
    let id: String
    let metadataVersion: Int
    let createdAt: Date
    let narrative: String
    let visibility: String

    init(_ record: CKRecord) throws {
        guard let version = record["metadataVersion"] as? Int, let createdAt = record["createdAt"] as? Date,
              let narrative = record["narrative"] as? String, let visibility = record["visibility"] as? String else {
            throw ProbeError.unreadableRecord
        }
        id = record.recordID.recordName
        metadataVersion = version
        self.createdAt = createdAt
        self.narrative = narrative
        self.visibility = visibility
    }
}

private struct Check: Encodable {
    let name: String
    let passed: Bool
    var detail: String?
}

private struct Report: Encodable {
    let command: String
    let run: String
    let checks: [Check]
    var passed: Bool { !checks.isEmpty && checks.allSatisfy(\.passed) }

    enum CodingKeys: CodingKey { case command, run, passed, checks }
    /// Includes the computed verdict so a saved receipt stands on its own.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(command, forKey: .command)
        try container.encode(run, forKey: .run)
        try container.encode(passed, forKey: .passed)
        try container.encode(checks, forKey: .checks)
    }
}

/// Made-up memories covering each visibility, plus two that ask to be public but must stay local.
private enum Fixture: String, CaseIterable, Codable {
    case publicNote, friendsNote, privateNote, internalNote, publicWithCredential, publicWithCloakTag

    var visibility: String {
        switch self {
        case .publicNote, .publicWithCredential, .publicWithCloakTag: VisibilityClass.public.rawValue
        case .friendsNote: VisibilityClass.friends.rawValue
        case .privateNote: VisibilityClass.private.rawValue
        case .internalNote: VisibilityClass.internal.rawValue
        }
    }

    var mustUpload: Bool {
        switch self {
        case .publicNote, .friendsNote: true
        case .privateNote, .internalNote, .publicWithCredential, .publicWithCloakTag: false
        }
    }

    var tags: [String] { self == .publicWithCloakTag ? ["cloak"] : ["sync-probe"] }

    func narrative(run: String) -> String {
        let base = "Sync probe \(run) \(rawValue)"
        return self == .publicWithCredential ? base + " password=not-a-real-value" : base
    }
}

/// One run's store and record IDs, under a fixed directory that can never be the product store.
private struct Run {
    static let containerID = "iCloud.com.binarybros.andromeda.synctest"
    static let project = "probe-project-attribution"
    static let agent = "probe-agent-attribution"
    static let fields: Set<String> = ["metadataVersion", "createdAt", "narrative", "visibility"]

    let id: String
    let directory: URL

    init(id: String) throws {
        // Restricting the ID keeps it from escaping the probe's directory.
        guard id.wholeMatch(of: /[a-z0-9-]{4,40}/) != nil else { throw ProbeError.usage }
        self.id = id
        directory = URL.applicationSupportDirectory
            .appending(path: "com.binarybros.andromeda.synctest/runs/\(id)", directoryHint: .isDirectory)
    }

    /// Saves copies of the run's iCloud records under `legacy/`, without replacing an earlier backup.
    func backUp(_ records: [CKRecord]) throws {
        let folder = directory.appending(path: "legacy", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(records.map(RecordBackup.init))
        try data.write(to: folder.appending(path: "icloud-\(UUID().uuidString).json"), options: .withoutOverwriting)
    }

    private var manifestURL: URL { directory.appending(path: "manifest.json") }

    func openStore() throws -> SwiftDataContainer {
        try SwiftDataContainer.createOnDisk(at: directory.appending(path: "probe.store"))
    }

    func manifest() throws -> [Fixture: UUID] { try readManifest() }

    /// IDs of every memory this run seeded, whichever command seeded it.
    func seededIDs() throws -> [UUID] {
        if let bulk: [UUID] = try? readManifest() { return bulk }
        return Array(try manifest().values)
    }

    private func readManifest<Value: Decodable>() throws -> Value {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { throw ProbeError.runNotSeeded }
        return try JSONDecoder().decode(Value.self, from: Data(contentsOf: manifestURL))
    }

    private func createDirectory() throws {
        guard !FileManager.default.fileExists(atPath: directory.path) else { throw ProbeError.runAlreadySeeded }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Fills the store with numbered public memories.
    func seedBulk(count: Int) async throws {
        try createDirectory()
        let capture = CaptureService(container: try openStore())
        var ids: [UUID] = []
        for index in 0..<count {
            ids.append(try await capture.storeMemory(
                narrative: "Sync probe \(id) bulk \(index)", project: Self.project, agent: Self.agent,
                provenance: "probe://\(id)", visibility: VisibilityClass.public.rawValue
            ))
        }
        try JSONEncoder().encode(ids).write(to: manifestURL)
    }

    /// Seeds through the real capture path so classification is part of what's tested.
    func seed() async throws {
        try createDirectory()
        let capture = CaptureService(container: try openStore())
        var ids: [Fixture: UUID] = [:]
        for fixture in Fixture.allCases {
            ids[fixture] = try await capture.storeMemory(
                narrative: fixture.narrative(run: id), project: Self.project, agent: Self.agent,
                provenance: "probe://\(id)", visibility: fixture.visibility, tags: fixture.tags
            )
        }
        try JSONEncoder().encode(ids).write(to: manifestURL)
    }
}

/// Stands in for iCloud offline and records exactly what would have been sent.
private actor FakeDatabase: CloudKitDatabase {
    private(set) var saved: [CKRecord.ID: CKRecord] = [:]

    func save(_ record: CKRecord) async throws -> CKRecord {
        saved[record.recordID] = record
        return record
    }
    func record(for recordID: CKRecord.ID) async throws -> CKRecord {
        guard let record = saved[recordID] else { throw CKError(.unknownItem) }
        return record
    }
    func deleteRecord(withID recordID: CKRecord.ID) async throws -> CKRecord.ID {
        saved[recordID] = nil
        return recordID
    }
    func records(
        matching _: CKQuery, inZoneWith _: CKRecordZone.ID?,
        desiredKeys _: [CKRecord.FieldKey]?, resultsLimit _: Int
    ) async throws -> (
        matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?
    ) { ([], nil) }
}

/// Kills the process as soon as iCloud confirms the first group, like a crash halfway through a sync.
private struct CrashAfterFirstSave: CloudKitDatabase {
    let base: DeadlineCloudKitDatabase

    func modifyRecords(
        saving records: [CKRecord], deleting ids: [CKRecord.ID],
        savePolicy: CKModifyRecordsOperation.RecordSavePolicy, atomically: Bool
    ) async throws -> (
        saveResults: [CKRecord.ID: Result<CKRecord, any Error>],
        deleteResults: [CKRecord.ID: Result<Void, any Error>]
    ) {
        _ = try await base.modifyRecords(saving: records, deleting: ids, savePolicy: savePolicy, atomically: atomically)
        kill(getpid(), SIGKILL)
        throw ProbeError.neverInterrupted
    }
    func records(
        for ids: [CKRecord.ID], desiredKeys: [CKRecord.FieldKey]?
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
        try await base.records(for: ids, desiredKeys: desiredKeys)
    }
    func save(_ record: CKRecord) async throws -> CKRecord { try await base.save(record) }
    func record(for id: CKRecord.ID) async throws -> CKRecord { try await base.record(for: id) }
    func deleteRecord(withID id: CKRecord.ID) async throws -> CKRecord.ID { try await base.deleteRecord(withID: id) }
    func records(
        matching query: CKQuery, inZoneWith zone: CKRecordZone.ID?,
        desiredKeys: [CKRecord.FieldKey]?, resultsLimit: Int
    ) async throws -> (
        matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?
    ) {
        try await base.records(matching: query, inZoneWith: zone, desiredKeys: desiredKeys, resultsLimit: resultsLimit)
    }
}

@main
private struct Probe {
    /// One more than the old upload limit.
    private static let bulkCount = 1_001
    private static let interruptedCount = 200

    static func main() async {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            guard arguments.count >= 2, let command = Command(rawValue: arguments[0]) else { throw ProbeError.usage }
            let id = arguments[1]
            let confirmations = arguments.dropFirst(2)
            guard command == .cleanup || confirmations.isEmpty else { throw ProbeError.usage }
            let run = try Run(id: id)
            let checks: [Check] = switch command {
            case .offline: try await offline(run)
            case .idle: try await idle(run)
            case .upload: try await upload(run)
            case .bulk: try await bulk(run)
            case .interrupt: try await interrupt(run)
            case .resume: try await resume(run)
            case .cleanup: try await cleanup(run, confirmations: Array(confirmations))
            }
            let report = Report(command: command.rawValue, run: id, checks: checks)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: try encoder.encode(report), as: UTF8.self))
            exit(report.passed ? 0 : 1)
        } catch {
            let commands = Command.allCases.map(\.rawValue).joined(separator: "|")
            FileHandle.standardError.write(Data("probe stopped: \(error)\nusage: \(commands) <run-id>\n".utf8))
            exit(2)
        }
    }

    private static func offline(_ run: Run) async throws -> [Check] {
        try await run.seed()
        let database = FakeDatabase()
        return try await pushTwiceAndInspect(run, database: database)
    }

    /// SwiftData's own sync would create a zone here; with sync off nothing may appear.
    private static func idle(_ run: Run) async throws -> [Check] {
        let database = try await liveDatabase()
        _ = try run.manifest()
        let before = try await zoneNames(database)
        let store = try run.openStore()
        try await Task.sleep(for: .seconds(30))
        let rows = try await store.count()
        let after = try await zoneNames(database)
        return [
            Check(name: "store opened with every seeded memory", passed: rows == Fixture.allCases.count),
            zoneCheck(before, name: "no SwiftData zone before"),
            zoneCheck(after, name: "no SwiftData zone after 30 seconds"),
        ]
    }

    private static func upload(_ run: Run) async throws -> [Check] {
        let database = try await liveDatabase()
        _ = try run.manifest()
        var checks = try await pushTwiceAndInspect(run, database: DeadlineCloudKitDatabase(database))
        checks.append(zoneCheck(try await zoneNames(database), name: "no SwiftData zone after upload"))
        return checks
    }

    private static func bulk(_ run: Run) async throws -> [Check] {
        let database = DeadlineCloudKitDatabase(try await liveDatabase())
        try await run.seedBulk(count: bulkCount)
        let engine = engine(for: try run.openStore(), database: database)
        var checks: [Check] = []
        for (name, expected) in [
            ("first sync sends all \(bulkCount)", SyncResult.completed(uploaded: bulkCount, skippedVisibility: 0)),
            ("repeat sync sends none", .completed(uploaded: 0, unchanged: bulkCount, skippedVisibility: 0)),
        ] {
            let start = ContinuousClock.now
            let result = try await engine.sync()
            let took = (ContinuousClock.now - start).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))
            checks.append(Check(name: name, passed: result == expected, detail: "\(result) in \(took)"))
        }
        let present = try await presentCount(run, database: database)
        checks.append(Check(name: "iCloud holds all \(bulkCount)", passed: present == bulkCount, detail: "\(present)"))
        return checks
    }

    private static func interrupt(_ run: Run) async throws -> [Check] {
        let database = CrashAfterFirstSave(base: DeadlineCloudKitDatabase(try await liveDatabase()))
        try await run.seedBulk(count: interruptedCount)
        _ = try await engine(for: try run.openStore(), database: database).sync()
        throw ProbeError.neverInterrupted
    }

    /// Reopens the store that `interrupt` left behind and finishes its sync.
    private static func resume(_ run: Run) async throws -> [Check] {
        let database = DeadlineCloudKitDatabase(try await liveDatabase())
        let total = try run.seededIDs().count
        let before = try await presentCount(run, database: database)
        let store = try run.openStore()
        let result = try await engine(for: store, database: database).sync()
        let after = try await presentCount(run, database: database)
        let local = try await store.count()
        return [
            Check(name: "the interruption left a partial upload", passed: before > 0 && before < total, detail: "\(before)"),
            Check(
                name: "only the rest was sent",
                passed: result == .completed(uploaded: total - before, unchanged: before, skippedVisibility: 0),
                detail: "\(result)"
            ),
            Check(name: "iCloud holds all \(total)", passed: after == total, detail: "\(after)"),
            Check(name: "no local memory was lost", passed: local == total, detail: "\(local)"),
        ]
    }

    /// Deletes only record IDs written in this run's manifest, after the run ID is confirmed three times
    /// and every record still in iCloud has been copied to disk.
    private static func cleanup(_ run: Run, confirmations: [String]) async throws -> [Check] {
        guard confirmations == Array(repeating: run.id, count: 3) else { throw ProbeError.cleanupNotConfirmed }
        let database = DeadlineCloudKitDatabase(try await liveDatabase())
        var found: [CKRecord] = []
        for ids in try recordIDs(run) { found += try await present(ids, in: database) }
        if !found.isEmpty { try run.backUp(found) }
        for ids in try recordIDs(run) {
            _ = try await database.modifyRecords(
                saving: [], deleting: ids, savePolicy: .ifServerRecordUnchanged, atomically: false
            )
        }
        let remaining = try await presentCount(run, database: database)
        return [
            Check(name: "records backed up before deleting", passed: true, detail: "\(found.count)"),
            Check(name: "none of this run's records are in iCloud", passed: remaining == 0, detail: "\(remaining)"),
        ]
    }

    /// The run's record IDs in groups small enough for one request.
    private static func recordIDs(_ run: Run) throws -> [[CKRecord.ID]] {
        let ids = try run.seededIDs().map { CKRecord.ID(recordName: $0.uuidString) }
        return stride(from: 0, to: ids.count, by: 100).map { Array(ids[$0..<min($0 + 100, ids.count)]) }
    }

    /// Asks iCloud directly how many of the run's records it holds.
    private static func presentCount(_ run: Run, database: any CloudKitDatabase) async throws -> Int {
        var count = 0
        for ids in try recordIDs(run) { count += try await present(ids, in: database).count }
        return count
    }

    /// The records iCloud holds for these IDs. Anything but a definite "no such record" stops the probe.
    private static func present(_ ids: [CKRecord.ID], in database: any CloudKitDatabase) async throws -> [CKRecord] {
        try await database.records(for: ids, desiredKeys: nil).values.compactMap { result in
            do { return try result.get() } catch let error as CKError where error.code == .unknownItem { return nil }
        }
    }

    private static func engine(for store: SwiftDataContainer, database: any CloudKitDatabase) -> CloudKitSyncEngine {
        CloudKitSyncEngine(
            modelContainer: store.modelContainer, ckDatabase: database, deviceMonitor: SystemDeviceStateMonitor()
        )
    }

    private static func pushTwiceAndInspect(_ run: Run, database: any CloudKitDatabase) async throws -> [Check] {
        let store = try run.openStore()
        let before = try await store.fetchAll().sorted { $0.id.uuidString < $1.id.uuidString }
        let engine = engine(for: store, database: database)
        let shareable = Fixture.allCases.filter(\.mustUpload).count
        let skipped = Fixture.allCases.count - shareable
        var checks: [Check] = []
        for (name, expected) in [
            ("first sync", SyncResult.completed(uploaded: shareable, skippedVisibility: skipped)),
            ("repeat sync", .completed(uploaded: 0, unchanged: shareable, skippedVisibility: skipped)),
        ] {
            let result = try await engine.sync()
            checks.append(Check(name: "\(name) reports the right counts", passed: result == expected, detail: "\(result)"))
        }
        for (fixture, id) in try run.manifest().sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let record = try await fetch(CKRecord.ID(recordName: id.uuidString), from: database)
            guard fixture.mustUpload else {
                checks.append(Check(name: "\(fixture.rawValue) stayed local", passed: record == nil))
                continue
            }
            let clean = record.map { isExact($0, fixture: fixture, run: run) } ?? false
            checks.append(Check(
                name: "\(fixture.rawValue) uploaded with only the agreed fields", passed: clean,
                detail: record?.allKeys().sorted().joined(separator: ", ")
            ))
        }
        let after = try await store.fetchAll().sorted { $0.id.uuidString < $1.id.uuidString }
        checks.append(Check(name: "local memories unchanged", passed: before == after))
        return checks
    }

    private static func isExact(_ record: CKRecord, fixture: Fixture, run: Run) -> Bool {
        Set(record.allKeys()) == Run.fields
            && record.encryptedValues.allKeys().isEmpty
            && record["narrative"] as? String == fixture.narrative(run: run.id)
            && record["visibility"] as? String == fixture.visibility
    }

    /// Only a definite "no such record" counts as absent; any other error stops the probe.
    private static func fetch(_ id: CKRecord.ID, from database: any CloudKitDatabase) async throws -> CKRecord? {
        do { return try await database.record(for: id) } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    private static func liveDatabase() async throws -> CKDatabase {
        let container = CKContainer(identifier: Run.containerID)
        let status = try await container.accountStatus()
        guard status == .available else { throw ProbeError.accountUnavailable(status) }
        return container.privateCloudDatabase
    }

    private static func zoneNames(_ database: CKDatabase) async throws -> [String] {
        try await database.allRecordZones().map(\.zoneID.zoneName).sorted()
    }

    private static func zoneCheck(_ names: [String], name: String) -> Check {
        Check(
            name: name, passed: names.allSatisfy { $0 == CKRecordZone.ID.defaultZoneName },
            detail: names.joined(separator: ", ")
        )
    }
}
