import CloudKit
import XCTest
@testable import TripDataHub

final class TDHExportInboxValidatorTests: XCTestCase {
    func testReaderLimitMatchesSharedRawPDFContract() {
        XCTAssertEqual(TDHExportInboxValidator.maxReaderBytes, 512 * 1024)
    }

    func testValidPayload() throws {
        let payload = validPDF()
        let metadata = eligibleMetadata(payload: payload)
        let snapshot = snapshot(payload: payload)

        XCTAssertEqual(
            TDHExportInboxValidator.validatePayload(snapshot, expected: metadata),
            .valid(TDHExportInboxValidatedPayload(data: payload, metadata: metadata))
        )
    }

    func testMalformedRecordName() {
        let result = TDHExportInboxValidator.validateMetadata(
            snapshot(recordName: "not-an-inbox-record")
        )
        XCTAssertEqual(result, .malformed(reason: .malformedRecordName))
    }

    func testMissingAndInvalidProtocolVersion() {
        XCTAssertEqual(
            TDHExportInboxValidator.validateMetadata(snapshot(protocolVersion: .missing)),
            .malformed(reason: .missingProtocolVersion)
        )
        XCTAssertEqual(
            TDHExportInboxValidator.validateMetadata(snapshot(protocolVersion: .string("1"))),
            .malformed(reason: .invalidProtocolVersion)
        )
        XCTAssertEqual(
            TDHExportInboxValidator.validateMetadata(snapshot(protocolVersion: .int64(0))),
            .malformed(reason: .nonPositiveProtocolVersion)
        )
    }

    func testUnsupportedFutureProtocol() {
        XCTAssertEqual(
            TDHExportInboxValidator.validateMetadata(snapshot(protocolVersion: .int64(2))),
            .unsupportedFuture(protocolVersion: 2)
        )
    }

    func testWrongContentType() {
        XCTAssertEqual(
            TDHExportInboxValidator.validateMetadata(snapshot(contentType: .string("text/plain"))),
            .malformed(reason: .unsupportedContentType)
        )
    }

    func testMissingInvalidAndNonPositiveByteCount() {
        XCTAssertEqual(
            TDHExportInboxValidator.validateMetadata(snapshot(byteCount: .missing)),
            .malformed(reason: .missingByteCount)
        )
        XCTAssertEqual(
            TDHExportInboxValidator.validateMetadata(snapshot(byteCount: .string("20"))),
            .malformed(reason: .invalidByteCount)
        )
        XCTAssertEqual(
            TDHExportInboxValidator.validateMetadata(snapshot(byteCount: .int64(0))),
            .malformed(reason: .nonPositiveByteCount)
        )
    }

    func testExceedsReaderLimit() {
        XCTAssertEqual(
            TDHExportInboxValidator.validateMetadata(
                snapshot(byteCount: .int64(TDHExportInboxValidator.maxReaderBytes + 1))
            ),
            .exceedsReaderLimit(
                byteCount: TDHExportInboxValidator.maxReaderBytes + 1,
                limit: TDHExportInboxValidator.maxReaderBytes
            )
        )
    }

    func testPayloadCountMismatchIsTransferIntegrityFailure() {
        let payload = validPDF()
        let metadata = eligibleMetadata(payload: payload)
        let truncatedPayload = Data(payload.dropLast())
        let result = TDHExportInboxValidator.validatePayload(
            snapshot(
                recordName: metadata.recordID.recordName,
                byteCount: .int64(Int64(payload.count)),
                payload: truncatedPayload
            ),
            expected: metadata
        )
        XCTAssertEqual(result, .transferIntegrityFailure(reason: .payloadByteCountMismatch))
    }

    func testBadPDFSignatureIsMalformedWhenBytesAreComplete() {
        let payload = Data("NOTPD-synthetic\n%%EOF\n".utf8)
        let metadata = eligibleMetadata(payload: payload)
        XCTAssertEqual(
            TDHExportInboxValidator.validatePayload(snapshot(payload: payload), expected: metadata),
            .malformed(reason: .invalidPDFSignature)
        )
    }

    func testMissingPDFEndMarkerIsMalformedWhenBytesAreComplete() {
        let payload = Data("%PDF-1.7 synthetic without end marker".utf8)
        let metadata = eligibleMetadata(payload: payload)
        XCTAssertEqual(
            TDHExportInboxValidator.validatePayload(snapshot(payload: payload), expected: metadata),
            .malformed(reason: .missingPDFEndMarker)
        )
    }

    func testSHA256MismatchIsTransferIntegrityFailure() {
        let payload = validPDF()
        let metadata = eligibleMetadata(payload: payload)
        let wrongName = TDHExportInboxCloudKitContract.recordNamePrefix + String(repeating: "0", count: 64)
        let fetched = snapshot(recordName: wrongName, payload: payload)
        let expected = TDHExportInboxMetadataCandidate(
            recordID: fetched.recordID,
            creationDate: try! XCTUnwrap(fetched.creationDate),
            recordChangeTag: try! XCTUnwrap(fetched.recordChangeTag),
            byteCount: Int64(payload.count),
            protocolVersion: 1,
            contentType: "application/pdf"
        )
        XCTAssertEqual(
            TDHExportInboxValidator.validatePayload(fetched, expected: expected),
            .transferIntegrityFailure(reason: .payloadDigestMismatch)
        )
        XCTAssertNotEqual(expected.recordID, metadata.recordID)
    }

    func testMaximumSupportedProtocolVersionIsOne() {
        XCTAssertEqual(TDHExportInboxValidator.maxSupportedProtocolVersion, 1)
    }

    private func validPDF() -> Data {
        Data("%PDF-1.7\nsynthetic inbox test\n%%EOF\n".utf8)
    }

    private func eligibleMetadata(payload: Data) -> TDHExportInboxMetadataCandidate {
        let result = TDHExportInboxValidator.validateMetadata(snapshot(payload: payload))
        guard case .eligible(let candidate) = result else {
            XCTFail("Expected eligible metadata, got \(result)")
            fatalError("Invalid test fixture")
        }
        return candidate
    }

    private func snapshot(
        recordName: String? = nil,
        byteCount: TDHExportInboxRecordField? = nil,
        protocolVersion: TDHExportInboxRecordField = .int64(1),
        contentType: TDHExportInboxRecordField = .string("application/pdf"),
        payload: Data? = nil
    ) -> TDHExportInboxRecordSnapshot {
        let resolvedPayload = payload ?? validPDF()
        let recordID = CKRecord.ID(
            recordName: recordName ?? TDHExportInboxValidator.recordName(for: resolvedPayload),
            zoneID: TDHExportInboxCloudKitContract.zoneID
        )
        return TDHExportInboxRecordSnapshot(
            recordID: recordID,
            recordType: TDHExportInboxCloudKitContract.recordType,
            creationDate: Date(timeIntervalSince1970: 1_000),
            recordChangeTag: "change-tag-1",
            byteCount: byteCount ?? .int64(Int64(resolvedPayload.count)),
            protocolVersion: protocolVersion,
            contentType: contentType,
            payload: payload.map(TDHExportInboxRecordField.data) ?? .missing
        )
    }
}
