import Foundation

public struct PayPeriodSchedule: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let tripCount: Int
    public let legCount: Int
    public let openTimeCount: Int
    public let updatedAt: Date
    public let legs: [TripLeg]
    public let openTimeTrips: [OpenTimeTrip]

    public init(
        id: String,
        label: String,
        tripCount: Int,
        legCount: Int,
        openTimeCount: Int,
        updatedAt: Date,
        legs: [TripLeg],
        openTimeTrips: [OpenTimeTrip]
    ) {
        self.id = id
        self.label = label
        self.tripCount = tripCount
        self.legCount = legCount
        self.openTimeCount = openTimeCount
        self.updatedAt = updatedAt
        self.legs = legs
        self.openTimeTrips = openTimeTrips
    }
}

/// # Time semantics (INV-012)
///
/// Two different questions are answered by two different fields, and they must not be conflated:
///
/// - **Display / historical result** resolves `Actual > Current Scheduled > Original Scheduled`.
///   `depUTC` / `arrUTC` carry that resolved value and are what the Timeline renders.
/// - **Identity / planning** (Bid Period assignment, trip keys, report windows) resolves
///   `Current Scheduled > Original Scheduled`, via `plannedDepartureUTC` / `plannedArrivalUTC`.
///   An Actual time must never move a trip across a Bid Period identity boundary or shift a
///   report time, because those are properties of the schedule, not of what happened.
///
/// Every optional history field means *unknown* when `nil`. `nil` is never backfilled from a
/// neighbouring field: `originalSTDUTC == nil` means "no original schedule was ever observed",
/// not "the original equals the current". Both `init` and the synthesized `Codable` conformance
/// obey this, so a decoded leg and a constructed leg with the same inputs are `==`.
///
/// Properties are `var` deliberately. Copy-and-mutate (`var copy = leg; copy.depUTC = x`) is the
/// only supported way to derive a modified leg — hand-written memberwise reconstruction silently
/// drops any field the author forgets, which has already caused history/registration loss once.
public struct TripLeg: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var payPeriod: String
    public var pairing: String
    public var leg: Int
    public var flight: String
    public var depAirport: String
    public var depLocal: String
    public var arrAirport: String
    public var arrLocal: String
    /// Resolved departure for display: Actual > Current Scheduled > Original Scheduled.
    public var depUTC: String?
    /// Resolved arrival for display: Actual > Current Scheduled > Original Scheduled.
    public var arrUTC: String?
    public var status: String
    public var block: String
    // レイオーバー情報（到着後の滞在。既存JSONにない場合は nil）
    public var layoverStation: String?
    public var layoverHotelName: String?
    public var layoverDuration: String?
    // Scheduled / Actual times for LogTen CSV export
    // PDF import time: stdUTC/staUTC are set from parsed times; atdUTC/ataUTC are nil until actual data is available
    public var stdUTC: String?   // Scheduled Time of Departure (UTC)
    public var staUTC: String?   // Scheduled Time of Arrival (UTC)
    public var atdUTC: String?   // Actual Time of Departure (UTC)
    public var ataUTC: String?   // Actual Time of Arrival (UTC)
    // CrewAccess leg history. stdUTC/staUTC remain the current scheduled values.
    // `nil` means "not observed" and is never synthesized from another field.
    public var originalSTDUTC: String?
    public var originalSTAUTC: String?
    public var scheduledDepartureObservedAtUTC: String?
    public var scheduledArrivalObservedAtUTC: String?
    public var actualDepartureObservedAtUTC: String?
    public var actualArrivalObservedAtUTC: String?
    /// TripDataHub import-operation timestamps. These are distinct from CrewAccess PDF
    /// observation timestamps above.
    public var tripImportedAtUTC: String?
    public var actualsImportedAtUTC: String?
    public var aircraftType: String?
    public var aircraftRegistration: String?

    public init(
        id: UUID = UUID(),
        payPeriod: String,
        pairing: String,
        leg: Int,
        flight: String,
        depAirport: String,
        depLocal: String,
        arrAirport: String,
        arrLocal: String,
        depUTC: String? = nil,
        arrUTC: String? = nil,
        status: String,
        block: String,
        layoverStation: String? = nil,
        layoverHotelName: String? = nil,
        layoverDuration: String? = nil,
        stdUTC: String? = nil,
        staUTC: String? = nil,
        atdUTC: String? = nil,
        ataUTC: String? = nil,
        originalSTDUTC: String? = nil,
        originalSTAUTC: String? = nil,
        scheduledDepartureObservedAtUTC: String? = nil,
        scheduledArrivalObservedAtUTC: String? = nil,
        actualDepartureObservedAtUTC: String? = nil,
        actualArrivalObservedAtUTC: String? = nil,
        tripImportedAtUTC: String? = nil,
        actualsImportedAtUTC: String? = nil,
        aircraftType: String? = nil,
        aircraftRegistration: String? = nil
    ) {
        self.id = id
        self.payPeriod = payPeriod
        self.pairing = pairing
        self.leg = leg
        self.flight = flight
        self.depAirport = depAirport
        self.depLocal = depLocal
        self.arrAirport = arrAirport
        self.arrLocal = arrLocal
        self.depUTC = depUTC
        self.arrUTC = arrUTC
        self.status = status
        self.block = block
        self.layoverStation = layoverStation
        self.layoverHotelName = layoverHotelName
        self.layoverDuration = layoverDuration
        self.stdUTC = stdUTC
        self.staUTC = staUTC
        self.atdUTC = atdUTC
        self.ataUTC = ataUTC
        // No `?? stdUTC` fallback: the synthesized Decodable initializer cannot apply it, so
        // adding it here would make a constructed leg and the decoded copy of that same leg
        // compare unequal under the synthesized Equatable, and would fabricate an "original"
        // schedule for sources that never observed one.
        self.originalSTDUTC = originalSTDUTC
        self.originalSTAUTC = originalSTAUTC
        self.scheduledDepartureObservedAtUTC = scheduledDepartureObservedAtUTC
        self.scheduledArrivalObservedAtUTC = scheduledArrivalObservedAtUTC
        self.actualDepartureObservedAtUTC = actualDepartureObservedAtUTC
        self.actualArrivalObservedAtUTC = actualArrivalObservedAtUTC
        self.tripImportedAtUTC = tripImportedAtUTC
        self.actualsImportedAtUTC = actualsImportedAtUTC
        self.aircraftType = aircraftType
        self.aircraftRegistration = aircraftRegistration
    }

    /// Returns a copy of this leg with the layoverHotelName filled in.
    /// Used to enrich CloudKit uploads without mutating the local model.
    public func withHotelName(_ name: String) -> TripLeg {
        var copy = self
        copy.layoverHotelName = name
        return copy
    }

    /// Planning / identity departure: Current Scheduled, then Original Scheduled, and only as a
    /// last resort the resolved display value. Deliberately does **not** prefer `atdUTC` — see the
    /// type-level note. Used by Bid Period keys and report-window calculations.
    public var plannedDepartureUTC: String? { stdUTC ?? originalSTDUTC ?? depUTC }

    /// Planning / identity arrival. Same ordering rules as `plannedDepartureUTC`.
    public var plannedArrivalUTC: String? { staUTC ?? originalSTAUTC ?? arrUTC }

    /// At least one actual endpoint has been observed. The leg may still be airborne.
    public var hasActualTimes: Bool { atdUTC != nil || ataUTC != nil }

    /// Both actual endpoints observed — the leg is flown and closed out.
    /// Distinct from `hasActualTimes`, which is also true for an in-progress leg with only an ATD.
    public var isCompleted: Bool { atdUTC != nil && ataUTC != nil }

    /// A schedule revision was observed before the endpoint occurred. `nil` originals mean the
    /// original was never observed, which is not evidence of a revision.
    public var hasRevisedSchedule: Bool {
        (originalSTDUTC != nil && stdUTC != nil && originalSTDUTC != stdUTC)
            || (originalSTAUTC != nil && staUTC != nil && originalSTAUTC != staUTC)
    }
}

public struct OpenTimeTrip: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let payPeriod: String
    public let pairing: String
    public let startLocal: String
    public let endLocal: String
    public let route: String
    public let credit: String
    public let requestType: String
    public let status: String
    public let legs: [TripLeg]

    public init(
        id: UUID = UUID(),
        payPeriod: String,
        pairing: String,
        startLocal: String,
        endLocal: String,
        route: String,
        credit: String,
        requestType: String,
        status: String,
        legs: [TripLeg] = []
    ) {
        self.id = id
        self.payPeriod = payPeriod
        self.pairing = pairing
        self.startLocal = startLocal
        self.endLocal = endLocal
        self.route = route
        self.credit = credit
        self.requestType = requestType
        self.status = status
        self.legs = legs
    }
}
