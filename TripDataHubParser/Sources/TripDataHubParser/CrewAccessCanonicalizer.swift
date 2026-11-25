import Foundation

public enum CrewAccessCanonicalizer {
    public nonisolated static func buildCrewAccessSchedule(from payload: CrewAccessTripJSON, modifiedAt: Date) -> PayPeriodSchedule? {
        let normalizedDate = normalizeTripInformationDateForDisplay(payload.tripInformationDate, fallbackDate: modifiedAt).dateString
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let tripDate = formatter.date(from: normalizedDate) else {
            return nil
        }

        let tripID = payload.tripId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let year = Calendar(identifier: .gregorian).component(.year, from: tripDate) % 100
        let month = Calendar(identifier: .gregorian).component(.month, from: tripDate)
        let label = String(format: "CA%02d-%02d-%@", year, month, tripID)

        let legs = payload.items.map { item in
            let stableID = item.stableLegId.flatMap(UUID.init(uuidString:)) ?? UUID()
            let currentDeparture = item.atdUtc ?? item.stdUtc ?? item.startUtc
            let currentArrival = item.ataUtc ?? item.staUtc ?? item.endUtc
            let scheduledDeparture = payload.schemaVersion >= 2 ? item.stdUtc : (item.stdUtc ?? item.startUtc)
            let scheduledArrival = payload.schemaVersion >= 2 ? item.staUtc : (item.staUtc ?? item.endUtc)
            return TripLeg(
                id: stableID,
                payPeriod: label,
                pairing: tripID,
                leg: item.sequence,
                flight: item.flight,
                depAirport: item.depAirport,
                depLocal: item.startLocalDisplay,
                arrAirport: item.arrAirport,
                arrLocal: item.endLocalDisplay,
                depUTC: currentDeparture,
                arrUTC: currentArrival,
                status: item.flight.caseInsensitiveCompare("GND") == .orderedSame
                    ? "GND"
                    : (item.deadhead ? "DH" : "-"),
                block: item.block,
                stdUTC: scheduledDeparture,
                staUTC: scheduledArrival,
                atdUTC: item.atdUtc,
                ataUTC: item.ataUtc,
                originalSTDUTC: payload.schemaVersion >= 2
                    ? item.originalStdUtc
                    : (item.originalStdUtc ?? item.stdUtc ?? item.startUtc),
                originalSTAUTC: payload.schemaVersion >= 2
                    ? item.originalStaUtc
                    : (item.originalStaUtc ?? item.staUtc ?? item.endUtc),
                scheduledDepartureObservedAtUTC: item.scheduledDepartureObservedAtUtc,
                scheduledArrivalObservedAtUTC: item.scheduledArrivalObservedAtUtc,
                actualDepartureObservedAtUTC: item.actualDepartureObservedAtUtc,
                actualArrivalObservedAtUTC: item.actualArrivalObservedAtUtc,
                tripImportedAtUTC: item.tripImportedAtUtc ?? payload.generatedAt,
                actualsImportedAtUTC: item.atdUtc != nil && item.ataUtc != nil
                    ? (item.actualsImportedAtUtc ?? payload.generatedAt)
                    : nil,
                aircraftType: item.aircraft,
                aircraftRegistration: item.tailNumber
            )
        }.sorted { lhs, rhs in
            if lhs.leg == rhs.leg {
                return (lhs.depUTC ?? lhs.depLocal) < (rhs.depUTC ?? rhs.depLocal)
            }
            return lhs.leg < rhs.leg
        }

        guard !legs.isEmpty else { return nil }

        return PayPeriodSchedule(
            id: label,
            label: label,
            tripCount: Set(legs.map(\.pairing)).count,
            legCount: legs.count,
            openTimeCount: 0,
            updatedAt: modifiedAt,
            legs: legs,
            openTimeTrips: []
        )
    }

