import CloudKit
import Foundation

/// A real CloudKit database whose requests give up after a set time. Left alone, CloudKit can hold a
/// request for days while a device is offline, which would leave a sync looking busy instead of failed.
public struct DeadlineCloudKitDatabase: CloudKitDatabase {
    private let database: CKDatabase
    private let requestTimeout: TimeInterval
    private let totalTimeout: TimeInterval

    public init(_ database: CKDatabase, requestTimeout: TimeInterval = 30, totalTimeout: TimeInterval = 120) {
        self.database = database
        self.requestTimeout = requestTimeout
        self.totalTimeout = totalTimeout
    }

    private var configuration: CKOperation.Configuration {
        let configuration = CKOperation.Configuration()
        configuration.qualityOfService = .userInitiated
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = totalTimeout
        return configuration
    }

    public func save(_ record: CKRecord) async throws -> CKRecord {
        try await database.configuredWith(configuration: configuration) { try await $0.save(record) }
    }

    public func record(for recordID: CKRecord.ID) async throws -> CKRecord {
        try await database.configuredWith(configuration: configuration) { try await $0.record(for: recordID) }
    }

    public func deleteRecord(withID recordID: CKRecord.ID) async throws -> CKRecord.ID {
        try await database.configuredWith(configuration: configuration) { try await $0.deleteRecord(withID: recordID) }
    }

    public func records(
        matching query: CKQuery, inZoneWith zoneID: CKRecordZone.ID?,
        desiredKeys: [CKRecord.FieldKey]?, resultsLimit: Int
    ) async throws -> (
        matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?
    ) {
        try await database.configuredWith(configuration: configuration) {
            try await $0.records(
                matching: query, inZoneWith: zoneID, desiredKeys: desiredKeys, resultsLimit: resultsLimit
            )
        }
    }

    public func records(
        for ids: [CKRecord.ID], desiredKeys: [CKRecord.FieldKey]?
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
        try await database.configuredWith(configuration: configuration) {
            try await $0.records(for: ids, desiredKeys: desiredKeys)
        }
    }

    public func modifyRecords(
        saving recordsToSave: [CKRecord], deleting recordIDsToDelete: [CKRecord.ID],
        savePolicy: CKModifyRecordsOperation.RecordSavePolicy, atomically: Bool
    ) async throws -> (
        saveResults: [CKRecord.ID: Result<CKRecord, any Error>],
        deleteResults: [CKRecord.ID: Result<Void, any Error>]
    ) {
        try await database.configuredWith(configuration: configuration) {
            try await $0.modifyRecords(
                saving: recordsToSave, deleting: recordIDsToDelete, savePolicy: savePolicy, atomically: atomically
            )
        }
    }
}
