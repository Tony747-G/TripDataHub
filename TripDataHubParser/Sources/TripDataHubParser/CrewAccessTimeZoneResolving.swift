import Foundation

public protocol CrewAccessTimeZoneResolving: Sendable {
    var mappingVersion: String { get }
    func resolve(_ iata: String) -> String?
}