    /// Combines one newly observed PDF generation with the durable per-leg history from the
    /// previous canonical JSON. The incoming PDF has already classified each endpoint by comparing
    /// its own Created UTC with its own DEP/ARR instant.
    ///
    /// Predecessor selection is two-tier. The Bid Period trip key is preferred, but a revision can
    /// move a trip across the 03:00 domicile-local Bid Period boundary, which changes that key. In
    /// that case the same-Trip-ID generation is still the right predecessor: without the fallback
    /// the merge silently returned `incoming`, dropping Original Scheduled and the manual
    /// registration in the very same transaction that tombstones the old artifact.
    public nonisolated static func mergeCrewAccessLegHistory(
        incoming: CrewAccessTripJSON,
        existingPayloads: [CrewAccessTripJSON]
    ) throws -> CrewAccessTripJSON {
        let incomingTripKey = crewAccessTripKey(
            tripID: incoming.tripId,
            tripInformationDate: incoming.tripInformationDate,
            fallbackDate: nil
        )
        let incomingTripID = normalizedCrewAccessTripID(incoming.tripId)
        guard !incomingTripID.isEmpty else { return incoming }

        // Never treat the incoming generation as its own predecessor. Exact equality, so a
        // genuinely different generation that happens to share a timestamp is still considered.
        let candidates = existingPayloads.filter {
            normalizedCrewAccessTripID($0.tripId) == incomingTripID && $0 != incoming
        }
        let sameBidPeriod = candidates.filter { candidate in
            guard let incomingTripKey else { return false }
            return crewAccessTripKey(
                tripID: candidate.tripId,
                tripInformationDate: candidate.tripInformationDate,
                fallbackDate: nil
            ) == incomingTripKey
        }
        // The cross-Bid-Period tier is bounded on purpose. Trip IDs are reused between Bid
        // Periods, so an unbounded same-Trip-ID lookup would attach a previous trip's Original
        // Scheduled times to an unrelated trip that merely reuses the identifier — exactly the
        // "wrong history is worse than new identity" failure the matching ladder exists to avoid.
        // A genuine boundary revision moves a trip by hours or a day or two; the next reuse of the
        // same Trip ID is a whole Bid Period (roughly eight weeks) away.
        let crossBidPeriod = candidates.filter {
            isPlausibleCrossBidPeriodRevision(incoming: incoming, candidate: $0)
        }
        let existing = latestCrewAccessPayload(in: sameBidPeriod)
            ?? latestCrewAccessPayload(in: crossBidPeriod)
        guard let existing else { return incoming }
        let incomingPDFCreatedUTC = incoming.pdfCreatedUtc.flatMap(UTCDateParsing.parse)

        var unmatchedExisting = Set(existing.items.indices)
        let mergedItems = try incoming.items.map { item in
            let matchedIndex = matchingExistingCrewAccessLegIndex(
                for: item,
                existingItems: existing.items,
                unmatchedIndices: unmatchedExisting
            )
            guard let matchedIndex else { return item }
            unmatchedExisting.remove(matchedIndex)
            return try mergeCrewAccessLegHistory(
                incoming: item,
                existing: existing.items[matchedIndex],
                incomingPDFCreatedUTC: incomingPDFCreatedUTC
            )
        }

        return CrewAccessTripJSON(
            schemaVersion: max(2, incoming.schemaVersion),
            source: incoming.source,
            sourceVersion: incoming.sourceVersion,
            mappingVersion: incoming.mappingVersion,
            generatedAt: incoming.generatedAt,
            pdfCreatedUtc: incoming.pdfCreatedUtc,
            tripId: incoming.tripId,
            tripInformationDate: incoming.tripInformationDate,
            creditTime: incoming.creditTime,
            tripDays: incoming.tripDays,
            tafb: incoming.tafb,
            dutyTotals: incoming.dutyTotals,
            hotelDetails: incoming.hotelDetails,
            crew: incoming.crew,
            items: mergedItems
        )
    }

