import Foundation
import XCTest
@testable import TripDataHubParser

final class CrewAccessCanonicalCoreTests: XCTestCase {
    func test_actualDepartureResolverSelectsPreviousUTCDate() throws {
        let resolved = try CrewAccessActualTimeResolver.departure(
            enteredHHMM: "23:55",
            scheduledDepartureUTC: utcDate("2026-08-23T00:10:00Z")
        )
        XCTAssertEqual(utcString(resolved), "2026-08-22T23:55:00Z")
    }

    func test_actualDepartureResolverSelectsNextUTCDate() throws {
        let resolved = try CrewAccessActualTimeResolver.departure(
            enteredHHMM: "00:15",
            scheduledDepartureUTC: utcDate("2026-08-23T23:30:00Z")
        )
        XCTAssertEqual(utcString(resolved), "2026-08-24T00:15:00Z")
    }

    func test_actualDepartureResolverRejectsExactTwelveHourAmbiguity() {
        XCTAssertThrowsError(try CrewAccessActualTimeResolver.departure(
            enteredHHMM: "00:00",
            scheduledDepartureUTC: utcDate("2026-08-23T12:00:00Z")
        )) { error in
            XCTAssertEqual(error as? CrewAccessActualTimeResolutionError, .ambiguousDeparture("00:00"))
        }
    }

    func test_actualArrivalResolverSelectsNextUTCDateRelativeToSTA() throws {
        let resolved = try CrewAccessActualTimeResolver.arrival(
            enteredHHMM: "00:15",
            scheduledArrivalUTC: utcDate("2026-08-23T23:30:00Z")
        )
        XCTAssertEqual(utcString(resolved), "2026-08-24T00:15:00Z")
    }

    func test_historyMergePreservesOriginalScheduleAndStableIdentity() throws {
        let original = makePayload(
            generatedAt: "2026-08-05T08:00:00Z",
            departure: "2026-08-05T12:00:00Z",
            arrival: "2026-08-05T17:00:00Z",
            actual: false,
            stableLegID: "E73EEC7A-672D-4D45-B42B-AB7A41A38C01"
        )
        let revised = makePayload(
            generatedAt: "2026-08-05T09:00:00Z",
            departure: "2026-08-05T12:30:00Z",
            arrival: "2026-08-05T17:30:00Z",
            actual: false,
            stableLegID: "971A9BAB-BC2D-4375-9D20-1B4D64B1D8AA"
        )

        let merged = try CrewAccessCanonicalizer.mergeCrewAccessLegHistory(
            incoming: revised,
            existingPayloads: [original]
        )
        let item = try XCTUnwrap(merged.items.first)

        XCTAssertEqual(item.stableLegId, original.items.first?.stableLegId)
        XCTAssertEqual(item.originalStdUtc, "2026-08-05T12:00:00Z")
        XCTAssertEqual(item.originalStaUtc, "2026-08-05T17:00:00Z")
        XCTAssertEqual(item.stdUtc, "2026-08-05T12:30:00Z")
        XCTAssertEqual(item.staUtc, "2026-08-05T17:30:00Z")
    }

    func test_historyMergePreservesTripImportAndRecordsActualImport() throws {
        let scheduled = makePayload(
            generatedAt: "2026-08-05T08:00:00Z",
            departure: "2026-08-05T12:00:00Z",
            arrival: "2026-08-05T17:00:00Z",
            actual: false
        )
        let actual = makePayload(
            generatedAt: "2026-08-06T08:17:00Z",
            departure: "2026-08-05T12:20:00Z",
            arrival: "2026-08-05T17:10:00Z",
            actual: true
        )

        let merged = try CrewAccessCanonicalizer.mergeCrewAccessLegHistory(
            incoming: actual,
            existingPayloads: [scheduled]
        )
        let item = try XCTUnwrap(merged.items.first)

        XCTAssertEqual(item.atdUtc, "2026-08-05T12:20:00Z")
        XCTAssertEqual(item.ataUtc, "2026-08-05T17:10:00Z")
        XCTAssertEqual(item.tripImportedAtUtc, "2026-08-05T08:00:00Z")
        XCTAssertEqual(item.actualsImportedAtUtc, "2026-08-06T08:17:00Z")
    }

