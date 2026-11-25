import CloudKit
import XCTest
@testable import TripDataHub

final class TDHExportInboxCleanupStoreTests: XCTestCase {
    func testPersistenceDedupeAndStableOrdering() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("committed-v1.json")
        let store = TDHExportInboxCleanupStore(fileURL: url)
        let second = entry(record: "record-b", zone: "zone-b", digest: "b")
        let first = entry(record: "record-a", zone: "zone-a", digest: "a")

        try await store.insert(second)
        try await store.insert(first)
        try await store.insert(first)

        let values = try await store.entries()
        XCTAssertEqual(values, [first, second])
        XCTAssertNoThrow(try JSONDecoder().decode(
            [TDHExportInboxCleanupEntry].self,
            from: Data(contentsOf: url)
        ))
    }

    func testRemovePersistsAcrossStoreInstances() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("committed-v1.json")
        let value = entry(record: "record", zone: "zone", digest: "digest")
        let firstStore = TDHExportInboxCleanupStore(fileURL: url)
        try await firstStore.insert(value)
        try await firstStore.remove(value)

        let values = try await TDHExportInboxCleanupStore(fileURL: url).entries()
        XCTAssertEqual(values, [])
    }

    private func entry(record: String, zone: String, digest: String) -> TDHExportInboxCleanupEntry {
        TDHExportInboxCleanupEntry(
            recordName: record,
            zoneName: zone,
            accountIdentityDigest: digest
        )
    }
}

final class TDHExportInboxDeleteClientTests: XCTestCase {
    func testFullDigestIsStableSHA256() {
        let digest = TDHExportInboxDeleteClient.digest("account-record")
        XCTAssertEqual(digest.count, 64)
        XCTAssertEqual(digest, TDHExportInboxDeleteClient.digest("account-record"))
        XCTAssertNotEqual(digest, TDHExportInboxDeleteClient.digest("other-account"))
    }

    func testMatchingDigestDeletesExactRecord() async {
        let recorder = DeleteRecorder()
        let digest = TDHExportInboxDeleteClient.digest("account")
        let client = TDHExportInboxDeleteClient(
            accountRecordName: { "account" },
            deleteRecord: { await recorder.record($0) }
        )

        let outcome = await client.delete(entry(digest: digest))
        XCTAssertEqual(outcome, .deleted)
        let deleted = await recorder.ids
        XCTAssertEqual(deleted.first?.recordName, "record-name")
        XCTAssertEqual(deleted.first?.zoneID.zoneName, "zone-name")
    }

    func testAccountMismatchDoesNotDelete() async {
        let recorder = DeleteRecorder()
        let client = TDHExportInboxDeleteClient(
            accountRecordName: { "other" },
            deleteRecord: { await recorder.record($0) }
        )

        let outcome = await client.delete(entry(digest: "not-the-current-digest"))
        let ids = await recorder.ids
        XCTAssertEqual(outcome, .accountMismatch)
        XCTAssertTrue(ids.isEmpty)
    }

    func testUnknownItemIsTerminalSuccess() async {
        let client = throwingClient(code: .unknownItem)
        let outcome = await client.delete(entry(digest: digest))
        XCTAssertEqual(outcome, .alreadyGone)
    }

    func testZoneMissingAndUserDeletedZoneAreTerminalZoneGone() async {
        for code in [CKError.Code.zoneNotFound, .userDeletedZone] {
            guard case .zoneGone = await throwingClient(code: code).delete(entry(digest: digest)) else {
                return XCTFail("Expected zoneGone for \(code)")
            }
        }
    }

    func testRateLimitIsRetryableAndPreservesRetryAfter() async {
        let error = NSError(
            domain: CKError.errorDomain,
            code: CKError.Code.requestRateLimited.rawValue,
            userInfo: [CKErrorRetryAfterKey: 7.5]
        )
        let client = TDHExportInboxDeleteClient(
            accountRecordName: { "account" },
            deleteRecord: { _ in throw CKError(_nsError: error) }
        )
        let outcome = await client.delete(entry(digest: digest))
        XCTAssertEqual(outcome, .retryable(code: "requestRateLimited", retryAfter: 7.5))
    }

