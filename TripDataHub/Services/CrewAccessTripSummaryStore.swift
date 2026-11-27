import Foundation

// MARK: - Output types

/// Trip-level summary derived from a CrewAccess import JSON file.
/// Read-only — INV-006: JSON files are never written or deleted by this store.
struct CrewAccessTripSummary {
    let tripId: String
    /// Original source filename stem, uppercase, retained for diagnostics.
    let fileKey: String
    let creditTime: String?
    let tripDays: String?
    let tafb: String?
    /// Station → hotel name (IATA code, normalized uppercase).
    let hotelByStation: [String: String]
}

/// UTC leg times retained for models whose resolved UTC endpoint is unavailable.
struct CrewAccessLegUTCTimes {
    let startUtc: String
    let endUtc: String
}

// MARK: - Store

/// Read-only reader for CrewAccess import JSON summary data.
/// Scheduled context is shared by both Timeline surfaces; legacy fallbacks fail closed on ambiguity.
enum CrewAccessTripSummaryStore {

    struct LoadResult {
        /// Compatibility lookups are available only when the source context is unambiguous.
        let byTripID: [String: CrewAccessTripSummary]
        let byFileKey: [String: CrewAccessTripSummary]
        let legUTCTimesByKey: [String: CrewAccessLegUTCTimes]
        let byScheduledContext: [String: CrewAccessTripSummary]
        let legUTCTimesByScheduledContext: [String: CrewAccessLegUTCTimes]

        static let empty = LoadResult(byTripID: [:], byFileKey: [:], legUTCTimesByKey: [:], byScheduledContext: [:], legUTCTimesByScheduledContext: [:])

        func summary(for leg: TripLeg, contextKey: String?) -> CrewAccessTripSummary? {
            if let contextKey { return byScheduledContext[contextKey] }
            return byTripID[leg.pairing.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()]
        }

        func utcTimes(for leg: TripLeg, contextKey: String?) -> CrewAccessLegUTCTimes? {
            let key = CrewAccessTripSummaryStore.legUTCKey(tripID: leg.pairing, sequence: leg.leg, flight: leg.flight, depAirport: leg.depAirport, arrAirport: leg.arrAirport)
            if let contextKey { return legUTCTimesByScheduledContext["\(contextKey)|\(key)"] }
            return legUTCTimesByKey[key]
        }

        func departureUTC(for leg: TripLeg, contextKey: String?) -> Date? {
            LegConnectionTextBuilder.parseUTC(leg.depUTC)
                ?? utcTimes(for: leg, contextKey: contextKey).flatMap { LegConnectionTextBuilder.parseUTC($0.startUtc) }
        }

        func arrivalUTC(for leg: TripLeg, contextKey: String?) -> Date? {
            LegConnectionTextBuilder.parseUTC(leg.arrUTC)
                ?? utcTimes(for: leg, contextKey: contextKey).flatMap { LegConnectionTextBuilder.parseUTC($0.endUtc) }
        }
    }

    /// Scheduled observations match source metadata without guessing an owner or using local dates.
    nonisolated static func contextsByLegID(in legs: [TripLeg]) -> [UUID: String] {
        let groups = Dictionary(grouping: legs) { "\($0.payPeriod)|\($0.pairing.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())" }
        var values: [UUID: Set<String>] = [:]
        for group in groups.values {
            guard let context = CrewAccessScheduleIdentity.scheduledSignature(legs: group) else { continue }
            for leg in group { values[leg.id, default: []].insert(context) }
        }
        return values.compactMapValues { $0.count == 1 ? $0.first : nil }
    }

