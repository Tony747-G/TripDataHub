import Foundation

private struct CrewAccessBidPeriodDefinition {
    let id: String
    let startDateString: String
    let payPeriodCount: Int
}

private let crewAccessBidPeriodDefinitions: [CrewAccessBidPeriodDefinition] = [
    .init(id: "BP26-01", startDateString: "2025-11-30", payPeriodCount: 2),
    .init(id: "BP26-02", startDateString: "2026-01-25", payPeriodCount: 2),
    .init(id: "BP26-03", startDateString: "2026-03-22", payPeriodCount: 2),
    .init(id: "BP26-04", startDateString: "2026-05-17", payPeriodCount: 2),
    .init(id: "BP26-05", startDateString: "2026-07-12", payPeriodCount: 2),
    .init(id: "BP26-06", startDateString: "2026-09-06", payPeriodCount: 2),
    .init(id: "BP26-07", startDateString: "2026-11-01", payPeriodCount: 1),
    .init(id: "BP27-01", startDateString: "2026-11-29", payPeriodCount: 2),
    .init(id: "BP27-02", startDateString: "2027-01-24", payPeriodCount: 2),
    .init(id: "BP27-03", startDateString: "2027-03-21", payPeriodCount: 2),
    .init(id: "BP27-04", startDateString: "2027-05-16", payPeriodCount: 2),
    .init(id: "BP27-05", startDateString: "2027-07-11", payPeriodCount: 2),
    .init(id: "BP27-06", startDateString: "2027-09-05", payPeriodCount: 2),
    .init(id: "BP27-07", startDateString: "2027-10-31", payPeriodCount: 2)
]

extension CrewAccessCanonicalizer {
    static func crewAccessTripKey(
        tripID: String,
        tripInformationDate: String?,
        fallbackDate: Date?
    ) -> String? {
        let normalizedTripID = normalizedCrewAccessTripID(tripID)
        guard !normalizedTripID.isEmpty,
              let order = crewAccessBidPeriodOrder(
                tripInformationDate: tripInformationDate,
                fallbackDate: fallbackDate
              ) else {
            return nil
        }
        return "\(order):\(normalizedTripID)"
    }

    static func normalizedCrewAccessTripID(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func normalizeTripInformationDateForDisplay(
        _ raw: String?,
        fallbackDate: Date?
    ) -> (dateString: String, usedFallback: Bool) {
        if let raw {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let match = trimmed.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
                return (String(trimmed[match]), false)
            }

            let isoFormatter = ISO8601DateFormatter()
            if let date = isoFormatter.date(from: trimmed) {
                return (crewAccessDateString(from: date), false)
            }

            let ymdFormatter = DateFormatter()
            ymdFormatter.locale = Locale(identifier: "en_US_POSIX")
            ymdFormatter.timeZone = TimeZone(secondsFromGMT: 0)
            ymdFormatter.dateFormat = "yyyyMMdd"
            if let date = ymdFormatter.date(from: trimmed) {
                return (crewAccessDateString(from: date), false)
            }

            let crewFormatter = DateFormatter()
            crewFormatter.locale = Locale(identifier: "en_US_POSIX")
            crewFormatter.timeZone = TimeZone(secondsFromGMT: 0)
            crewFormatter.dateFormat = "ddMMMyyyy"
            if let date = crewFormatter.date(from: trimmed.uppercased()) {
                return (crewAccessDateString(from: date), false)
            }

            let mdyFormatter = DateFormatter()
            mdyFormatter.locale = Locale(identifier: "en_US_POSIX")
            mdyFormatter.timeZone = TimeZone(secondsFromGMT: 0)
            mdyFormatter.dateFormat = "MM/dd/yyyy"
            if let date = mdyFormatter.date(from: trimmed) {
                return (crewAccessDateString(from: date), false)
            }
        }

        if let fallbackDate {
            return (crewAccessDateString(from: fallbackDate), true)
        }
        return ("UnknownDate", true)
    }

    private static func crewAccessBidPeriodOrder(
        tripInformationDate: String?,
        fallbackDate: Date?
    ) -> Int? {
        let normalized = normalizeTripInformationDateForDisplay(
            tripInformationDate,
            fallbackDate: fallbackDate
        ).dateString
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: normalized),
              let identifier = bidPeriodIdentifier(for: date) else {
            return nil
        }
        return bidPeriodOrder(for: identifier)
    }

    private static func bidPeriodIdentifier(for dateUTC: Date) -> String? {
        matchingBidPeriodDefinitions(for: dateUTC)
            .max(by: { $0.startBoundary < $1.startBoundary })?
            .definition.id
    }

    private static func matchingBidPeriodDefinitions(
        for dateUTC: Date
    ) -> [(definition: CrewAccessBidPeriodDefinition, startBoundary: Date)] {
        crewAccessBidPeriodDefinitions.compactMap { definition in
            guard let startBoundary = bidPeriodBoundaryUTCDate(definition.startDateString) else {
                return nil
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Anchorage")!
            let endBoundary = calendar.date(
                byAdding: .day,
                value: definition.payPeriodCount * 28,
                to: startBoundary
            ) ?? startBoundary
            guard startBoundary <= dateUTC, dateUTC < endBoundary else { return nil }
            return (definition, startBoundary)
        }
    }

    private static func bidPeriodBoundaryUTCDate(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/Anchorage")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: "\(raw) 03:00")
    }

    private static func bidPeriodOrder(for identifier: String) -> Int? {
        let cleaned = identifier.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let range = cleaned.range(of: #"BP(\d{2})-(\d{2})"#, options: .regularExpression)
        guard let range else { return nil }
        let match = String(cleaned[range])
        let parts = match.replacingOccurrences(of: "BP", with: "").split(separator: "-")
        guard parts.count == 2,
              let year = Int(parts[0]),
              let period = Int(parts[1]) else {
            return nil
        }
        return year * 100 + period
    }

    private static func crewAccessDateString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