    private var digest: String { TDHExportInboxDeleteClient.digest("account") }

    private func entry(digest: String) -> TDHExportInboxCleanupEntry {
        TDHExportInboxCleanupEntry(
            recordName: "record-name",
            zoneName: "zone-name",
            accountIdentityDigest: digest
        )
    }

    private func throwingClient(code: CKError.Code) -> TDHExportInboxDeleteClient {
        TDHExportInboxDeleteClient(
            accountRecordName: { "account" },
            deleteRecord: { _ in throw CKError(code) }
        )
    }
}

private actor DeleteRecorder {
    private(set) var ids: [CKRecord.ID] = []
    func record(_ id: CKRecord.ID) { ids.append(id) }
}

final class TDHExportInboxCanonicalIdentityTests: XCTestCase {
    func testScheduledDepartureWinsAcrossActualDateBoundary() throws {
        let first = payload(
            startUTC: "2026-07-02T12:00:00Z",
            stdUTC: "2026-07-01T06:00:00Z",
            staUTC: "2026-07-01T10:00:00Z"
        )
        let second = payload(
            startUTC: "2026-08-15T12:00:00Z",
            stdUTC: "2026-07-01T06:00:00Z",
            staUTC: "2026-07-01T10:00:00Z"
        )
        XCTAssertEqual(
            try AppViewModel.strictScheduledCrewAccessTripKey(payload: first, domicile: "ANC"),
            try AppViewModel.strictScheduledCrewAccessTripKey(payload: second, domicile: "ANC")
        )
    }

    func testScheduledArrivalIsFallbackWhenDepartureMissing() throws {
        let value = payload(
            startUTC: "2026-08-15T12:00:00Z",
            stdUTC: nil,
            staUTC: "2026-07-01T10:00:00Z"
        )
        XCTAssertFalse(
            try AppViewModel.strictScheduledCrewAccessTripKey(payload: value, domicile: "ANC").isEmpty
        )
    }

    func testMissingScheduledIdentityFailsClosed() {
        XCTAssertThrowsError(
            try AppViewModel.strictScheduledCrewAccessTripKey(
                payload: payload(startUTC: "2026-07-01T06:00:00Z", stdUTC: nil, staUTC: nil),
                domicile: "ANC"
            )
        )
    }

    func testExplicitScheduledHistoryAcceptsOnTimeActualsAcrossSchemaVersions() throws {
        for schemaVersion in [1, 2] {
            let onTime = payload(
                schemaVersion: schemaVersion,
                startUTC: "2026-07-01T06:00:00Z",
                stdUTC: "2026-07-01T06:00:00Z",
                staUTC: "2026-07-01T10:00:00Z",
                atdUTC: "2026-07-01T06:00:00Z",
                ataUTC: "2026-07-01T10:00:00Z"
            )
            let scheduledOnly = payload(
                schemaVersion: schemaVersion,
                startUTC: "2026-07-01T06:00:00Z",
                stdUTC: "2026-07-01T06:00:00Z",
                staUTC: "2026-07-01T10:00:00Z"
            )
            XCTAssertEqual(
                try AppViewModel.strictScheduledCrewAccessTripKey(payload: onTime, domicile: "ANC"),
                try AppViewModel.strictScheduledCrewAccessTripKey(payload: scheduledOnly, domicile: "ANC")
            )
        }
    }