    nonisolated static func load() -> LoadResult {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return .empty }
        return load(directory: documents.appendingPathComponent("CrewAccessImports", isDirectory: true))
    }

    nonisolated static func load(directory: URL) -> LoadResult {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else { return .empty }
        struct Source {
            let date: Date
            let fileKey: String
            let tripID: String
            let context: String?
            let decoded: TripSummaryJSON
        }
        var latest: [String: Source] = [:]
        // Sort before selecting so equal modification dates have a deterministic winner.
        for url in urls.sorted(by: { $0.path < $1.path }) {
            guard url.pathExtension.lowercased() == "json",
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]), values.isRegularFile == true,
                  let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(TripSummaryJSON.self, from: data) else { continue }
            let tripID = decoded.tripId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !tripID.isEmpty else { continue }
            let fileKey = url.deletingPathExtension().lastPathComponent.uppercased()
            let context = CrewAccessScheduleIdentity.scheduledSignature(
                tripID: tripID,
                departures: decoded.items.compactMap { $0.stdUtc.flatMap(LegConnectionTextBuilder.parseUTC) ?? $0.originalStdUtc.flatMap(LegConnectionTextBuilder.parseUTC) },
                arrivals: decoded.items.compactMap { $0.staUtc.flatMap(LegConnectionTextBuilder.parseUTC) ?? $0.originalStaUtc.flatMap(LegConnectionTextBuilder.parseUTC) }
            )
            // A provenance-free legacy file stays a separate observation, never a guessed Trip.
            let observation = context.map { "scheduled|\($0)" } ?? "legacy|\(fileKey)"
            let date = values.contentModificationDate ?? .distantPast
            if latest[observation].map({ date >= $0.date }) ?? true {
                latest[observation] = Source(date: date, fileKey: fileKey, tripID: tripID, context: context, decoded: decoded)
            }
        }
        var summaries: [String: [CrewAccessTripSummary]] = [:]
        var byFileKey: [String: CrewAccessTripSummary] = [:]
        var byContext: [String: CrewAccessTripSummary] = [:]
        var times: [String: CrewAccessLegUTCTimes] = [:]
        var timeObservationCounts: [String: Int] = [:]
        var scopedTimes: [String: CrewAccessLegUTCTimes] = [:]
        for source in latest.values {
            let summary = buildSummary(tripId: source.tripID, fileKey: source.fileKey, decoded: source.decoded)
            summaries[source.tripID, default: []].append(summary)
            byFileKey[source.fileKey] = summary
            if let context = source.context { byContext[context] = summary }
            let itemsByKey = Dictionary(grouping: source.decoded.items) {
                legUTCKey(tripID: source.tripID, sequence: $0.sequence, flight: $0.flight, depAirport: $0.depAirport, arrAirport: $0.arrAirport)
            }
            for (key, items) in itemsByKey {
                // Duplicate full leg keys within one observation are also ambiguous.
                timeObservationCounts[key, default: 0] += items.count
                guard items.count == 1, let item = items.first else { continue }
                let value = CrewAccessLegUTCTimes(startUtc: item.startUtc, endUtc: item.endUtc)
                times[key] = value
                if let context = source.context { scopedTimes["\(context)|\(key)"] = value }
            }
        }
        return LoadResult(
            byTripID: summaries.compactMapValues { $0.count == 1 ? $0.first : nil },
            byFileKey: byFileKey,
            legUTCTimesByKey: times.filter { timeObservationCounts[$0.key] == 1 },
            byScheduledContext: byContext,
            legUTCTimesByScheduledContext: scopedTimes
        )
    }

    // MARK: - Private helpers

    private static func buildSummary(
        tripId: String,
        fileKey: String,
        decoded: TripSummaryJSON
    ) -> CrewAccessTripSummary {
        var hotelByStation: [String: String] = [:]

        for detail in decoded.hotelDetails {
            let (station, name) = parseHotelDetail(detail)
            let key = normalizedStation(station)
            if !key.isEmpty && !name.isEmpty {
                hotelByStation[key] = HotelNameNormalizer.displayName(
                    station: key,
                    parsedName: name
                )
            }
        }

        // Legacy "Hotel details …" fallback: assign hotels to layover stations by position.
        let legacyDetails = decoded.hotelDetails.filter { $0.hasPrefix("Hotel details ") }
        if !legacyDetails.isEmpty {
            var idx = 0
            let sortedItems = decoded.items.sorted { $0.sequence < $1.sequence }
            for i in sortedItems.indices.dropLast() {
                guard idx < legacyDetails.count else { break }
                let item = sortedItems[i]
                let next = sortedItems[i + 1]
                guard let endDate = LegConnectionTextBuilder.parseUTC(item.endUtc),
                      let nextStart = LegConnectionTextBuilder.parseUTC(next.startUtc),
                      nextStart.timeIntervalSince(endDate) >= 180 * 60
                else { continue }
                let stationKey = normalizedStation(item.arrAirport)
                guard !stationKey.isEmpty, hotelByStation[stationKey] == nil else {
                    idx += 1; continue
                }
                let (_, name) = parseHotelDetail(legacyDetails[idx])
                if !name.isEmpty {
                    hotelByStation[stationKey] = HotelNameNormalizer.displayName(
                        station: stationKey,
                        parsedName: name
                    )
                }
                idx += 1
            }
        }

        return CrewAccessTripSummary(
            tripId: tripId,
            fileKey: fileKey,
            creditTime: decoded.creditTime?.trimmingCharacters(in: .whitespacesAndNewlines),
            tripDays: decoded.tripDays?.trimmingCharacters(in: .whitespacesAndNewlines),
            tafb: decoded.tafb?.trimmingCharacters(in: .whitespacesAndNewlines),
            hotelByStation: hotelByStation
        )
    }

    /// Normalized station key used in `CrewAccessTripSummary.hotelByStation`.
    /// Both iOS and iPad lookup sites must use this to match the stored keys.
    static func stationKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func normalizedStation(_ raw: String) -> String {
        stationKey(raw)
    }

    static func legUTCKey(
        tripID: String,
        sequence: Int,
        flight: String,
        depAirport: String,
        arrAirport: String
    ) -> String {
        [
            tripID, String(sequence), flight, depAirport, arrAirport
        ]
        .map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        .joined(separator: "|")
    }

    /// Parses "SGN: Caravelle Hotel +84-28-3823-4999 (15:30)" → ("SGN", "Caravelle Hotel").
    private static func parseHotelDetail(_ detail: String) -> (station: String, hotelName: String) {
        if detail.hasPrefix("Hotel details ") {
            return parseLegacyHotelDetail(detail)
        }
        guard let colonRange = detail.range(of: ": ") else {
            return (detail.trimmingCharacters(in: .whitespaces), "")
        }
        let station = String(detail[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        var rest = String(detail[colonRange.upperBound...])
        if let parenRange = rest.range(of: " (", options: .backwards) {
            rest = String(rest[..<parenRange.lowerBound])
        }
        let words = rest.split(separator: " ").map(String.init)
        var hotelWords: [String] = []
        for word in words {
            let dashCount = word.filter { $0 == "-" }.count
            if word.hasPrefix("+") || dashCount >= 2 { break }
            hotelWords.append(word)
        }
        return (station, hotelWords.joined(separator: " ").trimmingCharacters(in: .whitespaces))
    }

    private static func parseLegacyHotelDetail(_ detail: String) -> (station: String, hotelName: String) {
        guard let hotelRange = detail.range(of: "Hotel: ") else { return ("", "") }
        let afterHotel = String(detail[hotelRange.upperBound...])
        let hotelOnly: String
        if let transportRange = afterHotel.range(of: " Hotel Transport:") {
            hotelOnly = String(afterHotel[..<transportRange.lowerBound])
        } else {
            hotelOnly = afterHotel
        }
        let cleaned = hotelOnly
            .replacingOccurrences(of: " UPS Only", with: "")
            .replacingOccurrences(of: "UPS Only ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let words = cleaned.split(separator: " ").map(String.init)
        var hotelWords: [String] = []
        for word in words {
            let digitCount = word.filter(\.isNumber).count
            let dashCount = word.filter { $0 == "-" }.count
            if word.hasPrefix("+") || digitCount >= 3 || dashCount >= 2 { break }
            hotelWords.append(word)
        }
        return ("", hotelWords.joined(separator: " ").trimmingCharacters(in: .whitespaces))
    }

    // MARK: - JSON models (private)

    private struct TripSummaryJSON: Decodable {
        let tripId: String
        let creditTime: String?
        let tripDays: String?
        let tafb: String?
        let hotelDetails: [String]
        let items: [TripSummaryItemJSON]

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tripId       = try c.decode(String.self, forKey: .tripId)
            creditTime   = try c.decodeIfPresent(String.self, forKey: .creditTime)
            tripDays     = try c.decodeIfPresent(String.self, forKey: .tripDays)
            tafb         = try c.decodeIfPresent(String.self, forKey: .tafb)
            hotelDetails = (try? c.decodeIfPresent([String].self, forKey: .hotelDetails)) ?? []
            items        = (try? c.decodeIfPresent([TripSummaryItemJSON].self, forKey: .items)) ?? []
        }

        private enum CodingKeys: String, CodingKey {
            case tripId, creditTime, tripDays, tafb, hotelDetails, items
        }
    }

    private struct TripSummaryItemJSON: Decodable {
        let sequence: Int
        let flight: String
        let depAirport: String
        let arrAirport: String
        let startUtc: String
        let endUtc: String
        let stdUtc: String?
        let staUtc: String?
        let originalStdUtc: String?
        let originalStaUtc: String?
    }
}