    func test_historyMergeRejectsArrivalBeforeDeparture() {
        let scheduled = makePayload(
            generatedAt: "2026-08-05T08:00:00Z",
            departure: "2026-08-05T23:30:00Z",
            arrival: "2026-08-06T00:10:00Z",
            actual: false
        )
        let actual = makePayload(
            generatedAt: "2026-08-07T08:00:00Z",
            departure: "2026-08-05T00:15:00Z",
            arrival: "2026-08-06T00:05:00Z",
            actual: true
        )

        XCTAssertThrowsError(try CrewAccessCanonicalizer.mergeCrewAccessLegHistory(
            incoming: actual,
            existingPayloads: [scheduled]
        )) { error in
            XCTAssertEqual(error as? CrewAccessActualTimeResolutionError, .arrivalBeforeDeparture)
        }
    }

    func test_scheduleBuilderPreservesCanonicalFields() throws {
        let payload = makePayload(
            generatedAt: "2026-08-05T08:00:00Z",
            departure: "2026-08-05T12:00:00Z",
            arrival: "2026-08-05T17:00:00Z",
            actual: false
        )

        let schedule = try XCTUnwrap(CrewAccessCanonicalizer.buildCrewAccessSchedule(
            from: payload,
            modifiedAt: utcDate("2026-08-05T08:00:00Z")
        ))
        let leg = try XCTUnwrap(schedule.legs.first)

        XCTAssertEqual(schedule.id, "CA26-08-A70001")
        XCTAssertEqual(leg.stdUTC, "2026-08-05T12:00:00Z")
        XCTAssertEqual(leg.staUTC, "2026-08-05T17:00:00Z")
        XCTAssertEqual(leg.originalSTDUTC, "2026-08-05T12:00:00Z")
        XCTAssertEqual(leg.originalSTAUTC, "2026-08-05T17:00:00Z")
    }

    func test_pdfTripParserDateRolloverIsIndependentOfDeviceTimezone() {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        var results: [String] = []
        for identifier in ["America/Anchorage", "Asia/Seoul"] {
            NSTimeZone.default = TimeZone(identifier: identifier)!
            results.append(PDFTripParser.addDays(1, to: "31 Dec 2026"))
        }
        XCTAssertEqual(results, ["01 Jan 2027", "01 Jan 2027"])
    }

    private func makePayload(
        generatedAt: String,
        departure: String,
        arrival: String,
        actual: Bool,
        stableLegID: String = "E73EEC7A-672D-4D45-B42B-AB7A41A38C01"
    ) -> CrewAccessTripJSON {
        let item = CrewAccessTripItemJSON(
            sequence: 1,
            depAirport: "ANC",
            arrAirport: "SDF",
            deadhead: false,
            flight: "5X001",
            startUtc: departure,
            endUtc: arrival,
            startLocalDisplay: "2026-08-05 04:00",
            endLocalDisplay: "2026-08-05 13:00",
            originTz: "America/Anchorage",
            destinationTz: "America/Kentucky/Louisville",
            timeDerivation: "UTC",
            aircraft: "747",
            block: "05:00",
            stdUtc: actual ? nil : departure,
            staUtc: actual ? nil : arrival,
            atdUtc: actual ? departure : nil,
            ataUtc: actual ? arrival : nil,
            tailNumber: nil,
            stableLegId: stableLegID,
            originalStdUtc: actual ? nil : departure,
            originalStaUtc: actual ? nil : arrival,
            scheduledDepartureObservedAtUtc: actual ? nil : generatedAt,
            scheduledArrivalObservedAtUtc: actual ? nil : generatedAt,
            actualDepartureObservedAtUtc: actual ? generatedAt : nil,
            actualArrivalObservedAtUtc: actual ? generatedAt : nil,
            tripImportedAtUtc: generatedAt,
            actualsImportedAtUtc: actual ? generatedAt : nil
        )
        return CrewAccessTripJSON(
            schemaVersion: 2,
            source: "crewaccess-pdf",
            sourceVersion: "crewaccess-parser-1.0",
            mappingVersion: "iata-tz-2026-06-09+u0",
            generatedAt: generatedAt,
            pdfCreatedUtc: generatedAt,
            tripId: "A70001",
            tripInformationDate: "2026-08-05",
            creditTime: nil,
            tripDays: nil,
            tafb: nil,
            dutyTotals: [],
            hotelDetails: [],
            crew: [],
            items: [item]
        )
    }

    private func utcDate(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    private func utcString(_ value: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: value)
    }
}
