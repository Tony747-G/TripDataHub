import Foundation
import TripDataHubParser
import CryptoKit

typealias PayPeriodSchedule = TripDataHubParser.PayPeriodSchedule
typealias TripLeg = TripDataHubParser.TripLeg
typealias OpenTimeTrip = TripDataHubParser.OpenTimeTrip

/// Rebuildable container identity. Monthly labels remain display text; neither those labels nor
/// Actual timestamps establish the canonical BP/Trip identity.
enum CrewAccessScheduleIdentity {
    nonisolated static func project(_ schedule: PayPeriodSchedule, domicile: String) -> PayPeriodSchedule {
        project(schedule, ownerDomicile: domicile)
    }

    /// Old friend snapshots have no owner domicile. Preserve distinct Scheduled observations
    /// rather than deriving their BP using the viewer's domicile.
    nonisolated static func projectLegacy(_ schedule: PayPeriodSchedule) -> PayPeriodSchedule {
        project(schedule, ownerDomicile: nil)
    }

    nonisolated static func tripKeys(for schedule: PayPeriodSchedule, domicile: String) -> Set<String> {
        Set(groups(in: schedule).values.compactMap { canonicalKey(legs: $0, domicile: domicile) })
    }

    nonisolated static func canonicalKey(legs: [TripLeg], domicile: String) -> String? {
        let pairings = Set(legs.map { normalized($0.pairing) })
        guard pairings.count == 1, let pairing = pairings.first, !pairing.isEmpty,
              let reference = scheduledReference(in: legs),
              let period = bidPeriod(for: reference, domicile: domicile),
              let order = bidPeriodOrder(for: period.id) else { return nil }
        return "\(order):\(pairing)"
    }

    nonisolated static func isCanonicalID(_ id: String) -> Bool {
        let parts = id.split(separator: ":", maxSplits: 2)
        return parts.count == 3 && parts[0] == "CA" && Int(parts[1]) != nil && !parts[2].isEmpty
    }

    nonisolated static func scheduledSignature(_ schedule: PayPeriodSchedule) -> String? {
        scheduledSignature(legs: schedule.legs)
    }

    nonisolated static func scheduledSignature(legs: [TripLeg]) -> String? {
        let pairings = Set(legs.map { normalized($0.pairing) })
        guard pairings.count == 1, let pairing = pairings.first else { return nil }
        return scheduledSignature(
            tripID: pairing,
            departures: legs.compactMap {
                $0.stdUTC.flatMap(LegConnectionTextBuilder.parseUTC)
                    ?? $0.originalSTDUTC.flatMap(LegConnectionTextBuilder.parseUTC)
            },
            arrivals: legs.compactMap {
                $0.staUTC.flatMap(LegConnectionTextBuilder.parseUTC)
                    ?? $0.originalSTAUTC.flatMap(LegConnectionTextBuilder.parseUTC)
            }
        )
    }

    /// A read-only source context, independent of domicile. It matches metadata to the exact
    /// Scheduled observation; it is not a replacement for canonical BP/deletion identity.
    nonisolated static func scheduledSignature(tripID: String, departures: [Date], arrivals: [Date]) -> String? {
        let pairing = normalized(tripID)
        guard !pairing.isEmpty, let reference = departures.min() ?? arrivals.max() else { return nil }
        return "\(pairing)|\(reference.timeIntervalSince1970)"
    }

    nonisolated static func replacingContainerID(_ schedule: PayPeriodSchedule, with id: String) -> PayPeriodSchedule {
        PayPeriodSchedule(
            id: id, label: schedule.label, tripCount: schedule.tripCount, legCount: schedule.legCount,
            openTimeCount: schedule.openTimeCount, updatedAt: schedule.updatedAt,
            legs: schedule.legs.map { leg in var copy = leg; copy.payPeriod = id; return copy },
            openTimeTrips: schedule.openTimeTrips
        )
    }

    private nonisolated static func project(_ schedule: PayPeriodSchedule, ownerDomicile: String?) -> PayPeriodSchedule {
        guard schedule.id.uppercased().hasPrefix("CA") || schedule.label.uppercased().hasPrefix("CA") else {
            return schedule
        }
        let grouped = groups(in: schedule)
        var containerByGroup: [String: String] = [:]
        var containerIDs = Set<String>()
        for key in grouped.keys.sorted() {
            guard let legs = grouped[key] else { continue }
            let containerID: String
            if let domicile = ownerDomicile, let canonical = canonicalKey(legs: legs, domicile: domicile) {
                containerID = "CA:\(canonical)"
            } else if ownerDomicile == nil, matchesPairing(legs[0].payPeriod, legs: legs) {
                containerID = legs[0].payPeriod
            } else if ownerDomicile == nil, grouped.count == 1, matchesPairing(schedule.id, legs: legs) {
                containerID = schedule.id
            } else {
                let pairing = normalized(legs[0].pairing)
                let discriminator = scheduledReference(in: legs).map { String($0.timeIntervalSince1970) }
                    ?? legs.map { $0.id.uuidString }.sorted().joined(separator: "|")
                let digest = SHA256.hash(data: Data(discriminator.utf8)).map { String(format: "%02x", $0) }.joined()
                containerID = "CA:legacy:\(pairing):\(digest)"
            }
            containerIDs.insert(containerID)
            containerByGroup[key] = containerID
        }
        guard !containerIDs.isEmpty else { return schedule }
        let orderedLegs = schedule.legs.map { leg in
            var copy = leg
            copy.payPeriod = containerByGroup["\(leg.payPeriod)|\(normalized(leg.pairing))"] ?? leg.payPeriod
            return copy
        }
        let id = containerIDs.count == 1 ? (containerIDs.first ?? schedule.id) : schedule.id
        return PayPeriodSchedule(
            id: id, label: schedule.label, tripCount: schedule.tripCount, legCount: schedule.legCount,
            openTimeCount: schedule.openTimeCount, updatedAt: schedule.updatedAt,
            legs: orderedLegs, openTimeTrips: schedule.openTimeTrips
        )
    }

