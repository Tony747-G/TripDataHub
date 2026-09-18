import CloudKit
import CryptoKit
import Foundation

enum TDHExportInboxCloudKitContract {
    static let containerIdentifier = "iCloud.com.sfune.TimelineSchedule"
    static let zoneName = "TDHExport"
    static let recordType = "TDHExportInbox"
    static let recordNamePrefix = "tdh-inbox-1-"

    enum Field {
        static let payload = "payload"
        static let byteCount = "byteCount"
        static let protocolVersion = "protocolVersion"
        static let contentType = "contentType"
    }

    static var zoneID: CKRecordZone.ID {
        CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
    }
}

enum TDHExportInboxRecordField: Equatable, Sendable {
    case missing
    case invalid
    case int64(Int64)
    case string(String)
    case data(Data)
}

struct TDHExportInboxRecordSnapshot: Sendable {
    let recordID: CKRecord.ID
    let recordType: String
    let creationDate: Date?
    let recordChangeTag: String?
    let byteCount: TDHExportInboxRecordField
    let protocolVersion: TDHExportInboxRecordField
    let contentType: TDHExportInboxRecordField
    let payload: TDHExportInboxRecordField

    init(
        recordID: CKRecord.ID,
        recordType: String,
        creationDate: Date?,
        recordChangeTag: String?,
        byteCount: TDHExportInboxRecordField,
        protocolVersion: TDHExportInboxRecordField,
        contentType: TDHExportInboxRecordField,
        payload: TDHExportInboxRecordField = .missing
    ) {
        self.recordID = recordID
        self.recordType = recordType
        self.creationDate = creationDate
        self.recordChangeTag = recordChangeTag
        self.byteCount = byteCount
        self.protocolVersion = protocolVersion
        self.contentType = contentType
        self.payload = payload
    }

    init(record: CKRecord) {
        self.init(
            recordID: record.recordID,
            recordType: record.recordType,
            creationDate: record.creationDate,
            recordChangeTag: record.recordChangeTag,
            byteCount: Self.decodeInt64(record[TDHExportInboxCloudKitContract.Field.byteCount]),
            protocolVersion: Self.decodeInt64(record[TDHExportInboxCloudKitContract.Field.protocolVersion]),
            contentType: Self.decodeString(record[TDHExportInboxCloudKitContract.Field.contentType]),
            payload: Self.decodeData(record[TDHExportInboxCloudKitContract.Field.payload])
        )
    }

    private static func decodeInt64(_ value: CKRecordValue?) -> TDHExportInboxRecordField {
        guard let value else { return .missing }
        if let integer = value as? Int64 {
            return .int64(integer)
        }
        if let number = value as? NSNumber {
            let doubleValue = number.doubleValue
            let integerValue = number.int64Value
            guard doubleValue.isFinite, doubleValue == Double(integerValue) else {
                return .invalid
            }
            return .int64(integerValue)
        }
        return .invalid
    }

    private static func decodeString(_ value: CKRecordValue?) -> TDHExportInboxRecordField {
        guard let value else { return .missing }
        guard let string = value as? String else { return .invalid }
        return .string(string)
    }

    private static func decodeData(_ value: CKRecordValue?) -> TDHExportInboxRecordField {
        guard let value else { return .missing }
        guard let data = value as? Data else { return .invalid }
        return .data(data)
    }
}

struct TDHExportInboxMetadataCandidate: Equatable, Sendable {
    let recordID: CKRecord.ID
    let creationDate: Date
    let recordChangeTag: String
    let byteCount: Int64
    let protocolVersion: Int64
    let contentType: String
}

enum TDHExportInboxMalformedReason: String, Equatable, Sendable {
    case missingSystemMetadata
    case wrongRecordType
    case wrongRecordZone
    case malformedRecordName
    case missingProtocolVersion
    case invalidProtocolVersion
    case nonPositiveProtocolVersion
    case missingContentType
    case invalidContentType
    case unsupportedContentType
    case missingByteCount
    case invalidByteCount
    case nonPositiveByteCount
    case missingPayload
    case invalidPayload
    case invalidPDFSignature
    case missingPDFEndMarker
}

enum TDHExportInboxTransferIntegrityFailureReason: String, Equatable, Sendable {
    case metadataChangedDuringFetch
    case payloadByteCountMismatch
    case payloadDigestMismatch
}

enum TDHExportInboxMetadataValidationOutcome: Equatable, Sendable {
    case eligible(TDHExportInboxMetadataCandidate)
    case malformed(reason: TDHExportInboxMalformedReason)
    case unsupportedFuture(protocolVersion: Int64)
    case exceedsReaderLimit(byteCount: Int64, limit: Int64)
}

struct TDHExportInboxValidatedPayload: Equatable, Sendable {
    let data: Data
    let metadata: TDHExportInboxMetadataCandidate
}

enum TDHExportInboxValidationOutcome: Equatable, Sendable {
    case valid(TDHExportInboxValidatedPayload)
    case malformed(reason: TDHExportInboxMalformedReason)
    case unsupportedFuture(protocolVersion: Int64)
    case exceedsReaderLimit(byteCount: Int64, limit: Int64)
    case transferIntegrityFailure(reason: TDHExportInboxTransferIntegrityFailureReason)
}