    func testScheduledIdentityDoesNotDependOnEitherActualEndpoint() throws {
        let departureEqualsATA = payload(
            startUTC: "2026-07-01T06:00:00Z",
            stdUTC: "2026-07-01T10:00:00Z",
            staUTC: nil,
            ataUTC: "2026-07-01T10:00:00Z"
        )
        let arrivalEqualsATD = payload(
            startUTC: "2026-07-01T06:00:00Z",
            stdUTC: nil,
            staUTC: "2026-07-01T06:00:00Z",
            atdUTC: "2026-07-01T06:00:00Z"
        )

        XCTAssertEqual(try AppViewModel.strictScheduledCrewAccessTripKey(
            payload: departureEqualsATA,
            domicile: "ANC"
        ), "2604:123")
        XCTAssertEqual(try AppViewModel.strictScheduledCrewAccessTripKey(
            payload: arrivalEqualsATD,
            domicile: "ANC"
        ), "2604:123")
        XCTAssertThrowsError(try AppViewModel.strictScheduledCrewAccessTripKey(
            payload: payload(
                startUTC: "2026-07-01T06:00:00Z",
                stdUTC: nil,
                staUTC: nil,
                atdUTC: "2026-07-01T06:00:00Z",
                ataUTC: "2026-07-01T10:00:00Z"
            ),
            domicile: "ANC"
        ), "Actual equality must not authorize an identity fallback")
    }

    func testOriginalScheduledEqualityAndArrivalFallbackRetainCanonicalIdentity() throws {
        let originalScheduled = payload(
            startUTC: "2026-08-15T12:00:00Z",
            stdUTC: nil,
            staUTC: nil,
            atdUTC: "2026-07-01T06:00:00Z",
            ataUTC: "2026-07-01T10:00:00Z",
            originalStdUTC: "2026-07-01T06:00:00Z",
            originalStaUTC: "2026-07-01T10:00:00Z"
        )
        XCTAssertEqual(
            try AppViewModel.strictScheduledCrewAccessTripKey(payload: originalScheduled, domicile: "ANC"),
            "2604:123"
        )
        let arrivalOnly = payload(
            startUTC: "2026-08-15T12:00:00Z",
            stdUTC: nil,
            staUTC: "2026-07-01T10:00:00Z",
            ataUTC: "2026-07-01T10:00:00Z"
        )
        XCTAssertEqual(
            try AppViewModel.strictScheduledCrewAccessTripKey(payload: arrivalOnly, domicile: "ANC"),
            "2604:123"
        )
    }

    private func payload(
        schemaVersion: Int = 2,
        startUTC: String,
        stdUTC: String?,
        staUTC: String?,
        atdUTC: String? = nil,
        ataUTC: String? = nil,
        originalStdUTC: String? = nil,
        originalStaUTC: String? = nil
    ) -> CrewAccessTripJSON {
        CrewAccessTripJSON(
            schemaVersion: schemaVersion,
            source: "crewaccess_print_pdf",
            sourceVersion: "1",
            mappingVersion: "1",
            generatedAt: "2026-07-01T00:00:00Z",
            tripId: "123",
            tripInformationDate: "2099-12-31",
            creditTime: nil,
            tripDays: nil,
            tafb: nil,
            dutyTotals: [],
            hotelDetails: [],
            crew: [],
            items: [
                CrewAccessTripItemJSON(
                    sequence: 1,
                    depAirport: "ANC",
                    arrAirport: "SDF",
                    deadhead: false,
                    flight: "100",
                    startUtc: startUTC,
                    endUtc: "2026-07-01T10:00:00Z",
                    startLocalDisplay: "2026-06-30T22:00:00",
                    endLocalDisplay: "2026-07-01T06:00:00",
                    originTz: "America/Anchorage",
                    destinationTz: "America/Kentucky/Louisville",
                    timeDerivation: "utc",
                    aircraft: "B767",
                    block: "4:00",
                    stdUtc: stdUTC,
                    staUtc: staUTC,
                    atdUtc: atdUTC,
                    ataUtc: ataUTC,
                    tailNumber: nil,
                    originalStdUtc: originalStdUTC,
                    originalStaUtc: originalStaUTC
                )
            ]
        )
    }
}
