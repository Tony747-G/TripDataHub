import CloudKit

typealias TDHExportInboxRecordZoneChanges = (
    modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, Error>],
    deletions: [CKDatabase.RecordZoneChange.Deletion],
    changeToken: CKServerChangeToken,
    moreComing: Bool
)

/// Read-only CloudKit boundary for the M2A inbox consumer.
///
/// Deliberately exposes no generic operation, save, modify, or delete capability.
protocol TDHExportInboxCloudKitDatabase: Sendable {
    func recordZone(for zoneID: CKRecordZone.ID) async throws -> CKRecordZone

    func recordZoneChanges(
        inZoneWith zoneID: CKRecordZone.ID,
        since changeToken: CKServerChangeToken?,
        desiredKeys: [CKRecord.FieldKey]?,
        resultsLimit: Int?
    ) async throws -> TDHExportInboxRecordZoneChanges

    func records(
        for ids: [CKRecord.ID],
        desiredKeys: [CKRecord.FieldKey]?
    ) async throws -> [CKRecord.ID: Result<CKRecord, Error>]
}

extension CKDatabase: TDHExportInboxCloudKitDatabase {}