    /// Matches only identities whose candidate set is unique. Sequence is context, never identity
    /// by itself: an inserted leg may shift every later sequence number. When no low-ambiguity
    /// match exists, retaining the incoming leg's new history is safer than attaching another
    /// physical leg's Scheduled/Actual values.
    private nonisolated static func matchingExistingCrewAccessLegIndex(
        for incoming: CrewAccessTripItemJSON,
        existingItems: [CrewAccessTripItemJSON],
        unmatchedIndices: Set<Int>
    ) -> Int? {
        func uniqueIndex(where predicate: (CrewAccessTripItemJSON) -> Bool) -> Int? {
            let matches = unmatchedIndices.filter { predicate(existingItems[$0]) }
            return matches.count == 1 ? matches.first : nil
        }

        let incomingStableID = incoming.stableLegId.map(normalizedCrewAccessLegToken)
        if let incomingStableID,
           let match = uniqueIndex(where: {
               $0.stableLegId.map(normalizedCrewAccessLegToken) == incomingStableID
           }) {
            return match
        }

        let sameFlight: (CrewAccessTripItemJSON) -> Bool = {
            normalizedCrewAccessLegToken($0.flight) == normalizedCrewAccessLegToken(incoming.flight)
        }
        let sameOrigin: (CrewAccessTripItemJSON) -> Bool = {
            normalizedCrewAccessLegToken($0.depAirport) == normalizedCrewAccessLegToken(incoming.depAirport)
        }
        let sameDestination: (CrewAccessTripItemJSON) -> Bool = {
            normalizedCrewAccessLegToken($0.arrAirport) == normalizedCrewAccessLegToken(incoming.arrAirport)
        }

        if let match = uniqueIndex(where: {
            $0.sequence == incoming.sequence
                && sameFlight($0)
                && sameOrigin($0)
                && sameDestination($0)
        }) {
            return match
        }
        if let match = uniqueIndex(where: {
            sameFlight($0) && sameOrigin($0) && sameDestination($0)
        }) {
            return match
        }
        if let match = uniqueIndex(where: {
            $0.sequence == incoming.sequence && sameOrigin($0) && sameDestination($0)
        }) {
            return match
        }

        let incomingDepartureDate = crewAccessOperationalDepartureUTCDate(incoming)
        if let incomingDepartureDate,
           let match = uniqueIndex(where: {
               $0.sequence == incoming.sequence
                   && sameOrigin($0)
                   && crewAccessOperationalDepartureUTCDate($0) == incomingDepartureDate
           }) {
            return match
        }

        return nil
    }

    private nonisolated static func crewAccessOperationalDepartureUTCDate(
        _ item: CrewAccessTripItemJSON
    ) -> String? {
        let value = item.stdUtc ?? item.atdUtc ?? item.startUtc
        guard value.count >= 10 else { return nil }
        let date = String(value.prefix(10))
        guard date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return date
    }

