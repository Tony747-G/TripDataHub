import CloudKit
import CryptoKit
import Foundation

enum TDHExportInboxDeleteOutcome: Equatable, Sendable {
    case deleted
    case alreadyGone
    case zoneGone(code: String)
    case accountMismatch
    case retryable(code: String, retryAfter: TimeInterval?)
    case failed(code: String)

    var isTerminalSuccess: Bool {
        switch self {
        case .deleted, .alreadyGone, .zoneGone:
            return true
        case .accountMismatch, .retryable, .failed:
            return false
        }
    }
}

protocol TDHExportInboxDeleting: Sendable {
    func currentAccountIdentityDigest() async -> String?
    func delete(_ entry: TDHExportInboxCleanupEntry) async -> TDHExportInboxDeleteOutcome
}

struct TDHExportInboxDeleteClient: TDHExportInboxDeleting {
    private let accountRecordName: @Sendable () async throws -> String
    private let deleteRecord: @Sendable (CKRecord.ID) async throws -> Void

    init() {
        accountRecordName = {
            let container = CKContainer(
                identifier: TDHExportInboxCloudKitContract.containerIdentifier
            )
            guard try await container.accountStatus() == .available else {
                throw CKError(.notAuthenticated)
            }
            return try await container.userRecordID().recordName
        }
        deleteRecord = { recordID in
            let container = CKContainer(
                identifier: TDHExportInboxCloudKitContract.containerIdentifier
            )
            _ = try await container.privateCloudDatabase.deleteRecord(withID: recordID)
        }
    }

    init(container: CKContainer) {
        accountRecordName = {
            guard try await container.accountStatus() == .available else {
                throw CKError(.notAuthenticated)
            }
            return try await container.userRecordID().recordName
        }
        deleteRecord = { recordID in
            _ = try await container.privateCloudDatabase.deleteRecord(withID: recordID)
        }
    }

    init(
        accountRecordName: @escaping @Sendable () async throws -> String,
        deleteRecord: @escaping @Sendable (CKRecord.ID) async throws -> Void
    ) {
        self.accountRecordName = accountRecordName
        self.deleteRecord = deleteRecord
    }

    func currentAccountIdentityDigest() async -> String? {
        guard let recordName = try? await accountRecordName() else { return nil }
        return Self.digest(recordName)
    }

    func delete(_ entry: TDHExportInboxCleanupEntry) async -> TDHExportInboxDeleteOutcome {
        guard let currentDigest = await currentAccountIdentityDigest() else {
            return .retryable(code: "account_unavailable", retryAfter: nil)
        }
        guard currentDigest == entry.accountIdentityDigest else {
            return .accountMismatch
        }
        let recordID = CKRecord.ID(
            recordName: entry.recordName,
            zoneID: CKRecordZone.ID(zoneName: entry.zoneName, ownerName: CKCurrentUserDefaultName)
        )
        do {
            try await deleteRecord(recordID)
            return .deleted
        } catch let error as CKError {
            switch error.code {
            case .unknownItem:
                return .alreadyGone
            case .zoneNotFound, .userDeletedZone:
                return .zoneGone(code: Self.codeName(error.code))
            case .networkFailure, .networkUnavailable, .serviceUnavailable,
                 .requestRateLimited, .zoneBusy:
                let retryAfter = (error.userInfo[CKErrorRetryAfterKey] as? NSNumber)?.doubleValue
                return .retryable(code: Self.codeName(error.code), retryAfter: retryAfter)
            default:
                return .failed(code: Self.codeName(error.code))
            }
        } catch {
            return .failed(code: String(describing: type(of: error)))
        }
    }

    static func digest(_ recordName: String) -> String {
        SHA256.hash(data: Data(recordName.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func codeName(_ code: CKError.Code) -> String {
        switch code {
        case .unknownItem: "unknownItem"
        case .zoneNotFound: "zoneNotFound"
        case .userDeletedZone: "userDeletedZone"
        case .networkFailure: "networkFailure"
        case .networkUnavailable: "networkUnavailable"
        case .serviceUnavailable: "serviceUnavailable"
        case .requestRateLimited: "requestRateLimited"
        case .zoneBusy: "zoneBusy"
        default: "ck_\(code.rawValue)"
        }
    }
}