    private nonisolated static func groups(in schedule: PayPeriodSchedule) -> [String: [TripLeg]] {
        Dictionary(grouping: schedule.legs) { "\($0.payPeriod)|\(normalized($0.pairing))" }
    }

    private nonisolated static func matchesPairing(_ id: String, legs: [TripLeg]) -> Bool {
        isCanonicalID(id) && id.split(separator: ":", maxSplits: 2).last.map(String.init)
            == legs.first.map { normalized($0.pairing) }
    }

    private nonisolated static func scheduledReference(in legs: [TripLeg]) -> Date? {
        legs.compactMap { leg in
            leg.stdUTC.flatMap(LegConnectionTextBuilder.parseUTC)
                ?? leg.originalSTDUTC.flatMap(LegConnectionTextBuilder.parseUTC)
        }.min() ?? legs.compactMap { leg in
            leg.staUTC.flatMap(LegConnectionTextBuilder.parseUTC)
                ?? leg.originalSTAUTC.flatMap(LegConnectionTextBuilder.parseUTC)
        }.max()
    }

    private nonisolated static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}

enum FriendConnectionStatus: String, Codable {
    case pending
    case accepted
}

enum FriendRequestDirection: String, Codable {
    case incoming
    case outgoing
}

struct FriendConnection: Identifiable, Codable, Hashable {
    let id: UUID
    let employeeID: String
    var nickname: String?
    var avatarImageData: Data?
    var status: FriendConnectionStatus
    var requestDirection: FriendRequestDirection?
    var requestedAt: Date
    var linkedAt: Date?
    var acceptedAt: Date?
    var sharedSchedules: [PayPeriodSchedule]
    // TODO: Phase B 以降で削除予定。iOS アプリ内では未使用（Web ビューア専用）。
    var sharedTimelineCards: [WebTimelineCard]

    var displayName: String {
        let trimmedNickname = nickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmedNickname.isEmpty ? employeeID : trimmedNickname
    }

    init(
        id: UUID = UUID(),
        employeeID: String,
        nickname: String? = nil,
        avatarImageData: Data? = nil,
        status: FriendConnectionStatus,
        requestDirection: FriendRequestDirection? = nil,
        requestedAt: Date = Date(),
        linkedAt: Date? = nil,
        acceptedAt: Date? = nil,
        sharedSchedules: [PayPeriodSchedule] = [],
        sharedTimelineCards: [WebTimelineCard] = []
    ) {
        self.id = id
        self.employeeID = employeeID
        self.nickname = nickname
        self.avatarImageData = avatarImageData
        self.status = status
        self.requestDirection = status == .pending ? (requestDirection ?? .outgoing) : nil
        self.requestedAt = requestedAt
        self.linkedAt = linkedAt
        self.acceptedAt = acceptedAt ?? (status == .accepted ? (linkedAt ?? requestedAt) : nil)
        self.sharedSchedules = sharedSchedules
        self.sharedTimelineCards = sharedTimelineCards
    }

    var isIncomingRequest: Bool {
        status == .pending && requestDirection == .incoming
    }
}

struct PilotSeniorityRecord: Identifiable, Codable, Hashable {
    var id: String { gemsID }
    let seniorityNumber: String
    let name: String
    let gemsID: String
    let domicile: String
    let equipment: String
    let seat: String
    let dateOfHire: String
    let dateOfBirth: String
}

struct VerifiedIdentityProfile: Codable, Hashable {
    let cloudKitRecordName: String
    let name: String
    let gemsID: String
    let domicile: String
    let equipment: String
    let seat: String
    let dateOfHire: String
    let isAdminEligible: Bool
    let adminPolicyFingerprint: String?
    let verifiedAt: Date

    private enum CodingKeys: String, CodingKey {
        case cloudKitRecordName
        case name
        case gemsID
        case domicile
        case equipment
        case seat
        case dateOfHire
        case isAdminEligible
        case adminPolicyFingerprint
        case verifiedAt
    }

    init(
        cloudKitRecordName: String,
        name: String,
        gemsID: String,
        domicile: String,
        equipment: String,
        seat: String,
        dateOfHire: String,
        isAdminEligible: Bool,
        adminPolicyFingerprint: String?,
        verifiedAt: Date
    ) {
        self.cloudKitRecordName = cloudKitRecordName
        self.name = name
        self.gemsID = gemsID
        self.domicile = domicile
        self.equipment = equipment
        self.seat = seat
        self.dateOfHire = dateOfHire
        self.isAdminEligible = isAdminEligible
        self.adminPolicyFingerprint = adminPolicyFingerprint
        self.verifiedAt = verifiedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cloudKitRecordName = try container.decode(String.self, forKey: .cloudKitRecordName)
        name = try container.decode(String.self, forKey: .name)
        gemsID = try container.decode(String.self, forKey: .gemsID)
        domicile = try container.decode(String.self, forKey: .domicile)
        equipment = try container.decode(String.self, forKey: .equipment)
        seat = try container.decode(String.self, forKey: .seat)
        dateOfHire = try container.decode(String.self, forKey: .dateOfHire)
        isAdminEligible = try container.decodeIfPresent(Bool.self, forKey: .isAdminEligible) ?? false
        adminPolicyFingerprint = try container.decodeIfPresent(String.self, forKey: .adminPolicyFingerprint)
        verifiedAt = try container.decode(Date.self, forKey: .verifiedAt)
    }
}
