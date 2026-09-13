import Foundation
import TripDataHubParser

typealias PayPeriodSchedule = TripDataHubParser.PayPeriodSchedule
typealias TripLeg = TripDataHubParser.TripLeg
typealias OpenTimeTrip = TripDataHubParser.OpenTimeTrip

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