enum TDHExportInboxValidator {
    static let maxSupportedProtocolVersion: Int64 = 1
    // End-to-end raw TDHExportInbox PDF payload contract; the producer rejects larger payloads.
    static let maxReaderBytes: Int64 = 512 * 1024
    static let pdfEndMarkerSearchBytes = 1_024

    static func validateMetadata(
        _ snapshot: TDHExportInboxRecordSnapshot
    ) -> TDHExportInboxMetadataValidationOutcome {
        guard snapshot.recordType == TDHExportInboxCloudKitContract.recordType else {
            return .malformed(reason: .wrongRecordType)
        }
        guard snapshot.recordID.zoneID == TDHExportInboxCloudKitContract.zoneID else {
            return .malformed(reason: .wrongRecordZone)
        }
        guard recordDigest(from: snapshot.recordID.recordName) != nil else {
            return .malformed(reason: .malformedRecordName)
        }
        guard let creationDate = snapshot.creationDate,
              let recordChangeTag = snapshot.recordChangeTag,
              !recordChangeTag.isEmpty else {
            return .malformed(reason: .missingSystemMetadata)
        }

        let protocolVersion: Int64
        switch snapshot.protocolVersion {
        case .missing:
            return .malformed(reason: .missingProtocolVersion)
        case .invalid, .string, .data:
            return .malformed(reason: .invalidProtocolVersion)
        case .int64(let value):
            guard value > 0 else {
                return .malformed(reason: .nonPositiveProtocolVersion)
            }
            protocolVersion = value
        }
        guard protocolVersion <= maxSupportedProtocolVersion else {
            return .unsupportedFuture(protocolVersion: protocolVersion)
        }

        let contentType: String
        switch snapshot.contentType {
        case .missing:
            return .malformed(reason: .missingContentType)
        case .invalid, .int64, .data:
            return .malformed(reason: .invalidContentType)
        case .string(let value):
            contentType = value
        }
        guard contentType == "application/pdf" else {
            return .malformed(reason: .unsupportedContentType)
        }

        let byteCount: Int64
        switch snapshot.byteCount {
        case .missing:
            return .malformed(reason: .missingByteCount)
        case .invalid, .string, .data:
            return .malformed(reason: .invalidByteCount)
        case .int64(let value):
            guard value > 0 else {
                return .malformed(reason: .nonPositiveByteCount)
            }
            byteCount = value
        }
        guard byteCount <= maxReaderBytes else {
            return .exceedsReaderLimit(byteCount: byteCount, limit: maxReaderBytes)
        }

        return .eligible(
            TDHExportInboxMetadataCandidate(
                recordID: snapshot.recordID,
                creationDate: creationDate,
                recordChangeTag: recordChangeTag,
                byteCount: byteCount,
                protocolVersion: protocolVersion,
                contentType: contentType
            )
        )
    }

    static func validatePayload(
        _ snapshot: TDHExportInboxRecordSnapshot,
        expected expectedMetadata: TDHExportInboxMetadataCandidate
    ) -> TDHExportInboxValidationOutcome {
        let currentMetadata: TDHExportInboxMetadataCandidate
        switch validateMetadata(snapshot) {
        case .eligible(let candidate):
            currentMetadata = candidate
        case .malformed(let reason):
            return .malformed(reason: reason)
        case .unsupportedFuture(let protocolVersion):
            return .unsupportedFuture(protocolVersion: protocolVersion)
        case .exceedsReaderLimit(let byteCount, let limit):
            return .exceedsReaderLimit(byteCount: byteCount, limit: limit)
        }

        guard currentMetadata == expectedMetadata else {
            return .transferIntegrityFailure(reason: .metadataChangedDuringFetch)
        }

        let payload: Data
        switch snapshot.payload {
        case .missing:
            return .malformed(reason: .missingPayload)
        case .invalid, .int64, .string:
            return .malformed(reason: .invalidPayload)
        case .data(let value):
            payload = value
        }

        guard payload.count == Int(currentMetadata.byteCount) else {
            return .transferIntegrityFailure(reason: .payloadByteCountMismatch)
        }
        guard payload.starts(with: Data("%PDF-".utf8)) else {
            return .malformed(reason: .invalidPDFSignature)
        }

        let trailingByteCount = min(payload.count, pdfEndMarkerSearchBytes)
        let trailingBytes = payload.suffix(trailingByteCount)
        guard trailingBytes.range(of: Data("%%EOF".utf8)) != nil else {
            return .malformed(reason: .missingPDFEndMarker)
        }

        let digest = fingerprint(for: payload)
        guard recordDigest(from: currentMetadata.recordID.recordName) == digest else {
            return .transferIntegrityFailure(reason: .payloadDigestMismatch)
        }

        return .valid(TDHExportInboxValidatedPayload(data: payload, metadata: currentMetadata))
    }

    static func fingerprint(for payload: Data) -> String {
        SHA256.hash(data: payload)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func recordName(for payload: Data) -> String {
        TDHExportInboxCloudKitContract.recordNamePrefix + fingerprint(for: payload)
    }

    private static func recordDigest(from recordName: String) -> String? {
        guard recordName.hasPrefix(TDHExportInboxCloudKitContract.recordNamePrefix) else {
            return nil
        }
        let digest = String(recordName.dropFirst(TDHExportInboxCloudKitContract.recordNamePrefix.count))
        guard digest.count == 64,
              digest.allSatisfy({ $0.isNumber || ("a"..."f").contains(String($0)) }) else {
            return nil
        }
        return digest
    }
}