    private nonisolated static func mergeCrewAccessLegHistory(
        incoming: CrewAccessTripItemJSON,
        existing: CrewAccessTripItemJSON,
        incomingPDFCreatedUTC: Date?
    ) throws -> CrewAccessTripItemJSON {
        // Schema-v1 `startUtc` / `endUtc` are operational values and may already contain Actuals.
        // They are never promoted into the scheduled history block. A v1 payload may contribute an
        // explicitly stored Scheduled value, but absence stays absence so destructive identity can
        // fail closed instead of accepting an Actual that merely occupies an operational field.
        let legacyScheduledDeparture = existing.stdUtc ?? existing.originalStdUtc
        let legacyScheduledArrival = existing.staUtc ?? existing.originalStaUtc
        let scheduledDeparture = incoming.stdUtc ?? legacyScheduledDeparture
        let scheduledArrival = incoming.staUtc ?? legacyScheduledArrival
        let incomingHasActualDeparture = incoming.atdUtc != nil
        let incomingHasActualArrival = incoming.ataUtc != nil
        var actualDeparture = incoming.atdUtc ?? existing.atdUtc
        var actualArrival = incoming.ataUtc ?? existing.ataUtc

        if let incomingDepartureText = incoming.atdUtc,
           let parsedIncomingDeparture = UTCDateParsing.parse(incomingDepartureText),
           let scheduledDepartureText = scheduledDeparture,
           let parsedScheduledDeparture = UTCDateParsing.parse(scheduledDepartureText) {
            let enteredHHMM = utcHHMM(parsedIncomingDeparture)
            let resolvedDeparture = try CrewAccessActualTimeResolver.departure(
                enteredHHMM: enteredHHMM,
                scheduledDepartureUTC: parsedScheduledDeparture
            )
            actualDeparture = utcISO8601(resolvedDeparture)
        }

        if let incomingArrivalText = incoming.ataUtc,
           let parsedIncomingArrival = UTCDateParsing.parse(incomingArrivalText),
           let scheduledArrivalText = scheduledArrival,
           let parsedScheduledArrival = UTCDateParsing.parse(scheduledArrivalText) {
            let enteredArrivalHHMM = utcHHMM(parsedIncomingArrival)
            let resolvedArrival = try CrewAccessActualTimeResolver.arrival(
                enteredHHMM: enteredArrivalHHMM,
                scheduledArrivalUTC: parsedScheduledArrival
            )
            actualArrival = utcISO8601(resolvedArrival)
        }

        if incomingHasActualDeparture,
           !incomingHasActualArrival,
           let incomingPDFCreatedUTC,
           let historicalArrivalText = existing.ataUtc,
           let historicalArrivalUTC = UTCDateParsing.parse(historicalArrivalText),
           incomingPDFCreatedUTC >= historicalArrivalUTC {
            // INV-012 would classify this endpoint as Actual if it still represented the incoming
            // PDF's observation. A Scheduled arrival at the same or later Created instant therefore
            // supersedes the historical ATA; chronology alone cannot keep a completed-flight state.
            actualArrival = nil
        }

        let mergedActualsAreReversed: Bool = {
            guard let actualDeparture,
                  let actualArrival,
                  let departure = UTCDateParsing.parse(actualDeparture),
                  let arrival = UTCDateParsing.parse(actualArrival) else {
                return false
            }
            return arrival < departure
        }()

        if incomingHasActualDeparture && incomingHasActualArrival {
            // Both endpoints came from one incoming PDF generation, so chronology is a coherent
            // observation and must still fail closed when invalid.
            if mergedActualsAreReversed {
                throw CrewAccessActualTimeResolutionError.arrivalBeforeDeparture
            }
        } else if mergedActualsAreReversed {
            // INV-012 classifies endpoints independently. A partial incoming observation may carry
            // the other endpoint from history only while the two remain chronologically compatible.
            // If they conflict, keep the newer observed endpoint and retire the older counterpart;
            // never reject the new PDF by validating a synthetic cross-generation pair.
            if incomingHasActualDeparture {
                actualArrival = nil
            } else if incomingHasActualArrival {
                actualDeparture = nil
            }
        }

        let incomingIsScheduleOnly = incoming.atdUtc == nil && incoming.ataUtc == nil
        let incomingHasCompleteActuals = incoming.atdUtc != nil && incoming.ataUtc != nil
        let mergedHasCompleteActuals = actualDeparture != nil && actualArrival != nil

        return CrewAccessTripItemJSON(
            sequence: incoming.sequence,
            depAirport: incoming.depAirport,
            arrAirport: incoming.arrAirport,
            deadhead: incoming.deadhead,
            flight: incoming.flight,
            startUtc: actualDeparture ?? scheduledDeparture ?? incoming.startUtc,
            endUtc: actualArrival ?? scheduledArrival ?? incoming.endUtc,
            startLocalDisplay: incoming.startLocalDisplay,
            endLocalDisplay: incoming.endLocalDisplay,
            originTz: incoming.originTz,
            destinationTz: incoming.destinationTz,
            timeDerivation: incoming.timeDerivation,
            aircraft: incoming.aircraft,
            block: incoming.block,
            stdUtc: scheduledDeparture,
            staUtc: scheduledArrival,
            atdUtc: actualDeparture,
            ataUtc: actualArrival,
            tailNumber: incoming.tailNumber ?? existing.tailNumber,
            stableLegId: existing.stableLegId ?? incoming.stableLegId ?? UUID().uuidString,
            originalStdUtc: existing.originalStdUtc ?? legacyScheduledDeparture ?? incoming.originalStdUtc,
            originalStaUtc: existing.originalStaUtc ?? legacyScheduledArrival ?? incoming.originalStaUtc,
            scheduledDepartureObservedAtUtc: incoming.stdUtc != nil
                ? incoming.scheduledDepartureObservedAtUtc
                : existing.scheduledDepartureObservedAtUtc,
            scheduledArrivalObservedAtUtc: incoming.staUtc != nil
                ? incoming.scheduledArrivalObservedAtUtc
                : existing.scheduledArrivalObservedAtUtc,
            actualDepartureObservedAtUtc: incomingHasActualDeparture
                ? incoming.actualDepartureObservedAtUtc
                : (actualDeparture == nil ? nil : existing.actualDepartureObservedAtUtc),
            actualArrivalObservedAtUtc: incomingHasActualArrival
                ? incoming.actualArrivalObservedAtUtc
                : (actualArrival == nil ? nil : existing.actualArrivalObservedAtUtc),
            tripImportedAtUtc: incomingIsScheduleOnly
                ? incoming.tripImportedAtUtc
                : (existing.tripImportedAtUtc ?? incoming.tripImportedAtUtc),
            actualsImportedAtUtc: mergedHasCompleteActuals
                ? (incomingHasCompleteActuals
                    ? incoming.actualsImportedAtUtc
                    : existing.actualsImportedAtUtc)
                : nil
        )
    }

    private nonisolated static func utcHHMM(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private nonisolated static func utcISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    private nonisolated static func normalizedCrewAccessLegToken(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// How far apart two same-Trip-ID generations may sit and still be treated as the same trip
    /// across a Bid Period boundary. Bid Periods are roughly eight weeks, so this window is far
    /// too small to reach the next reuse of the same Trip ID.
    private nonisolated static let crossBidPeriodRevisionWindow: TimeInterval = 7 * 24 * 60 * 60

    private nonisolated static func isPlausibleCrossBidPeriodRevision(
        incoming: CrewAccessTripJSON,
        candidate: CrewAccessTripJSON
    ) -> Bool {
        guard let incomingStart = earliestPlannedDepartureInstant(in: incoming),
              let candidateStart = earliestPlannedDepartureInstant(in: candidate) else {
            return false
        }
        return abs(incomingStart.timeIntervalSince(candidateStart)) <= crossBidPeriodRevisionWindow
    }

    /// Scheduled-preferred, matching the identity ordering in INV-012.
    private nonisolated static func earliestPlannedDepartureInstant(
        in payload: CrewAccessTripJSON
    ) -> Date? {
        payload.items
            .compactMap {
                UTCDateParsing.parse($0.stdUtc ?? $0.originalStdUtc ?? $0.startUtc)
            }
            .min()
    }

    /// The most recently generated payload in `candidates`.
    ///
    /// `generatedAt` is compared as an instant, not as a string. Lexicographic ordering happens to
    /// work for a single ISO-8601 UTC format, but payloads reaching this code path do not all come
    /// from our own writer — the Bid Period import fixture carries an external `exportedAt` — and a
    /// format difference would have silently selected the wrong predecessor. The string comparison
    /// remains only as a deterministic tiebreak for unparseable values.
    private nonisolated static func latestCrewAccessPayload(
        in candidates: [CrewAccessTripJSON]
    ) -> CrewAccessTripJSON? {
        candidates.max { lhs, rhs in
            let lhsDate = UTCDateParsing.parse(lhs.generatedAt)
            let rhsDate = UTCDateParsing.parse(rhs.generatedAt)
            switch (lhsDate, rhsDate) {
            case let (l?, r?):
                return l == r ? lhs.generatedAt < rhs.generatedAt : l < r
            case (nil, _?):
                return true
            case (_?, nil):
                return false
            case (nil, nil):
                return lhs.generatedAt < rhs.generatedAt
            }
        }
    }
}
