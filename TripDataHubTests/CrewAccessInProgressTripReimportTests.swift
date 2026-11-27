import CloudKit
import Combine
import UserNotifications
import XCTest
@testable import TripDataHub

/// Re-importing a trip that changed while it was in progress.
///
/// The user case: a trip is published as `ANC–SZX → SZX–ANC (DH)`, the pilot flies the first leg,
/// crew scheduling rebuilds the rest as `ANC–SZX → SZX–HKG (GND) → HKG–ANC`, and the pilot imports
/// the new CrewAccess PDF. Same Trip ID, same start date, same Bid Period. The first Confirm
/// sometimes left the Timeline empty — the old trip removed and the new one never showing — and
/// only a second import of the same PDF fixed it.
///
/// The failure was a race, not a parse: `confirmPendingImport` committed the new JSON locally and
/// uploaded it asynchronously, and a foreground/startup sync landing in that window applied the
/// remote tombstone for the file name being replaced. Because the JSON is the Timeline's source of
/// truth (INV-006), reconcile then rebuilt a Timeline without the trip.
///
/// Committed fixtures are synthetic. The opt-in A70393R acceptance test reads externally supplied
/// private fixture paths from environment variables; real schedule data is never copied here.
@MainActor
final class CrewAccessInProgressTripReimportTests: XCTestCase {

    private let gemsID = "5550001"
    private let tripID = "T900026"
    private let tripInformationDate = "2026-07-20"
    private var devices: [Device] = []
    private var retentionSelectionToRestore: String??

    override func tearDown() {
        for device in devices {
            try? FileManager.default.removeItem(at: device.importsDirectory)
            UserDefaults().removePersistentDomain(forName: device.defaultsSuiteName)
        }
        devices = []
        if let retentionSelectionToRestore {
            if let value = retentionSelectionToRestore {
                UserDefaults.standard.set(value, forKey: AppViewModel.crewAccessRetentionSelectionKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AppViewModel.crewAccessRetentionSelectionKey)
            }
        }
        retentionSelectionToRestore = nil
        super.tearDown()
    }

    // MARK: - 1. Same Trip ID replacement for an in-progress trip

    /// One Confirm must leave the whole new trip on the Timeline, including the GND segment and
    /// including the case where the first leg has already been flown.
    func test_inProgressTripReplacement_keepsAllNewLegsAfterOneConfirm() async throws {
        let harness = try makeHarness()
        let vm = harness.device.viewModel

        await harness.confirm(payload: originalTrip())
        XCTAssertEqual(
            legs(in: vm, pairing: tripID).map(\.flight),
            ["61", "8801"],
            "precondition: the original two-leg trip is on the Timeline"
        )

        await harness.confirm(payload: revisedTrip())

        let revisedLegs = legs(in: vm, pairing: tripID)
        XCTAssertEqual(
            revisedLegs.map(\.flight),
            ["61", "GND", "62"],
            "one Confirm must produce the full three-leg revision, GND included"
        )
        XCTAssertEqual(
            revisedLegs.first(where: { $0.flight == "GND" })?.status,
            "GND",
            "the ground segment must keep its GND status"
        )
        XCTAssertFalse(
            revisedLegs.contains { $0.flight == "8801" },
            "the superseded deadhead leg must be gone"
        )
        XCTAssertFalse(
            (vm.crewAccessImportMessage ?? "").hasPrefix("Import failed"),
            "the import must report success: \(vm.crewAccessImportMessage ?? "nil")"
        )
    }

    /// The Timeline source both platform surfaces read is `crewAccessSchedules`, and both refresh
    /// off `scheduleDataRevision`. Regression cover for INV-005: iPhone `TimelineTabView` and iPad
    /// `IPadTimelineSidebarView` must see the same updated trip.
    func test_inProgressTripReplacement_publishesToBothTimelineSurfaces() async throws {
        let harness = try makeHarness()
        let vm = harness.device.viewModel

        await harness.confirm(payload: originalTrip())
        let revisionBefore = vm.scheduleDataRevision

        await harness.confirm(payload: revisedTrip())

        XCTAssertGreaterThan(
            vm.scheduleDataRevision,
            revisionBefore,
            "both Timeline surfaces refresh on scheduleDataRevision; it must advance"
        )
        // The shared source read by TimelineTabView and iPadTimelineSidebarView.
        let sidebarLegs = vm.crewAccessSchedules
            .flatMap(\.legs)
            .filter { $0.pairing == tripID }
            .sorted { $0.leg < $1.leg }
        XCTAssertEqual(sidebarLegs.map(\.flight), ["61", "GND", "62"])
        XCTAssertEqual(
            sidebarLegs.map(\.flight),
            legs(in: vm, pairing: tripID).map(\.flight),
            "crewAccessSchedules and the merged schedules array must not diverge"
        )
    }

    func test_manualRegistrationSurvivesReimportReconcileAndRelaunch() async throws {
        let harness = try makeHarness(name: "registration-original")
        await harness.confirm(payload: originalTrip())
        let firstLeg = try XCTUnwrap(legs(in: harness.device.viewModel, pairing: tripID).first)

        try await harness.device.viewModel.updateCrewAccessRegistration(
            for: firstLeg,
            registration: "n605up"
        )
        await harness.device.viewModel.reconcileCrewAccessSchedulesWithImportFiles()
        XCTAssertEqual(
            legs(in: harness.device.viewModel, pairing: tripID).first?.aircraftRegistration,
            "N605UP"
        )

        await harness.confirm(payload: revisedTrip())
        XCTAssertEqual(
            legs(in: harness.device.viewModel, pairing: tripID).first?.aircraftRegistration,
            "N605UP",
            "re-import must retain manual registration"
        )

        let relaunched = try makeHarness(
            name: "registration-relaunched",
            cloud: harness.cloud,
            importsDirectory: harness.device.importsDirectory
        )
        await relaunched.device.viewModel.reconcileCrewAccessSchedulesWithImportFiles()
        XCTAssertEqual(
            legs(in: relaunched.device.viewModel, pairing: tripID).first?.aircraftRegistration,
            "N605UP"
        )
    }

    func test_realA70393R_preservesScheduleActualExportAndRelaunch() async throws {
        // Opt-in only, and only via explicit environment variables. There is deliberately no
        // default path: guessing at `~/Desktop` / `~/Downloads` made this test silently
        // machine-specific, so "acceptance passed" was only ever true on one developer's laptop
        // while CI and every other machine skipped it without saying so.
        let environment = ProcessInfo.processInfo.environment
        guard let pdfPath = environment["TDH_REAL_A70393R_PDF"],
              let bpJSONPath = environment["TDH_REAL_A70393R_BP_JSON"] else {
            throw XCTSkip(
                "Private-fixture acceptance is opt-in. Set TDH_REAL_A70393R_PDF and "
                + "TDH_REAL_A70393R_BP_JSON to absolute paths to run it."
            )
        }
        let pdfURL = URL(fileURLWithPath: pdfPath)
        let bpJSONURL = URL(fileURLWithPath: bpJSONPath)
        guard FileManager.default.fileExists(atPath: pdfURL.path),
              FileManager.default.fileExists(atPath: bpJSONURL.path) else {
            throw XCTSkip(
                "TDH_REAL_A70393R_PDF / TDH_REAL_A70393R_BP_JSON are set but do not point at "
                + "existing files."
            )
        }

        let preTrip = try Self.a70393RPreTripPayload(
            from: Data(contentsOf: bpJSONURL)
        )
        let draft = CrewAccessPDFImportService().analyzeTrip(
            pdfData: try Data(contentsOf: pdfURL),
            sourceFileName: pdfURL.lastPathComponent
        )
        XCTAssertTrue(draft.errors.isEmpty, draft.errors.map(\.message).joined(separator: " | "))
        let postTrip = try XCTUnwrap(draft.jsonPayload)
        XCTAssertEqual(postTrip.tripId, "A70393R")
        XCTAssertEqual(postTrip.pdfCreatedUtc, "2026-08-09T02:15:00Z")

        let harness = try makeHarness(name: "real-a70393r")
        await harness.confirm(payload: preTrip)
        await harness.confirm(payload: postTrip)
        await harness.device.viewModel.reconcileCrewAccessSchedulesWithImportFiles()

        let immediateLegs = legs(in: harness.device.viewModel, pairing: "A70393R")
        try Self.assertA70393RCanonicalLegs(immediateLegs)

        let canonicalURL = try XCTUnwrap(
            (try FileManager.default.contentsOfDirectory(
                at: harness.device.importsDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )).first { $0.pathExtension.lowercased() == "json" }
        )
        let canonical = try JSONDecoder().decode(
            CrewAccessTripJSON.self,
            from: Data(contentsOf: canonicalURL)
        )
        let canonicalSchedule = try XCTUnwrap(
            AppViewModel.buildCrewAccessSchedule(from: canonical, modifiedAt: Date(), domicile: "ANC")
        )
        try Self.assertA70393RCanonicalLegs(canonicalSchedule.legs)

        let exportedFlights = try TripJSONExportService.publicEvents(
            payload: canonical,
            schedule: canonicalSchedule,
            tripID: "trip-a70393r-2026-08-05"
        ).filter { $0.type == .flight || $0.type == .deadhead }
        XCTAssertEqual(exportedFlights.count, 2)
        try Self.assertA70393RExport(exportedFlights)

        let relaunched = try makeHarness(
            name: "real-a70393r-relaunched",
            cloud: harness.cloud,
            importsDirectory: harness.device.importsDirectory
        )
        await relaunched.device.viewModel.reconcileCrewAccessSchedulesWithImportFiles()
        try Self.assertA70393RCanonicalLegs(
            legs(in: relaunched.device.viewModel, pairing: "A70393R")
        )
    }

    /// A schedule change may retain the pairing while changing both its schedule ID and its Bid
    /// Period identity. The old implementation captured the old candidate before mutation, then
    /// re-resolved it *after* reconcile by pairing. That selected the incoming schedule and deleted
    /// both JSON generations, producing the exact "first import empty, second import works" bug.
    func test_timeOverlapWithSharedPairing_deletesOnlyPreImportArtifactAfterOneConfirm() async throws {
        let harness = try makeHarness()
        let vm = harness.device.viewModel
        let oldPayload = crossBidPeriodOldTrip()
        let newPayload = crossBidPeriodReplacementTrip()
        let oldSchedule = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: oldPayload, modifiedAt: Date(), domicile: "ANC"))
        let newSchedule = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: newPayload, modifiedAt: Date(), domicile: "ANC"))
        XCTAssertNotEqual(oldSchedule.id, newSchedule.id, "precondition: schedule IDs differ")

        await harness.confirm(payload: oldPayload)
        vm.pendingImport = Self.pendingImport(for: newPayload)
        let candidates = vm.pendingImportReplacementCandidates
        XCTAssertEqual(candidates.map(\.id), [oldSchedule.id])
        guard case .timeOverlap = try XCTUnwrap(candidates.first).reason else {
            return XCTFail("precondition: shared pairing crosses BP identity and is a time-overlap candidate")
        }

        await vm.confirmPendingImport()
        await harness.settle()

        XCTAssertEqual(vm.crewAccessSchedules.filter { $0.id == oldSchedule.id }.count, 0)
        XCTAssertEqual(vm.crewAccessSchedules.filter { $0.id == newSchedule.id }.count, 1)
        XCTAssertEqual(vm.schedules.filter { $0.id == oldSchedule.id }.count, 0)
        XCTAssertEqual(vm.schedules.filter { $0.id == newSchedule.id }.count, 1)
        XCTAssertEqual(
            harness.device.localFileNames(),
            [Self.fileName(tripID: newPayload.tripId, date: newPayload.tripInformationDate)],
            "the incoming JSON must survive while the exact pre-import JSON is removed"
        )
        XCTAssertFalse((vm.crewAccessImportMessage ?? "").hasPrefix("Import failed"))

        await vm.reconcileCrewAccessSchedulesWithImportFiles()
        XCTAssertEqual(vm.crewAccessSchedules.filter { $0.id == newSchedule.id }.count, 1)

        let oldFileName = Self.fileName(tripID: oldPayload.tripId, date: oldPayload.tripInformationDate)
        let newFileName = Self.fileName(tripID: newPayload.tripId, date: newPayload.tripInformationDate)
        let oldIsTombstoned = await harness.cloud.isTombstoned(fileName: oldFileName)
        let newIsTombstoned = await harness.cloud.isTombstoned(fileName: newFileName)
        let liveGeneration = await harness.cloud.liveGeneratedAt(tripID: newPayload.tripId)
        XCTAssertTrue(oldIsTombstoned)
        XCTAssertFalse(newIsTombstoned)
        XCTAssertEqual(liveGeneration, newPayload.generatedAt)
    }

    /// Replacement identity is Scheduled-first on both sides of the comparison (INV-012).
    ///
    /// BP26-05 starts 2026-07-12 03:00 ANC-local, i.e. 2026-07-12T11:00Z in July. This trip is
    /// scheduled out at 09:00Z — inside BP26-04 — and actually departs four hours late at 13:00Z,
    /// which lands in BP26-05. The delay is ordinary; the Bid Period boundary it happens to cross
    /// is not.
    ///
    /// `crewAccessTripKeys(for:domicile:)` resolves the *existing* schedule Scheduled-first. The
    /// incoming side used to be derived from `startUtc`, which resolves Actual-first after the
    /// merge, so the two halves of the same comparison disagreed. The same-Trip-ID branch then
    /// missed and the trip fell through to `.timeOverlap`, routing an ordinary re-import of the
    /// same trip down the destructive replacement path.
    ///
    /// The two generations carry different information dates on purpose: that is what makes their
    /// schedule IDs differ, which is the only way to reach the Bid Period key comparison at all.
    func test_lateDepartureCrossingBidPeriodBoundaryStillClassifiesAsSameTripID() async throws {
        // Pinned inside the trip's own Bid Period so retention cannot prune the first generation
        // out from under the comparison.
        let harness = try makeHarness(
            name: "bp-boundary-actual",
            retentionReferenceDate: Self.date("2026-07-12T20:00:00Z")
        )
        let vm = harness.device.viewModel

        let scheduledGeneration = Self.trip(
            tripID: "T900042",
            tripInformationDate: "2026-06-30",
            generatedAt: "2026-06-30T12:00:00Z",
            items: [
                Self.item(
                    sequence: 1,
                    from: "ANC",
                    to: "CVG",
                    flight: "5X900",
                    startUtc: "2026-07-12T09:00:00Z",
                    endUtc: "2026-07-12T15:00:00Z",
                    stdUtc: "2026-07-12T09:00:00Z",
                    staUtc: "2026-07-12T15:00:00Z"
                )
            ]
        )

        // Post-flight generation: the schedule is unchanged, only the actuals are new. `startUtc`
        // and `endUtc` follow the display resolution and therefore carry the actual instants.
        let flownGeneration = Self.trip(
            tripID: "T900042",
            tripInformationDate: "2026-07-12",
            generatedAt: "2026-07-12T20:00:00Z",
            items: [
                Self.item(
                    sequence: 1,
                    from: "ANC",
                    to: "CVG",
                    flight: "5X900",
                    startUtc: "2026-07-12T13:00:00Z",
                    endUtc: "2026-07-12T19:00:00Z",
                    stdUtc: "2026-07-12T09:00:00Z",
                    staUtc: "2026-07-12T15:00:00Z",
                    atdUtc: "2026-07-12T13:00:00Z",
                    ataUtc: "2026-07-12T19:00:00Z"
                )
            ]
        )

        let scheduledSchedule = try XCTUnwrap(
            AppViewModel.buildCrewAccessSchedule(from: scheduledGeneration, modifiedAt: Date(), domicile: "ANC")
        )
        let flownSchedule = try XCTUnwrap(
            AppViewModel.buildCrewAccessSchedule(from: flownGeneration, modifiedAt: Date(), domicile: "ANC")
        )
        XCTAssertEqual(
            scheduledSchedule.id,
            flownSchedule.id,
            "Canonical identity follows Scheduled departure, regardless of information-date labels or Actual delay"
        )
        XCTAssertNotEqual(
            bidPeriod(for: Self.date("2026-07-12T09:00:00Z"), domicile: "ANC")?.id,
            bidPeriod(for: Self.date("2026-07-12T13:00:00Z"), domicile: "ANC")?.id,
            "precondition: the scheduled and actual departures straddle a Bid Period boundary"
        )

        await harness.confirm(payload: scheduledGeneration)
        vm.pendingImport = Self.pendingImport(for: flownGeneration)

        let candidates = vm.pendingImportReplacementCandidates
        XCTAssertEqual(candidates.count, 1)
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate.id, scheduledSchedule.id)
        guard case .sameTripID = candidate.reason else {
            return XCTFail(
                "a late departure must not reclassify a same-Trip-ID replacement as a time overlap; "
                    + "got \(candidate.reason)"
            )
        }
    }

    func test_timeOverlapWithSharedPairing_survivesRelaunchReconcile() async throws {
        let harness = try makeHarness(name: "original")
        let newPayload = crossBidPeriodReplacementTrip()
        let newSchedule = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: newPayload, modifiedAt: Date(), domicile: "ANC"))
        await harness.confirm(payload: crossBidPeriodOldTrip())
        await harness.confirm(payload: newPayload)

        let relaunched = try makeHarness(
            name: "relaunched",
            cloud: harness.cloud,
            importsDirectory: harness.device.importsDirectory
        )
        await relaunched.device.viewModel.reconcileCrewAccessSchedulesWithImportFiles()

        XCTAssertEqual(
            relaunched.device.viewModel.crewAccessSchedules.filter { $0.id == newSchedule.id }.count,
            1,
            "a second import must not be required after app relaunch"
        )
        XCTAssertEqual(relaunched.device.localFileNames(), [
            Self.fileName(tripID: newPayload.tripId, date: newPayload.tripInformationDate)
        ])
    }

    // MARK: - 2. Tombstone conflict

    /// A foreground sync raised while the import transaction is open must not run against the
    /// half-committed import — and must not be dropped either.
    func test_syncDuringImportTransaction_isDeferredNotLost() async throws {
        let harness = try makeHarness()
        let vm = harness.device.viewModel
        await harness.confirm(payload: originalTrip())

        // Hold the new generation's upload so the transaction stays open, exactly like a slow
        // CloudKit write.
        await harness.cloud.setUploadsPaused(true)
        harness.device.viewModel.pendingImport = Self.pendingImport(for: revisedTrip())
        await vm.confirmPendingImport()
        XCTAssertTrue(vm.isCrewAccessImportTransactionActive, "precondition: the upload is still in flight")

        // Another device tombstones the file name being replaced, then this device foregrounds.
        await harness.cloud.tombstoneAll(tripID: tripID)
        await vm.syncCrewAccessDeviceData(reason: "foreground")

        XCTAssertEqual(
            legs(in: vm, pairing: tripID).map(\.flight),
            ["61", "GND", "62"],
            "a sync during the import transaction must not empty the Timeline"
        )
        XCTAssertTrue(
            harness.device.localFileNames().contains(Self.fileName(tripID: tripID, date: tripInformationDate)),
            "the source JSON must survive the deferred sync"
        )

        // Releasing the upload closes the transaction and replays the deferred sync exactly once.
        await harness.cloud.setUploadsPaused(false)
        let cloud = harness.cloud
        let watchedTripID = tripID
        await awaitOrFail("CloudKit converges on the new generation") {
            await cloud.waitUntilLive(tripID: watchedTripID)
        }
        await harness.settle()

        XCTAssertEqual(
            legs(in: vm, pairing: tripID).map(\.flight),
            ["61", "GND", "62"],
            "the replayed sync must not undo the import either"
        )
        let liveGeneration = await harness.cloud.liveGeneratedAt(tripID: tripID)
        XCTAssertEqual(liveGeneration, Self.revisedGeneratedAt, "CloudKit must end on the new generation")
    }

    func test_T4_replacementUsesOneConfirmationOneTransactionAndOneInvalidationSeam() async throws {
        let spy = ReplacementInvalidationSpy()
        let harness = try makeHarness(
            replacementDerivedStateInvalidator: { await spy.recordCall() }
        )
        let vm = harness.device.viewModel
        await harness.confirm(payload: originalTrip())
        let callsAfterNewImport = await spy.callCount()
        XCTAssertEqual(callsAfterNewImport, 0, "new import must not use the replacement seam")

        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let expectedIDs = Set(vm.pendingImportReplacementCandidates.map(\.id))
        XCTAssertFalse(expectedIDs.isEmpty, "precondition: the revision is a replacement")
        let transactionsBefore = vm.crewAccessImportTransactionStartCount

        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: expectedIDs)
        await harness.settle()

        XCTAssertTrue(confirmed)
        XCTAssertEqual(vm.crewAccessImportTransactionStartCount - transactionsBefore, 1)
        let replacementCalls = await spy.callCount()
        XCTAssertEqual(replacementCalls, 1)
        XCTAssertNil(vm.pendingImport)
        XCTAssertEqual(legs(in: vm, pairing: tripID).map(\.flight), ["61", "GND", "62"])
    }

    func test_T25_replacementUsesCenteredAlertWithCapturedCandidatesAndOneFinalConfirmation() throws {
        let sameTrip = AppViewModel.TripImportReplacementCandidate(
            id: "schedule-12165",
            tripId: "12165",
            pairings: ["12165"],
            reason: .sameTripID
        )
        let overlap = AppViewModel.TripImportReplacementCandidate(
            id: "schedule-44321",
            tripId: "44321",
            pairings: ["44321"],
            reason: .timeOverlap
        )
        let importID = UUID()
        let confirmation = try XCTUnwrap(ImportReplacementConfirmation(
            importID: importID, candidates: [sameTrip, overlap]
        ))

        XCTAssertEqual(
            confirmation.expectedReplacementIDs,
            ["schedule-12165", "schedule-44321"]
        )
        XCTAssertTrue(confirmation.message.contains("Trip 12165 already exists."))
        XCTAssertTrue(confirmation.message.contains("Trip 44321 overlaps this import."))
        XCTAssertTrue(confirmation.message.contains("will replace the current version"))
        XCTAssertTrue(confirmation.message.contains("removed from Timeline and synced devices"))
        XCTAssertEqual(confirmation.expectedImportID, importID)
        XCTAssertNil(ImportReplacementConfirmation(importID: importID, candidates: []))
        let otherSession = try XCTUnwrap(ImportReplacementConfirmation(importID: UUID(), candidates: [sameTrip, overlap]))
        XCTAssertNotEqual(confirmation.id, otherSession.id)

        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("TripDataHub/Views/ImportPreviewView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("primaryTitle: replacements.isEmpty ? \"Import\" : \"Replace Trip\""))
        XCTAssertTrue(source.contains("if replacements.isEmpty"))
        XCTAssertTrue(source.contains(".alert(item: $replacementConfirmation)"))
        XCTAssertFalse(source.contains(".confirmationDialog"))

        let previewButtonStart = try XCTUnwrap(
            source.range(of: "primaryTitle: replacements.isEmpty ? \"Import\" : \"Replace Trip\"")
        ).lowerBound
        let previewButtonEnd = try XCTUnwrap(
            source.range(of: "onCancel:", range: previewButtonStart..<source.endIndex)
        ).lowerBound
        let previewButtonSource = source[previewButtonStart..<previewButtonEnd]
        XCTAssertEqual(previewButtonSource.components(separatedBy: "confirmPendingImport").count - 1, 1)
        XCTAssertTrue(previewButtonSource.contains("replacementConfirmation ="))

        let alertStart = try XCTUnwrap(
            source.range(of: ".alert(item: $replacementConfirmation)")
        ).lowerBound
        let alertEnd = try XCTUnwrap(
            source.range(of: "private func preview", range: alertStart..<source.endIndex)
        ).lowerBound
        let alertSource = source[alertStart..<alertEnd]
        XCTAssertEqual(alertSource.components(separatedBy: "confirmPendingImport").count - 1, 1)
        XCTAssertTrue(alertSource.contains("expectedReplacementIDs: confirmation.expectedReplacementIDs"))
        XCTAssertTrue(alertSource.contains("expectedImportID: confirmation.expectedImportID"))
        XCTAssertFalse(alertSource.contains("dismiss()"))
        XCTAssertFalse(previewButtonSource.contains("dismiss()"))
    }

    func test_confirmFailureDiagnosticsAreVisibleAndBranchSpecific() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let previewSource = try String(
            contentsOf: projectRoot.appendingPathComponent("TripDataHub/Views/ImportPreviewView.swift"),
            encoding: .utf8
        )
        let viewModelSource = try String(
            contentsOf: projectRoot.appendingPathComponent("TripDataHub/ViewModels/AppViewModel.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(previewSource.contains("Section(\"Import Issue\")"))
        XCTAssertTrue(previewSource.contains("ImportPreviewStatusPolicy.actionableMessage"))
        XCTAssertTrue(previewSource.contains("viewModel.crewAccessImportMessage"))
        for reason in [
            "reason=invalid_preview",
            "reason=replacement_drift",
            "reason=commit_verification",
            "reason=transaction_failure"
        ] {
            XCTAssertEqual(
                viewModelSource.components(separatedBy: reason).count - 1,
                1,
                "confirm exit reason must have exactly one dedicated logger line: \(reason)"
            )
        }
    }

    func test_T7_replacementInvalidatesAllOldNextReportNotifications() async throws {
        let notifications = ReimportNotificationSpy()
        let harness = try makeHarness(
            replacementDerivedStateInvalidator: nil,
            notificationService: notifications,
            flightCountdownCoordinator: FlightCountdownCoordinator(
                snapshotClient: ReimportSnapshotNoop()
            )
        )
        let vm = harness.device.viewModel
        await harness.confirm(payload: originalTrip())
        await notifications.seedOldNotifications([
            "nextreport.12165.old.pending",
            "nextreport.12165.old.delivered"
        ])

        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let expectedIDs = Set(vm.pendingImportReplacementCandidates.map(\.id))
        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: expectedIDs)
        await harness.settle()

        XCTAssertTrue(confirmed)
        let invalidationCount = await notifications.invalidationCount()
        let oldNotificationIDs = await notifications.oldNotificationIDs()
        XCTAssertEqual(invalidationCount, 1)
        XCTAssertEqual(oldNotificationIDs, [])
    }

    func test_T30_pendingImportNilClosesPreviewWhileNotificationRescheduleIsStillSuspended() async throws {
        let notifications = SuspendedRescheduleNotificationService()
        let harness = try makeHarness(notificationService: notifications)
        let vm = harness.device.viewModel
        await harness.confirm(payload: originalTrip())

        // The very first post-commit suspension must already own no actionable Preview.
        await notifications.suspendReschedule(afterPassingCalls: 0)
        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let expectedIDs = Set(vm.pendingImportReplacementCandidates.map(\.id))
        let confirmation = Task {
            await vm.confirmPendingImport(expectedReplacementIDs: expectedIDs)
        }

        await notifications.waitUntilRescheduleIsSuspended()

        XCTAssertNil(vm.pendingImport, "the durable local commit clears pendingImport before notification reschedule returns")
        XCTAssertFalse(
            ImportPreviewPresentationPolicy.browserPreviewIsPresented(
                pendingImportID: vm.pendingImport?.id,
                presentsImportPreview: true
            ),
            "Browser Preview must close from pendingImport state without waiting for dismiss()"
        )
        XCTAssertFalse(
            ImportPreviewPresentationPolicy.externalPreviewIsPresented(
                pendingImportID: vm.pendingImport?.id,
                browserIsPresented: false
            ),
            "external Preview must close while confirmPendingImport is still awaiting notifications"
        )

        await notifications.resumeSuspendedReschedule()
        let confirmed = await confirmation.value
        XCTAssertTrue(confirmed)
    }

    func test_newImportFinalizesBeforeFirstNotificationAndPreservesSubsequentPreview() async throws {
        try await assertPostCommitPreviewOwnership(isReplacement: false)
    }

    func test_replacementFinalizesBeforeFirstNotificationAndPreservesSubsequentPreview() async throws {
        try await assertPostCommitPreviewOwnership(isReplacement: true)
    }

    private func assertPostCommitPreviewOwnership(isReplacement: Bool) async throws {
        let notifications = SuspendedRescheduleNotificationService()
        let firstPDF = Data("synthetic first confirmation".utf8)
        let nextPDF = Data("synthetic subsequent confirmation".utf8)
        let service = ReimportRoutedImportService(payloadsByData: [
            firstPDF: isReplacement ? revisedTrip() : originalTrip(),
            nextPDF: Self.trip(
                tripID: Self.raceDecoyTripID, tripInformationDate: Self.raceDecoyTripDate,
                generatedAt: Self.revisedGeneratedAt,
                items: [
                    Self.item(sequence: 1, from: "ANC", to: "ORD", flight: "990", startUtc: "2026-07-22T06:00:00Z", endUtc: "2026-07-22T12:00:00Z"),
                    Self.item(sequence: 2, from: "ORD", to: "ANC", flight: "991", startUtc: "2026-07-23T06:00:00Z", endUtc: "2026-07-23T12:00:00Z")
                ]
            )
        ])
        let harness = try makeHarness(crewAccessImportService: service, notificationService: notifications)
        let vm = harness.device.viewModel
        if isReplacement { await harness.confirm(payload: originalTrip()) }
        await notifications.suspendReschedule(afterPassingCalls: 0)
        defer { Task { await notifications.resumeSuspendedReschedule() } }
        let firstAccepted = await vm.importCrewAccessPDFData(firstPDF, sourceFileName: "first.pdf")
        XCTAssertTrue(firstAccepted)
        let first = try XCTUnwrap(vm.pendingImport)
        let targets = Set(vm.pendingImportReplacementCandidates.map(\.id))
        let transactionsBefore = vm.crewAccessImportTransactionStartCount
        let confirmation = Task {
            await vm.confirmPendingImport(expectedImportID: first.id, expectedReplacementIDs: targets)
        }
        await notifications.waitUntilRescheduleIsSuspended()

        XCTAssertNil(vm.pendingImport)
        XCTAssertTrue(vm.pendingImportReplacementCandidates.isEmpty)
        XCTAssertTrue(vm.isCrewAccessImportTransactionActive)
        XCTAssertEqual(vm.confirmingImportID, first.id)
        XCTAssertFalse(vm.canConfirmPendingImport)
        XCTAssertEqual(vm.lastImportDidReplaceExistingTrip, isReplacement)
        let displayLabel = try XCTUnwrap(first.parsedSchedule?.label)
        XCTAssertEqual(vm.lastImportSummaryMessage, isReplacement
            ? "Updated existing CrewAccess trip \(displayLabel)."
            : "Imported new CrewAccess trip \(displayLabel).")
        XCTAssertEqual(vm.crewAccessImportTransactionStartCount, transactionsBefore + 1)
        XCTAssertEqual(harness.device.jsonFileNames().count, 1)

        let nextAccepted = await vm.importCrewAccessPDFData(nextPDF, sourceFileName: "next.pdf")
        XCTAssertTrue(nextAccepted)
        let next = try XCTUnwrap(vm.pendingImport)
        let nextStatus = vm.crewAccessImportMessage
        XCTAssertFalse(vm.canConfirmPendingImport, "the previous transaction still owns publication")
        let duplicate = await vm.confirmPendingImport(expectedImportID: first.id, expectedReplacementIDs: targets)
        let prematureNext = await vm.confirmPendingImport(expectedImportID: next.id)
        await vm.discardPendingImport(expectedImportID: first.id)
        XCTAssertFalse(duplicate)
        XCTAssertFalse(prematureNext)
        XCTAssertEqual(vm.pendingImport?.id, next.id)
        XCTAssertEqual(vm.crewAccessImportTransactionStartCount, transactionsBefore + 1)

        await notifications.resumeSuspendedReschedule()
        let confirmed = await confirmation.value
        XCTAssertTrue(confirmed)
        await harness.settle()
        XCTAssertNil(vm.confirmingImportID)
        XCTAssertEqual(vm.pendingImport?.id, next.id)
        XCTAssertEqual(vm.crewAccessImportMessage, nextStatus)
        let firstDelivery = await vm.importCrewAccessPDFDataWithResult(firstPDF, sourceFileName: "first-again.pdf")
        let nextDelivery = await vm.importCrewAccessPDFDataWithResult(nextPDF, sourceFileName: "next-again.pdf")
        XCTAssertEqual(firstDelivery, .suppressed(.consumed))
        XCTAssertEqual(nextDelivery, .suppressed(.active))
        XCTAssertEqual(vm.pendingImport?.id, next.id)
        XCTAssertTrue(vm.canConfirmPendingImport)
        let staleConfirmation = await vm.confirmPendingImport(expectedImportID: first.id)
        await vm.discardPendingImport(expectedImportID: first.id)
        XCTAssertFalse(staleConfirmation)
        XCTAssertEqual(vm.pendingImport?.id, next.id)

        let nextConfirmed = await vm.confirmPendingImport(expectedImportID: next.id, expectedReplacementIDs: [])
        XCTAssertTrue(nextConfirmed)
        await harness.settle()
        XCTAssertNil(vm.pendingImport)
        XCTAssertEqual(harness.device.jsonFileNames().count, 2)
    }

    func test_fullConfirmOfLocallyDeletedTripCancelsIntentOnlyAfterVerifiedCommit() async throws {
        let harness = try makeHarness()
        let vm = harness.device.viewModel
        await harness.confirm(payload: originalTrip())
        await vm.deleteCrewAccessTrips(ids: Set(vm.crewAccessSchedules.map(\.id)))
        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
        XCTAssertTrue(harness.device.jsonFileNames().isEmpty)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: harness.device.defaultsSuiteName))
        XCTAssertFalse((defaults.dictionary(forKey: "deleted_crewaccess_trip_intents_v2") ?? [:]).isEmpty)
        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: [])
        XCTAssertTrue(confirmed)
        await harness.settle()
        XCTAssertEqual(legs(in: vm, pairing: tripID).map(\.flight), ["61", "GND", "62"])
        XCTAssertTrue((defaults.dictionary(forKey: "deleted_crewaccess_trip_intents_v2") ?? [:]).isEmpty)
        await vm.reconcileCrewAccessSchedulesWithImportFiles()
        XCTAssertEqual(legs(in: vm, pairing: tripID).count, 3)
        await vm.syncCrewAccessDeviceData(reason: "after explicit full-confirm reimport")
        XCTAssertEqual(legs(in: vm, pairing: tripID).count, 3)
    }

    func test_historyResolvedReplacementTargetsRequireUpdatedReviewBeforeAnyWrite() async throws {
        let harness = try makeHarness()
        let vm = harness.device.viewModel
        await harness.confirm(payload: originalTrip())
        let existingFiles = harness.device.jsonFileNames()
        let before = try Dictionary(uniqueKeysWithValues: existingFiles.map { name in
            (name, try Data(contentsOf: harness.device.importsDirectory.appendingPathComponent(name)))
        })
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(originalTrip())) as? [String: Any])
        var items = try XCTUnwrap(document["items"] as? [[String: Any]])
        for index in items.indices {
            items[index].removeValue(forKey: "stdUtc")
            items[index].removeValue(forKey: "staUtc")
            items[index].removeValue(forKey: "originalStdUtc")
            items[index].removeValue(forKey: "originalStaUtc")
            items[index]["startUtc"] = "2026-07-25T06:00:00Z"
            items[index]["endUtc"] = "2026-07-25T18:30:00Z"
        }
        document["items"] = items
        document["generatedAt"] = Self.revisedGeneratedAt
        let incoming = try JSONDecoder().decode(CrewAccessTripJSON.self, from: JSONSerialization.data(withJSONObject: document))
        let preview = Self.pendingImport(for: incoming)
        vm.pendingImport = preview
        XCTAssertTrue(vm.pendingImportReplacementCandidates.isEmpty)
        let transactionsBefore = vm.crewAccessImportTransactionStartCount

        let confirmed = await vm.confirmPendingImport(expectedImportID: preview.id, expectedReplacementIDs: [])
        XCTAssertFalse(confirmed, "history must not silently authorize a newly discovered target")
        XCTAssertEqual(vm.pendingImport?.id, preview.id)
        XCTAssertEqual(vm.crewAccessImportTransactionStartCount, transactionsBefore)
        XCTAssertEqual(vm.pendingImport?.jsonPayload?.items.first?.stdUtc, originalTrip().items.first?.stdUtc)
        let updatedTargets = Set(vm.pendingImportReplacementCandidates.map(\.id))
        XCTAssertEqual(updatedTargets.count, 1)
        XCTAssertTrue(vm.crewAccessImportMessage?.contains("Review the updated import details") == true)
        XCTAssertEqual(harness.device.jsonFileNames(), existingFiles)
        for (name, bytes) in before {
            XCTAssertEqual(try Data(contentsOf: harness.device.importsDirectory.appendingPathComponent(name)), bytes)
        }
        let stalePlan = await vm.confirmPendingImport(expectedImportID: preview.id, expectedReplacementIDs: [])
        XCTAssertFalse(stalePlan)
        let reviewed = await vm.confirmPendingImport(expectedImportID: preview.id, expectedReplacementIDs: updatedTargets)
        XCTAssertTrue(reviewed)
        await harness.settle()
    }

    func test_replacementInvalidationSeamIsNotCalledWhenLocalCommitRollsBack() async throws {
        let spy = ReplacementInvalidationSpy()
        let verificationFailure = CommitVerificationFileRemover()
        let harness = try makeHarness(
            retentionReferenceDate: Self.date("2026-07-20T12:00:00Z"),
            replacementDerivedStateInvalidator: { await spy.recordCall() },
            importCommitVerificationFaultInjector: { try verificationFailure.removeIfArmed($0) }
        )
        let vm = harness.device.viewModel

        await harness.confirm(payload: Self.outOfRetentionTrip())
        verificationFailure.arm()
        vm.pendingImport = Self.pendingImport(
            for: Self.outOfRetentionTrip(generatedAt: "2026-07-20T09:00:00Z")
        )
        let expectedIDs = Set(vm.pendingImportReplacementCandidates.map(\.id))
        XCTAssertFalse(expectedIDs.isEmpty, "precondition: the failing import replaces an existing trip")

        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: expectedIDs)

        XCTAssertFalse(confirmed)
        let calls = await spy.callCount()
        XCTAssertEqual(calls, 0)
        XCTAssertNil(vm.pendingImport, "a terminal rollback must release the failed Preview")
    }

    func test_replacementCandidateDriftFailsClosedBeforeTransaction() async throws {
        let spy = ReplacementInvalidationSpy()
        let harness = try makeHarness(
            replacementDerivedStateInvalidator: { await spy.recordCall() }
        )
        let vm = harness.device.viewModel
        await harness.confirm(payload: originalTrip())
        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let transactionsBefore = vm.crewAccessImportTransactionStartCount

        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: ["stale-ui-target"])

        XCTAssertFalse(confirmed)
        XCTAssertEqual(vm.crewAccessImportTransactionStartCount, transactionsBefore)
        let calls = await spy.callCount()
        XCTAssertEqual(calls, 0)
        XCTAssertNotNil(vm.pendingImport)
        XCTAssertTrue((vm.crewAccessImportMessage ?? "").contains("changed"))
    }

    func test_replacementInvalidationTimeoutDoesNotFailVerifiedImport() async throws {
        let spy = ReplacementInvalidationSpy(delayNanoseconds: 1_000_000_000)
        let harness = try makeHarness(
            replacementDerivedStateInvalidator: { await spy.recordCall() },
            replacementInvalidationTimeoutNanoseconds: 1_000_000
        )
        let vm = harness.device.viewModel
        await harness.confirm(payload: originalTrip())

        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let expectedIDs = Set(vm.pendingImportReplacementCandidates.map(\.id))
        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: expectedIDs)
        await harness.settle()

        XCTAssertTrue(confirmed)
        XCTAssertNil(vm.pendingImport)
        XCTAssertTrue((vm.crewAccessImportMessage ?? "").hasPrefix("CrewAccess import complete"))
        XCTAssertFalse(vm.isCrewAccessImportTransactionActive)
    }

    func test_replacementInvalidationFailureDoesNotFailVerifiedImport() async throws {
        struct ExpectedFailure: Error {}
        let harness = try makeHarness(
            replacementDerivedStateInvalidator: { throw ExpectedFailure() }
        )
        let vm = harness.device.viewModel
        await harness.confirm(payload: originalTrip())

        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let expectedIDs = Set(vm.pendingImportReplacementCandidates.map(\.id))
        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: expectedIDs)
        await harness.settle()

        XCTAssertTrue(confirmed)
        XCTAssertNil(vm.pendingImport)
        XCTAssertTrue((vm.crewAccessImportMessage ?? "").hasPrefix("CrewAccess import complete"))
        XCTAssertFalse(vm.isCrewAccessImportTransactionActive)
    }

    /// The tombstone arrives immediately after Confirm, before any sync has acknowledged the new
    /// record. The explicitly confirmed generation wins and is republished.
    func test_tombstoneAfterConfirm_doesNotDeleteExplicitReimport() async throws {
        let harness = try makeHarness()
        let vm = harness.device.viewModel
        await harness.confirm(payload: originalTrip())
        await harness.confirm(payload: revisedTrip())

        // Another device, still holding the pre-revision view, tombstones the file name.
        await harness.cloud.tombstoneAll(tripID: tripID)
        await vm.syncCrewAccessDeviceData(reason: "foreground after tombstone")

        XCTAssertEqual(
            legs(in: vm, pairing: tripID).map(\.flight),
            ["61", "GND", "62"],
            "a tombstone describing the replaced generation must not delete the confirmed one"
        )
        let liveGeneration = await harness.cloud.liveGeneratedAt(tripID: tripID)
        XCTAssertEqual(
            liveGeneration,
            Self.revisedGeneratedAt,
            "the confirmed generation must be republished as the live CloudKit record"
        )
    }

    /// The override is scoped to an explicit local Confirm. A device that merely holds the file
    /// still honours the tombstone — INV-008's no-resurrection guarantee is unchanged.
    func test_deviceWithoutExplicitConfirm_stillHonoursTombstone() async throws {
        let cloud = ImportRaceCloud()
        let harnessA = try makeHarness(name: "A", cloud: cloud)
        let harnessB = try makeHarness(name: "B", cloud: cloud)

        await harnessA.confirm(payload: revisedTrip())
        await harnessB.device.viewModel.syncCrewAccessDeviceData(reason: "seed B")
        XCTAssertFalse(
            harnessB.device.viewModel.crewAccessSchedules.isEmpty,
            "precondition: B received the trip without confirming it"
        )

        await cloud.tombstoneAll(tripID: tripID)
        for pass in 1...3 {
            await harnessB.device.viewModel.syncCrewAccessDeviceData(reason: "stale pass \(pass)")
        }

        XCTAssertTrue(
            harnessB.device.viewModel.crewAccessSchedules.isEmpty,
            "a device that never confirmed must not resurrect a tombstoned trip"
        )
        XCTAssertTrue(harnessB.device.localFileNames().isEmpty)
        let live = await cloud.liveGeneratedAt(tripID: tripID)
        XCTAssertNil(live, "automatic sync alone must never clear a tombstone")
    }

    // MARK: - 2b. CloudKit fetch resuming inside the commit window

    /// The record set a resumed fetch applies, and the delete branch it reaches.
    private enum MidCommitDeleteBranch: String {
        /// `performCrewAccessImportFileFetch` tombstone branch.
        case tombstone
        /// `performCrewAccessImportFileFetch` deletion-intent branch.
        case deletionIntent
        /// `performCrewAccessImportFileFetch` local-upload loop, unconfirmed-over-tombstone branch.
        case unconfirmedOverTombstone
    }

    private struct MidCommitRaceOutcome {
        let confirmed: Bool
        let jsonNamesBeforeRelease: [String]
        let jsonNamesInsideWindow: [String]
        let fetchCountInsideWindow: Int
        let deviceSyncStatusInsideWindow: String?
        let importMessageInsideWindow: String?
    }

    /// Seeds an older generation of the same trip under a *different* file name, so
    /// `persistCrewAccessJSON` reports it as stale and the commit stashes it. Its presence is what
    /// made the stale-file stash a plausible suspect; it is included so the reproducer covers that
    /// shape while proving the stash is not the deleter.
    @discardableResult
    private func seedStaleSameTripJSON(in harness: Harness) throws -> String {
        let legacyFileName = "legacy_\(tripID).json"
        let legacyURL = harness.device.importsDirectory.appendingPathComponent(legacyFileName)
        try JSONEncoder().encode(originalTrip()).write(to: legacyURL)
        XCTAssertTrue(
            harness.device.localFileNames().contains(legacyFileName),
            "precondition: the stale same-trip duplicate exists under a different file name"
        )
        return legacyFileName
    }

    /// Drives the RCA'd race exactly:
    ///
    /// 1. A CloudKit fetch passes the entry gate *before* the transaction opens and parks on the
    ///    network — the first suspension point before local record application.
    /// 2. `confirmPendingImport` opens its transaction and runs, without suspending, to
    ///    `await applyCrewAccessRetentionPolicy`. The first yield that sees an active transaction
    ///    therefore sees confirm parked *between* the JSON write and commit verification.
    /// 3. The fetch is resumed there, with a record set that reaches one of the delete branches.
    ///
    /// The CloudKit upload is held for the whole window so the transaction cannot close early and
    /// let the fetch resume outside it.
    private func driveMidCommitFetchRace(
        harness: Harness,
        gate: SuspendedFetchGate,
        records: (URL) -> [CrewAccessImportCloudKitRecord]
    ) async -> MidCommitRaceOutcome {
        let vm = harness.device.viewModel
        await gate.arm()
        let sync = Task { await vm.syncCrewAccessDeviceData(reason: "foreground") }
        await gate.waitUntilParked()
        XCTAssertFalse(
            vm.isCrewAccessImportTransactionActive,
            "precondition: the fetch passed the entry gate before any transaction opened"
        )

        await harness.cloud.setUploadsPaused(true)
        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let confirm = Task { await vm.confirmPendingImport() }

        var spins = 0
        while !vm.isCrewAccessImportTransactionActive, spins < 5_000 {
            await Task.yield()
            spins += 1
        }
        XCTAssertTrue(
            vm.isCrewAccessImportTransactionActive,
            "precondition: confirm reached its commit window"
        )

        let committedURL = harness.device.importsDirectory
            .appendingPathComponent(Self.fileName(tripID: tripID, date: tripInformationDate))
        let namesBeforeRelease = harness.device.jsonFileNames()
        await gate.release(returning: records(committedURL))
        for _ in 0..<400 { await Task.yield() }

        let confirmed = await confirm.value
        let outcome = MidCommitRaceOutcome(
            confirmed: confirmed,
            jsonNamesBeforeRelease: namesBeforeRelease,
            jsonNamesInsideWindow: harness.device.jsonFileNames(),
            fetchCountInsideWindow: await gate.fetchCallCount(),
            deviceSyncStatusInsideWindow: vm.deviceSyncStatusMessage,
            importMessageInsideWindow: vm.crewAccessImportMessage
        )

        await harness.cloud.setUploadsPaused(false)
        _ = await sync.value
        await harness.settle()
        return outcome
    }

    /// A live record carrying the generation that was just confirmed. The record loop reads this as
    /// "CloudKit now has it", retires the explicit-re-import override, and the pre-import tombstone
    /// for the file name being replaced is then free to delete the committed source.
    private func acknowledgementRecord(committedBytes: Data) -> CrewAccessImportCloudKitRecord {
        CrewAccessImportCloudKitRecord(
            fileName: "cloudkit-ack_\(tripID).json",
            jsonData: committedBytes,
            tripInformationDate: tripInformationDate,
            firstDepartureUTC: nil,
            updatedAt: Self.date("2026-07-20T23:50:00Z"),
            deletedAt: nil
        )
    }

    /// The pre-import tombstone another device published for the file name being replaced.
    private func tombstoneRecord(fileName: String) -> CrewAccessImportCloudKitRecord {
        CrewAccessImportCloudKitRecord(
            fileName: fileName,
            jsonData: (try? JSONEncoder().encode(originalTrip())) ?? Data(),
            tripInformationDate: tripInformationDate,
            firstDepartureUTC: nil,
            updatedAt: Self.date("2026-07-20T23:51:00Z"),
            deletedAt: Self.date("2026-07-20T23:51:00Z")
        )
    }

    private func makeMidCommitRaceHarness(name: String) throws -> (Harness, SuspendedFetchGate) {
        let gate = SuspendedFetchGate()
        let harness = try makeHarness(
            name: name,
            crewAccessImportCloudKitService: { SuspendableImportRaceService(cloud: $0, gate: gate) }
        )
        return (harness, gate)
    }

    private func assertCommitSurvivedMidCommitFetch(
        _ outcome: MidCommitRaceOutcome,
        harness: Harness,
        branch: MidCommitDeleteBranch,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let vm = harness.device.viewModel
        XCTAssertTrue(
            outcome.confirmed,
            "[\(branch.rawValue)] confirm must succeed despite the mid-commit fetch",
            file: file,
            line: line
        )
        XCTAssertFalse(
            (outcome.importMessageInsideWindow ?? "").hasPrefix("Import failed"),
            "[\(branch.rawValue)] no Import failed message: \(outcome.importMessageInsideWindow ?? "nil")",
            file: file,
            line: line
        )
        let committedURL = harness.device.importsDirectory
            .appendingPathComponent(Self.fileName(tripID: tripID, date: tripInformationDate))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: committedURL.path),
            "[\(branch.rawValue)] the committed source JSON must still exist",
            file: file,
            line: line
        )
        let data = try Data(contentsOf: committedURL)
        let decoded = try JSONDecoder().decode(CrewAccessTripJSON.self, from: data)
        XCTAssertEqual(
            decoded.generatedAt,
            Self.revisedGeneratedAt,
            "[\(branch.rawValue)] the committed JSON must be the merged new generation",
            file: file,
            line: line
        )
        XCTAssertEqual(
            Set(decoded.items.map(\.flight)),
            ["61", "GND", "62"],
            "[\(branch.rawValue)] the merged generation must carry every revised leg",
            file: file,
            line: line
        )
        XCTAssertEqual(
            legs(in: vm, pairing: tripID).map(\.flight),
            ["61", "GND", "62"],
            "[\(branch.rawValue)] the Timeline must show the revision",
            file: file,
            line: line
        )
    }

    /// T-A (tombstone branch). Reproducer for the RCA: a fetch that passed the entry gate before
    /// the transaction opened resumes inside the commit window and deletes the just-written source
    /// JSON, so verification correctly reports `sourceJSONMissing`.
    func test_TA_midCommitFetch_tombstoneBranch_doesNotDeleteCommittedSourceJSON() async throws {
        let (harness, gate) = try makeMidCommitRaceHarness(name: "race-tombstone")
        try seedStaleSameTripJSON(in: harness)

        let outcome = await driveMidCommitFetchRace(harness: harness, gate: gate) { committedURL in
            let committedBytes = (try? Data(contentsOf: committedURL)) ?? Data()
            return [
                acknowledgementRecord(committedBytes: committedBytes),
                tombstoneRecord(fileName: committedURL.lastPathComponent)
            ]
        }

        try assertCommitSurvivedMidCommitFetch(outcome, harness: harness, branch: .tombstone)
    }

    /// T-A (deletion-intent branch). Same window, and a live pre-import record whose payload
    /// resolves to a trip key this device still holds a deletion intent for — the second silent
    /// `removeItem` in the record loop.
    func test_TA_midCommitFetch_deletionIntentBranch_doesNotDeleteCommittedSourceJSON() async throws {
        let (harness, gate) = try makeMidCommitRaceHarness(name: "race-intent")
        let vm = harness.device.viewModel

        // A trip this device imported and then deleted, so a deletion intent for its key survives
        // into the import below. Its committed bytes are the generation the outbox recorded as
        // deleted, so the outbox flush recognises the record as stale and leaves the intent armed.
        await harness.confirm(payload: Self.raceDecoyTrip())
        let decoyURL = harness.device.importsDirectory.appendingPathComponent(
            Self.fileName(tripID: Self.raceDecoyTripID, date: Self.raceDecoyTripDate)
        )
        let decoyBytes = try Data(contentsOf: decoyURL)
        await vm.deleteCrewAccessTrips(ids: Set(vm.crewAccessSchedules.map(\.id)))
        XCTAssertTrue(vm.crewAccessSchedules.isEmpty, "precondition: the decoy trip was deleted")

        try seedStaleSameTripJSON(in: harness)

        let outcome = await driveMidCommitFetchRace(harness: harness, gate: gate) { committedURL in
            [
                CrewAccessImportCloudKitRecord(
                    fileName: committedURL.lastPathComponent,
                    jsonData: decoyBytes,
                    tripInformationDate: Self.raceDecoyTripDate,
                    firstDepartureUTC: nil,
                    updatedAt: Self.date("2026-07-20T23:51:00Z"),
                    deletedAt: nil
                )
            ]
        }

        try assertCommitSurvivedMidCommitFetch(outcome, harness: harness, branch: .deletionIntent)
    }

    /// T-A (local-upload loop branch). The same two records as the tombstone case, applied in the
    /// other order: the record loop's override holds, the acknowledgement then retires it, and the
    /// third silent `removeItem` — in the local-upload loop — takes the file instead.
    func test_TA_midCommitFetch_uploadLoopBranch_doesNotDeleteCommittedSourceJSON() async throws {
        let (harness, gate) = try makeMidCommitRaceHarness(name: "race-uploadloop")
        try seedStaleSameTripJSON(in: harness)

        let outcome = await driveMidCommitFetchRace(harness: harness, gate: gate) { committedURL in
            let committedBytes = (try? Data(contentsOf: committedURL)) ?? Data()
            return [
                tombstoneRecord(fileName: committedURL.lastPathComponent),
                acknowledgementRecord(committedBytes: committedBytes)
            ]
        }

        try assertCommitSurvivedMidCommitFetch(outcome, harness: harness, branch: .unconfirmedOverTombstone)
    }

    /// T-B (control). No stale duplicate and no matching CloudKit record: a plain confirm still
    /// succeeds and still uploads the new generation.
    func test_TB_control_cleanConfirmStillCommitsAndUploads() async throws {
        let harness = try makeHarness(name: "race-control")
        let vm = harness.device.viewModel
        XCTAssertTrue(harness.device.jsonFileNames().isEmpty, "precondition: nothing on disk")
        let remoteBefore = await harness.cloud.allRecords()
        XCTAssertTrue(remoteBefore.isEmpty, "precondition: nothing on CloudKit")

        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let confirmed = await vm.confirmPendingImport()
        await harness.settle()

        XCTAssertTrue(confirmed)
        XCTAssertFalse((vm.crewAccessImportMessage ?? "").hasPrefix("Import failed"))
        XCTAssertTrue(
            harness.device.jsonFileNames().contains(Self.fileName(tripID: tripID, date: tripInformationDate))
        )
        XCTAssertEqual(legs(in: vm, pairing: tripID).map(\.flight), ["61", "GND", "62"])
        let live = await harness.cloud.liveGeneratedAt(tripID: tripID)
        XCTAssertEqual(live, Self.revisedGeneratedAt, "the confirmed generation must be uploaded")
    }

    /// T-C. No `*.json` in the imports directory is deleted while the import transaction is open.
    func test_TC_noJSONIsDeletedWhileTheImportTransactionIsOpen() async throws {
        let (harness, gate) = try makeMidCommitRaceHarness(name: "race-nodeletes")
        try seedStaleSameTripJSON(in: harness)

        let outcome = await driveMidCommitFetchRace(harness: harness, gate: gate) { committedURL in
            let committedBytes = (try? Data(contentsOf: committedURL)) ?? Data()
            return [
                acknowledgementRecord(committedBytes: committedBytes),
                tombstoneRecord(fileName: committedURL.lastPathComponent)
            ]
        }

        XCTAssertFalse(outcome.jsonNamesBeforeRelease.isEmpty, "precondition: the commit wrote its source JSON")
        let removed = Set(outcome.jsonNamesBeforeRelease).subtracting(outcome.jsonNamesInsideWindow)
        XCTAssertTrue(
            removed.isEmpty,
            "no JSON may be deleted while the import transaction is active; removed: \(removed.sorted())"
        )
        try assertCommitSurvivedMidCommitFetch(outcome, harness: harness, branch: .tombstone)
    }

    /// T-C (companion). A deferral is not a sync failure, so the user must not be shown
    /// "Trip sync download failed" for work that was merely parked.
    func test_TC_deferredFetchIsNotReportedAsASyncDownloadFailure() async throws {
        let (harness, gate) = try makeMidCommitRaceHarness(name: "race-nophantom")
        try seedStaleSameTripJSON(in: harness)

        let outcome = await driveMidCommitFetchRace(harness: harness, gate: gate) { committedURL in
            let committedBytes = (try? Data(contentsOf: committedURL)) ?? Data()
            return [
                acknowledgementRecord(committedBytes: committedBytes),
                tombstoneRecord(fileName: committedURL.lastPathComponent)
            ]
        }

        XCTAssertNotEqual(
            outcome.deviceSyncStatusInsideWindow,
            "Trip sync download failed. Local schedule preserved.",
            "a deferral must not surface as a download failure"
        )
        try assertCommitSurvivedMidCommitFetch(outcome, harness: harness, branch: .tombstone)
    }

    /// T-D. The deferred sync is replayed once the transaction closes — the fix parks the work, it
    /// does not drop it.
    func test_TD_deferredMidCommitFetchIsReplayedAfterTheTransactionCloses() async throws {
        let (harness, gate) = try makeMidCommitRaceHarness(name: "race-replay")
        try seedStaleSameTripJSON(in: harness)

        let outcome = await driveMidCommitFetchRace(harness: harness, gate: gate) { committedURL in
            let committedBytes = (try? Data(contentsOf: committedURL)) ?? Data()
            return [
                acknowledgementRecord(committedBytes: committedBytes),
                tombstoneRecord(fileName: committedURL.lastPathComponent)
            ]
        }

        try assertCommitSurvivedMidCommitFetch(outcome, harness: harness, branch: .tombstone)

        // The replay is dispatched from `endCrewAccessImportTransaction`, so give it bounded time
        // to reach the fake service rather than assuming one settle pass covered it.
        var fetchCountAfterTransaction = await gate.fetchCallCount()
        var spins = 0
        while fetchCountAfterTransaction <= outcome.fetchCountInsideWindow, spins < 2_000 {
            await Task.yield()
            fetchCountAfterTransaction = await gate.fetchCallCount()
            spins += 1
        }
        XCTAssertGreaterThan(
            fetchCountAfterTransaction,
            outcome.fetchCountInsideWindow,
            "the deferred sync must be replayed after the transaction closes"
        )
        XCTAssertFalse(harness.device.viewModel.isCrewAccessImportTransactionActive)
        let live = await harness.cloud.liveGeneratedAt(tripID: tripID)
        XCTAssertEqual(live, Self.revisedGeneratedAt, "CloudKit must end on the new generation")
    }

    /// T-E. Verification failure rolls the canonical write back without running notification work,
    /// closes the transaction, and leaves the next explicit sync free to fetch once.
    func test_TE_failedVerificationClosesTransactionAndAllowsNextFetch() async throws {
        let gate = SuspendedFetchGate()
        let verificationFailure = CommitVerificationFileRemover()
        let harness = try makeHarness(
            name: "race-failure-replay",
            importCommitVerificationFaultInjector: { try verificationFailure.removeIfArmed($0) },
            crewAccessImportCloudKitService: { SuspendableImportRaceService(cloud: $0, gate: gate) }
        )
        let vm = harness.device.viewModel

        verificationFailure.arm()
        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let confirmed = await vm.confirmPendingImport()
        XCTAssertFalse(confirmed, "the genuinely absent canonical JSON must still fail closed")
        XCTAssertFalse(vm.isCrewAccessImportTransactionActive)
        let fetchCountAfterRollback = await gate.fetchCallCount()
        XCTAssertEqual(fetchCountAfterRollback, 0)

        await vm.syncCrewAccessDeviceData(reason: "after failed import rollback")
        var replayFetchCount = await gate.fetchCallCount()
        var spins = 0
        while replayFetchCount == 0, spins < 2_000 {
            await Task.yield()
            replayFetchCount = await gate.fetchCallCount()
            spins += 1
        }
        XCTAssertEqual(replayFetchCount, 1, "the next sync after rollback must fetch exactly once")

        let canonicalURL = harness.device.importsDirectory.appendingPathComponent(
            Self.fileName(tripID: tripID, date: tripInformationDate)
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: canonicalURL.path),
            "rollback must not recreate a canonical file that did not exist before the failed commit"
        )
    }

    // MARK: - 3. Reconcile failure protection

    /// T-32: the input PDF may be discarded once Preview owns the parsed value, while the canonical
    /// JSON written at Confirm remains protected from retention until verification completes.
    func test_T32_confirmTimeSourceLifetimeProtectsIncomingCanonicalJSONThroughVerification() async throws {
        let revisedPayload = Self.outOfRetentionTrip(generatedAt: "2026-07-20T09:00:00Z")
        let pdfData = Data("synthetic-replacement-pdf".utf8)
        let importService = ReimportRoutedImportService(payloadsByData: [pdfData: revisedPayload])
        let harness = try makeHarness(
            retentionReferenceDate: Self.date("2026-07-20T12:00:00Z"),
            crewAccessImportService: importService
        )
        let vm = harness.device.viewModel

        await harness.confirm(payload: Self.outOfRetentionTrip())
        pinRetentionSelection("1")

        let inputURL = harness.device.importsDirectory.appendingPathComponent("incoming.pdf")
        try pdfData.write(to: inputURL)
        let materializedPDF = try Data(contentsOf: inputURL)
        let previewAccepted = await vm.importCrewAccessPDFData(
            materializedPDF,
            sourceFileName: inputURL.lastPathComponent
        )
        XCTAssertTrue(previewAccepted)
        let expectedIDs = Set(vm.pendingImportReplacementCandidates.map(\.id))
        XCTAssertFalse(expectedIDs.isEmpty, "precondition: this is a same-trip replacement")
        try FileManager.default.removeItem(at: inputURL)

        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: expectedIDs)
        await harness.settle()

        XCTAssertTrue(confirmed)
        XCTAssertNil(vm.pendingImport)
        let finalURL = harness.device.importsDirectory.appendingPathComponent(
            Self.fileName(tripID: Self.outOfRetentionTripID, date: revisedPayload.tripInformationDate)
        )
        let committedData = try Data(contentsOf: finalURL)
        let committed = try JSONDecoder().decode(CrewAccessTripJSON.self, from: committedData)
        XCTAssertEqual(committed.generatedAt, revisedPayload.generatedAt)
        XCTAssertTrue(vm.crewAccessSchedules.flatMap(\.legs).contains { $0.pairing == Self.outOfRetentionTripID })
    }

    /// FileManager can enumerate the same physical file with a normalized URL even when the
    /// injected imports directory still contains `..`. The active canonical file must be compared
    /// by the same standardized path identity used by diagnostics at both discovery and stash time.
    func test_reimportExcludesCanonicalPathAliasFromStashButStillStashesGenuineDuplicate() async throws {
        let fm = FileManager.default
        let testRoot = fm.temporaryDirectory
            .appendingPathComponent("CrewAccessCanonicalIdentity-\(UUID().uuidString)", isDirectory: true)
        let canonicalDirectory = testRoot.appendingPathComponent("CrewAccessImports", isDirectory: true)
        let aliasAnchor = canonicalDirectory.appendingPathComponent("path-alias", isDirectory: true)
        try fm.createDirectory(at: aliasAnchor, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: testRoot) }

        let aliasedDirectory = aliasAnchor.appendingPathComponent("..", isDirectory: true)
        let verificationObservation = CommitVerificationFileObservation()
        let harness = try makeHarness(
            name: "canonical-path-identity",
            importsDirectory: aliasedDirectory,
            importCommitVerificationFaultInjector: {
                verificationObservation.capture(finalURL: $0)
            }
        )
        let vm = harness.device.viewModel

        await harness.confirm(payload: originalTrip())

        let finalFileName = Self.fileName(tripID: tripID, date: tripInformationDate)
        let aliasedFinalURL = aliasedDirectory.appendingPathComponent(finalFileName)
        let canonicalFinalURL = canonicalDirectory.appendingPathComponent(finalFileName)
        XCTAssertNotEqual(aliasedFinalURL.path, canonicalFinalURL.path)
        XCTAssertEqual(
            aliasedFinalURL.standardizedFileURL.path,
            canonicalFinalURL.standardizedFileURL.path,
            "precondition: both URL spellings identify the same canonical file"
        )

        let legacyFileName = "legacy_\(tripID).json"
        let legacyURL = canonicalDirectory.appendingPathComponent(legacyFileName)
        try JSONEncoder().encode(originalTrip()).write(to: legacyURL)
        XCTAssertTrue(fm.fileExists(atPath: legacyURL.path), "precondition: genuine stale duplicate exists")

        vm.pendingImport = Self.pendingImport(for: revisedTrip())
        let confirmed = await vm.confirmPendingImport()
        await harness.settle()

        let observation = try XCTUnwrap(verificationObservation.snapshot())
        XCTAssertTrue(confirmed)
        XCTAssertTrue(
            observation.finalURLExists,
            "commit verification must receive the persisted canonical JSON"
        )
        XCTAssertFalse(
            observation.hiddenFileNames.contains { $0.hasPrefix(".\(finalFileName).stale-") },
            "the active finalURL must never be moved into a stale-file stash"
        )
        XCTAssertFalse(
            observation.visibleFileNames.contains(legacyFileName),
            "a genuine stale same-trip duplicate must be moved aside before verification"
        )
        XCTAssertTrue(
            observation.hiddenFileNames.contains { $0.hasPrefix(".\(legacyFileName).stale-") },
            "a genuine stale same-trip duplicate must still use the rollback-safe stash"
        )

        let committed = try JSONDecoder().decode(
            CrewAccessTripJSON.self,
            from: Data(contentsOf: canonicalFinalURL)
        )
        XCTAssertEqual(committed.generatedAt, revisedTrip().generatedAt)
    }

    func test_twoCanonicalArtifactsCollapsingIntoOneScheduleFailsVerification() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrewAccessDuplicateOwner-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let duplicateInjector = OneShotDuplicateOwnerInjector(directory: directory)
        let harness = try makeHarness(
            name: "duplicate-artifact-owner",
            importsDirectory: directory,
            importCommitVerificationFaultInjector: { try duplicateInjector.injectOnce(from: $0) }
        )
        let vm = harness.device.viewModel
        vm.pendingImport = Self.pendingImport(for: originalTrip())

        let firstConfirmed = await vm.confirmPendingImport()

        XCTAssertFalse(firstConfirmed)
        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
        XCTAssertTrue(vm.crewAccessImportMessage?.contains("identity") == true)
        let survivorsAfterRollback = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }
        XCTAssertEqual(survivorsAfterRollback.map(\.lastPathComponent), ["duplicate-owner.json"])

        vm.pendingImport = Self.pendingImport(for: originalTrip())
        let secondConfirmed = await vm.confirmPendingImport()

        XCTAssertTrue(secondConfirmed)
        let finalCanonicalFiles = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension == "json" }
        XCTAssertEqual(finalCanonicalFiles.count, 1)
        let committed = try JSONDecoder().decode(
            CrewAccessTripJSON.self,
            from: Data(contentsOf: try XCTUnwrap(finalCanonicalFiles.first))
        )
        XCTAssertEqual(committed.tripId, originalTrip().tripId)
    }

    func test_T33_confirmSourceReadFailureReleasesProcessingStateAndAllowsSamePDFRetry() async throws {
        let pdfData = Data("synthetic-failing-pdf".utf8)
        let payload = revisedTrip()
        let importService = ReimportRoutedImportService(payloadsByData: [pdfData: payload])
        let verificationFailure = CommitVerificationFileRemover()
        let harness = try makeHarness(
            crewAccessImportService: importService,
            importCommitVerificationFaultInjector: { try verificationFailure.removeIfArmed($0) }
        )
        let vm = harness.device.viewModel

        let firstAccepted = await vm.importCrewAccessPDFData(pdfData, sourceFileName: "trip-a.pdf")
        XCTAssertTrue(firstAccepted)
        verificationFailure.arm()
        let confirmed = await vm.confirmPendingImport()
        XCTAssertFalse(confirmed)

        XCTAssertFalse(vm.isCrewAccessImportInProgress)
        XCTAssertNil(vm.pendingImport)
        XCTAssertFalse(vm.isCrewAccessImportTransactionActive)
        let retryAccepted = await vm.importCrewAccessPDFData(
            pdfData,
            sourceFileName: "trip-a-retry.pdf"
        )
        XCTAssertTrue(
            retryAccepted,
            "terminal verification failure must release the same PDF fingerprint immediately"
        )
        XCTAssertEqual(vm.pendingImport?.tripId, payload.tripId)
    }

    func test_T34_distinctImportCreatesExactlyOnePreviewAfterPriorConfirmFailure() async throws {
        let pdfA = Data("synthetic-trip-a".utf8)
        let pdfB = Data("synthetic-trip-b".utf8)
        let payloadA = revisedTrip()
        let payloadB = Self.outOfRetentionTrip()
        let importService = ReimportRoutedImportService(payloadsByData: [
            pdfA: payloadA,
            pdfB: payloadB
        ])
        let verificationFailure = CommitVerificationFileRemover()
        let harness = try makeHarness(
            crewAccessImportService: importService,
            importCommitVerificationFaultInjector: { try verificationFailure.removeIfArmed($0) }
        )
        let vm = harness.device.viewModel

        let tripAAccepted = await vm.importCrewAccessPDFData(pdfA, sourceFileName: "trip-a.pdf")
        XCTAssertTrue(tripAAccepted)
        verificationFailure.arm()
        let tripAConfirmed = await vm.confirmPendingImport()
        XCTAssertFalse(tripAConfirmed)

        let tripBAccepted = await vm.importCrewAccessPDFData(pdfB, sourceFileName: "trip-b.pdf")
        XCTAssertTrue(tripBAccepted)
        let tripBPreviewID = try XCTUnwrap(vm.pendingImport?.id)
        XCTAssertEqual(vm.pendingImport?.tripId, payloadB.tripId)
        XCTAssertEqual(importService.callCount(for: pdfB), 1)

        let duplicateAccepted = await vm.importCrewAccessPDFData(
            pdfB,
            sourceFileName: "trip-b-duplicate.pdf"
        )
        XCTAssertFalse(duplicateAccepted)
        XCTAssertEqual(vm.pendingImport?.id, tripBPreviewID)
        XCTAssertEqual(importService.callCount(for: pdfB), 1, "Trip B Preview must be generated exactly once")
    }

    /// A stale same-trip JSON stored under a *different* file name is removed before verification
    /// runs. When verification then fails, that file must come back too — restoring only the new
    /// file's path would leave the trip with no source at all, which is the very state the
    /// fail-closed path exists to prevent.
    func test_failedImport_restoresStaleSameTripJSONRemovedBeforeVerification() async throws {
        let verificationFailure = CommitVerificationFileRemover()
        let verificationObservation = CommitVerificationFileObservation()
        let harness = try makeHarness(
            retentionReferenceDate: Self.date("2026-07-20T12:00:00Z"),
            importCommitVerificationFaultInjector: {
                verificationObservation.capture(finalURL: $0)
                try verificationFailure.removeIfArmed($0)
            }
        )
        let vm = harness.device.viewModel
        pinRetentionSelection("1")

        // Same trip key as the out-of-retention fixture, stored under a legacy file name so it is
        // picked up as a stale duplicate rather than overwritten in place.
        let legacyFileName = "legacy_\(Self.outOfRetentionTripID).json"
        let legacyURL = harness.device.importsDirectory.appendingPathComponent(legacyFileName)
        try JSONEncoder().encode(Self.outOfRetentionTrip()).write(to: legacyURL)
        XCTAssertTrue(
            harness.device.localFileNames().contains(legacyFileName),
            "precondition: the stale duplicate exists"
        )

        // Retention keeps the transaction-owned source; the injected read failure exercises rollback.
        verificationFailure.arm()
        vm.pendingImport = Self.pendingImport(for: Self.outOfRetentionTrip(generatedAt: "2026-07-20T09:00:00Z"))
        await vm.confirmPendingImport()
        await harness.settle()

        let observation = try XCTUnwrap(verificationObservation.snapshot())
        XCTAssertFalse(
            observation.visibleFileNames.contains(legacyFileName),
            "precondition: rollback runs after the genuine stale duplicate was moved aside"
        )
        XCTAssertTrue(
            observation.hiddenFileNames.contains { $0.hasPrefix(".\(legacyFileName).stale-") },
            "precondition: the genuine stale duplicate was retained in the rollback-safe stash"
        )
        XCTAssertTrue(
            (vm.crewAccessImportMessage ?? "").hasPrefix("Import failed"),
            "precondition: the import failed verification"
        )
        XCTAssertTrue(
            harness.device.localFileNames().contains(legacyFileName),
            "the stale same-trip JSON removed before verification must be restored on rollback"
        )
        let restored = try Data(contentsOf: legacyURL)
        XCTAssertEqual(
            (try? JSONDecoder().decode(CrewAccessTripJSON.self, from: restored))?.generatedAt,
            Self.outOfRetentionGeneratedAt,
            "the restored file must be the original content, not the failed import's payload"
        )
    }

    private func pinRetentionSelection(_ value: String) {
        retentionSelectionToRestore = UserDefaults.standard
            .string(forKey: AppViewModel.crewAccessRetentionSelectionKey)
        UserDefaults.standard.set(value, forKey: AppViewModel.crewAccessRetentionSelectionKey)
    }

    /// `nonisolated` so it can be used as a default argument value.
    private nonisolated static func date(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        // Fixture strings are authored here and are always well formed.
        return formatter.date(from: iso)!
    }


    private static func identityTrip(day: String, prefix: String) -> CrewAccessTripJSON {
        trip(tripID: "A70001", tripInformationDate: "2026-07-\(day)", generatedAt: "2026-07-\(day)T20:00:00Z", items: [
            item(sequence: 1, from: "ANC", to: "SDF", flight: "\(prefix)1", startUtc: "2026-07-\(day)T12:00:00Z", endUtc: "2026-07-\(day)T14:00:00Z"),
            item(sequence: 2, from: "SDF", to: "ANC", flight: "\(prefix)2", startUtc: "2026-07-\(day)T16:00:00Z", endUtc: "2026-07-\(day)T18:00:00Z")
        ])
    }

    func test_distinctBPTripsWithSameMonthlyLabelSurviveEveryDerivedSurfaceAndDeviceSync() async throws {
        pinRetentionSelection("ALL")
        let old = Self.identityTrip(day: "05", prefix: "OLD")
        let new = Self.identityTrip(day: "20", prefix: "NEW")
        let harness = try makeHarness(name: "canonical-identity")
        let vm = harness.device.viewModel
        await harness.confirm(payload: old)
        let oldURL = harness.device.importsDirectory.appendingPathComponent("2026-07-05_A70001.json")
        let oldBytes = try Data(contentsOf: oldURL)
        vm.pendingImport = Self.pendingImport(for: new)
        XCTAssertTrue(vm.pendingImportReplacementCandidates.isEmpty, "A monthly label is not Trip identity")
        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: [])
        XCTAssertTrue(confirmed)
        await harness.settle()
        XCTAssertEqual(try Data(contentsOf: oldURL), oldBytes, "Unrelated canonical source is untouched")
        XCTAssertEqual(Set(vm.crewAccessSchedules.map(\.id)), ["CA:2604:A70001", "CA:2605:A70001"])
        XCTAssertEqual(Set(vm.crewAccessSchedules.map(\.label)), ["CA26-07-A70001"])
        XCTAssertEqual(Set(vm.crewAccessSchedules.flatMap(\.legs).map(\.flight)), ["OLD1", "OLD2", "NEW1", "NEW2"])
        XCTAssertEqual(normalizeCalendarTrips(from: vm.crewAccessSchedules).count, 2)
        XCTAssertEqual(TimelineTripStartSupport.startLegIDs(in: vm.crewAccessSchedules.flatMap(\.legs)).count, 2)
        XCTAssertEqual(TimelineNextReportCountdownBuilder.build(schedules: vm.crewAccessSchedules, domicileAirportCode: "ANC").count, 2)
        XCTAssertEqual(HomeWidgetScheduleBuilder.build(schedules: vm.crewAccessSchedules, domicileAirportCode: "ANC", nowUTC: Self.date("2026-07-04T00:00:00Z"))?.trips.count, 2)
        await vm.reconcileCrewAccessSchedulesWithImportFiles()
        XCTAssertEqual(Set(vm.crewAccessSchedules.map(\.id)), ["CA:2604:A70001", "CA:2605:A70001"])
        let relaunched = try makeHarness(name: "identity-relaunch", cloud: harness.cloud, importsDirectory: harness.device.importsDirectory)
        await relaunched.device.viewModel.reconcileCrewAccessSchedulesWithImportFiles()
        XCTAssertEqual(Set(relaunched.device.viewModel.crewAccessSchedules.map(\.id)), ["CA:2604:A70001", "CA:2605:A70001"])
        let otherDevice = try makeHarness(name: "identity-other-device", cloud: harness.cloud)
        await otherDevice.device.viewModel.syncCrewAccessDeviceData(reason: "synthetic canonical identity")
        XCTAssertEqual(Set(otherDevice.device.viewModel.crewAccessSchedules.map(\.id)), ["CA:2604:A70001", "CA:2605:A70001"])
        XCTAssertEqual(otherDevice.device.jsonFileNames(), ["2026-07-05_A70001.json", "2026-07-20_A70001.json"])
        let records = await harness.cloud.allRecords()
        XCTAssertEqual(records.count, 2)
        XCTAssertTrue(records.allSatisfy { $0.deletedAt == nil })
    }

    func test_revisionAndTripDeletionPreserveOtherBPWithSamePairing() async throws {
        pinRetentionSelection("ALL")
        let harness = try makeHarness(name: "identity-exact-delete")
        let vm = harness.device.viewModel
        await harness.confirm(payload: Self.identityTrip(day: "05", prefix: "OLD"))
        await harness.confirm(payload: Self.identityTrip(day: "20", prefix: "NEW"))
        let otherURL = harness.device.importsDirectory.appendingPathComponent("2026-07-20_A70001.json")
        let otherBytes = try Data(contentsOf: otherURL)
        vm.pendingImport = Self.pendingImport(for: Self.identityTrip(day: "05", prefix: "REV"))
        XCTAssertEqual(vm.pendingImportReplacementCandidates.map(\.id), ["CA:2604:A70001"])
        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: ["CA:2604:A70001"])
        XCTAssertTrue(confirmed)
        await harness.settle()
        XCTAssertEqual(try Data(contentsOf: otherURL), otherBytes)
        XCTAssertEqual(Set(vm.crewAccessSchedules.flatMap(\.legs).map(\.flight)), ["REV1", "REV2", "NEW1", "NEW2"])
        let clickedLeg = try XCTUnwrap(vm.crewAccessSchedules.first { $0.id == "CA:2604:A70001" }?.legs.first)
        let selection = try XCTUnwrap(TimelineTripActionSelection(leg: clickedLeg, schedules: vm.crewAccessSchedules))
        let selectedIDs = selection.resolvedIDs(in: vm.crewAccessSchedules)
        XCTAssertEqual(selectedIDs, ["CA:2604:A70001"])
        await vm.deleteCrewAccessTrips(ids: selectedIDs)
        XCTAssertEqual(harness.device.jsonFileNames(), ["2026-07-20_A70001.json"])
        XCTAssertEqual(try Data(contentsOf: otherURL), otherBytes)
        XCTAssertEqual(vm.crewAccessSchedules.map(\.id), ["CA:2605:A70001"])
        let records = await harness.cloud.allRecords()
        XCTAssertTrue(records.first { $0.fileName == "2026-07-05_A70001.json" }?.deletedAt != nil)
        XCTAssertNil(records.first { $0.fileName == "2026-07-20_A70001.json" }?.deletedAt)
    }

    func test_fileSelectionAndAmbiguousLegacyDeleteDoNotSelectOtherBP() async throws {
        pinRetentionSelection("ALL")
        let harness = try makeHarness(name: "identity-file-delete")
        let vm = harness.device.viewModel
        await harness.confirm(payload: Self.identityTrip(day: "05", prefix: "OLD"))
        await harness.confirm(payload: Self.identityTrip(day: "20", prefix: "NEW"))
        let files = await vm.listCrewAccessImportFiles()
        XCTAssertEqual(files.map(\.matchedScheduleId), ["CA:2604:A70001", "CA:2605:A70001"])
        vm.crewAccessSchedules = vm.crewAccessSchedules.map {
            CrewAccessScheduleIdentity.replacingContainerID($0, with: "CA26-07-A70001")
        }
        await vm.deleteCrewAccessTrips(ids: ["CA26-07-A70001"])
        XCTAssertEqual(harness.device.jsonFileNames().count, 2, "Ambiguous legacy label cannot authorize deletion")
        await vm.deleteCrewAccessImportFiles(urls: [try XCTUnwrap(files.first).url])
        XCTAssertEqual(harness.device.jsonFileNames(), ["2026-07-20_A70001.json"])
        XCTAssertEqual(Set(vm.crewAccessSchedules.flatMap(\.legs).map(\.flight)), ["NEW1", "NEW2"])
    }

    func test_friendMergePreservesCanonicalAndLegacyBPTripsWithoutGuessingDomicile() throws {
        let old = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: Self.identityTrip(day: "05", prefix: "OLD"), modifiedAt: Self.date("2026-07-05T20:00:00Z"), domicile: "ANC"))
        let new = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: Self.identityTrip(day: "20", prefix: "NEW"), modifiedAt: Self.date("2026-07-20T20:00:00Z"), domicile: "ANC"))
        let legacyOld = CrewAccessScheduleIdentity.replacingContainerID(old, with: "CA26-07-A70001")
        let legacyNew = CrewAccessScheduleIdentity.replacingContainerID(new, with: "CA26-07-A70001")
        let legacyMerged = AppViewModel.newerFriendSchedules([legacyOld], [legacyNew])
        XCTAssertEqual(legacyMerged.count, 2)
        XCTAssertEqual(normalizeCalendarTrips(from: legacyMerged).count, 2)
        XCTAssertTrue(legacyMerged.allSatisfy { $0.id.hasPrefix("CA:legacy:") })
        XCTAssertEqual(AppViewModel.newerFriendSchedules([old], [new]).count, 2)
        let mixed = AppViewModel.newerFriendSchedules([legacyOld, legacyNew], [old, new])
        XCTAssertEqual(Set(mixed.map(\.id)), ["CA:2604:A70001", "CA:2605:A70001"])
        XCTAssertEqual(Set(mixed.flatMap(\.legs).map(\.flight)), ["OLD1", "OLD2", "NEW1", "NEW2"])
    }

    func test_tripSpanningBPBoundaryHasOneScheduledCanonicalContainer() throws {
        let payload = Self.trip(tripID: "SPAN01", tripInformationDate: "2026-07-11", generatedAt: "2026-07-13T00:00:00Z", items: [
            Self.item(sequence: 1, from: "ANC", to: "SDF", flight: "SP1", startUtc: "2026-07-11T12:00:00Z", endUtc: "2026-07-11T14:00:00Z"),
            Self.item(sequence: 2, from: "SDF", to: "ANC", flight: "SP2", startUtc: "2026-07-12T16:00:00Z", endUtc: "2026-07-12T18:00:00Z")
        ])
        let schedule = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: payload, modifiedAt: Date(), domicile: "ANC"))
        XCTAssertEqual(schedule.id, "CA:2604:SPAN01")
        XCTAssertEqual(Set(schedule.legs.map(\.payPeriod)), [schedule.id])
        XCTAssertEqual(CrewAccessScheduleIdentity.tripKeys(for: schedule, domicile: "ANC"), ["2604:SPAN01"])
        XCTAssertEqual(normalizeCalendarTrips(from: [schedule]).count, 1)
    }

    func test_operationalOnlyLegacySourceNeverCreatesScheduledIdentity() throws {
        let original = Self.identityTrip(day: "20", prefix: "ACT")
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        var items = try XCTUnwrap(root["items"] as? [[String: Any]])
        for index in items.indices {
            for key in ["stdUtc", "staUtc", "originalStdUtc", "originalStaUtc"] { items[index].removeValue(forKey: key) }
            items[index]["atdUtc"] = items[index]["startUtc"]
            items[index]["ataUtc"] = items[index]["endUtc"]
        }
        root["items"] = items
        let payload = try JSONDecoder().decode(CrewAccessTripJSON.self, from: JSONSerialization.data(withJSONObject: root))
        XCTAssertThrowsError(try AppViewModel.strictScheduledCrewAccessTripKey(payload: payload, domicile: "ANC"))
        let schedule = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: payload, modifiedAt: Date(), domicile: "ANC"))
        XCTAssertTrue(schedule.legs.allSatisfy { $0.stdUTC == nil && $0.originalSTDUTC == nil && $0.staUTC == nil && $0.originalSTAUTC == nil })
        XCTAssertTrue(CrewAccessScheduleIdentity.tripKeys(for: schedule, domicile: "ANC").isEmpty)
        XCTAssertTrue(schedule.id.hasPrefix("CA:legacy:"))
        XCTAssertEqual(schedule.legs.first?.depUTC, payload.items.first?.atdUtc, "Operational rendering remains available")
    }


    func test_projectionUsesOwnerDomicileAndLegacyFriendNeverUsesViewerDomicile() throws {
        let payload = Self.trip(tripID: "ZONE01", tripInformationDate: "2026-07-12", generatedAt: "2026-07-13T00:00:00Z", items: [
            Self.item(sequence: 1, from: "ANC", to: "SDF", flight: "Z1", startUtc: "2026-07-12T09:00:00Z", endUtc: "2026-07-12T10:00:00Z"),
            Self.item(sequence: 2, from: "SDF", to: "ANC", flight: "Z2", startUtc: "2026-07-12T12:00:00Z", endUtc: "2026-07-12T14:00:00Z")
        ])
        let anc = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: payload, modifiedAt: Date(), domicile: "ANC"))
        let sdf = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: payload, modifiedAt: Date(), domicile: "SDF"))
        XCTAssertEqual(anc.id, "CA:2604:ZONE01")
        XCTAssertEqual(sdf.id, "CA:2605:ZONE01")
        XCTAssertEqual(CrewAccessScheduleIdentity.projectLegacy(sdf).id, sdf.id, "Friend's owner-projected identity is retained")
        let legacy = CrewAccessScheduleIdentity.replacingContainerID(sdf, with: "CA26-07-ZONE01")
        XCTAssertTrue(CrewAccessScheduleIdentity.projectLegacy(legacy).id.hasPrefix("CA:legacy:"))
    }

    func test_cacheInitializationProjectsLegacyContainersWithoutMigratingCanonicalFiles() throws {
        let harness = try makeHarness(name: "identity-cache-ingress")
        let identity = try XCTUnwrap(harness.device.viewModel.verifiedIdentity)
        let old = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: Self.identityTrip(day: "05", prefix: "OLD"), modifiedAt: Date(), domicile: "ANC"))
        let new = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: Self.identityTrip(day: "20", prefix: "NEW"), modifiedAt: Date(), domicile: "ANC"))
        let legacy = [old, new].map { CrewAccessScheduleIdentity.replacingContainerID($0, with: "CA26-07-A70001") }
        let cache = ReimportTestCacheService()
        try cache.save(ScheduleCacheSnapshotV2(crewAccessSchedules: legacy, bidproSchedules: [], lastSyncAt: Date(), migratedAt: nil))
        let vm = AppViewModel(
            cacheService: cache, notificationService: ReimportNotificationNoop(),
            friendScheduleCloudKitService: ReimportTestFriendService(),
            deviceScheduleCloudKitService: RecordingDeviceScheduleService(),
            crewAccessImportCloudKitService: ImportRaceService(cloud: harness.cloud),
            keychainService: IdentityProjectionKeychain(identity: try JSONEncoder().encode(identity)),
            crewAccessImportsDirectory: harness.device.importsDirectory
        )
        XCTAssertEqual(Set(vm.crewAccessSchedules.map(\.id)), ["CA:2604:A70001", "CA:2605:A70001"])
        XCTAssertEqual(normalizeCalendarTrips(from: vm.crewAccessSchedules).count, 2)
        XCTAssertTrue(harness.device.jsonFileNames().isEmpty, "Projection never manufactures or renames canonical source files")
        let before = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy[0])) as? [String: Any])
        let after = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(vm.crewAccessSchedules[0])) as? [String: Any])
        XCTAssertEqual(Set(before.keys), Set(after.keys), "Existing derived Codable shape is unchanged")
    }

    func test_timelineSelectionRevalidatesExactOwnerAndFailsClosed() throws {
        let old = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: Self.identityTrip(day: "05", prefix: "SAME"), modifiedAt: Date(), domicile: "ANC"))
        let new = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: Self.identityTrip(day: "20", prefix: "SAME"), modifiedAt: Date(), domicile: "ANC"))
        let anchor = try XCTUnwrap(old.legs.first)
        let selection = try XCTUnwrap(TimelineTripActionSelection(leg: anchor, schedules: [old, new]))
        XCTAssertEqual(selection.resolvedIDs(in: [old, new]), [old.id])
        XCTAssertTrue(selection.matches(try XCTUnwrap(old.legs.last), in: [old, new]))
        XCTAssertFalse(selection.matches(try XCTUnwrap(new.legs.first), in: [old, new]))
        XCTAssertTrue(selection.resolvedIDs(in: [new]).isEmpty)
        XCTAssertFalse(selection.matches(anchor, in: [new]))
        XCTAssertNil(TimelineTripActionSelection(leg: anchor, schedules: []))
        XCTAssertNil(TimelineTripActionSelection(leg: anchor, schedules: [old, old]))
        XCTAssertTrue(selection.resolvedIDs(in: [old, old]).isEmpty)
        func changedSchedule(_ change: (inout TripLeg) -> Void) -> PayPeriodSchedule {
            var legs = old.legs
            change(&legs[0])
            return PayPeriodSchedule(id: old.id, label: old.label, tripCount: old.tripCount, legCount: legs.count, openTimeCount: old.openTimeCount, updatedAt: old.updatedAt, legs: legs, openTimeTrips: old.openTimeTrips)
        }
        XCTAssertTrue(selection.resolvedIDs(in: [changedSchedule { $0.id = UUID() }]).isEmpty)
        XCTAssertTrue(selection.resolvedIDs(in: [changedSchedule { $0.payPeriod = new.id }]).isEmpty)
        XCTAssertTrue(selection.resolvedIDs(in: [changedSchedule { $0.pairing = "OTHER" }]).isEmpty)
        XCTAssertEqual(selection.resolvedIDs(in: [changedSchedule { $0.depUTC = "2026-07-05T13:00:00Z" }]), [old.id], "A genuine revision retaining the Trip and anchor is the same delete intent")
        let aggregate = PayPeriodSchedule(id: old.id, label: old.label, tripCount: 2, legCount: 4, openTimeCount: 0, updatedAt: old.updatedAt, legs: old.legs + new.legs, openTimeTrips: [])
        XCTAssertTrue(selection.resolvedIDs(in: [aggregate]).isEmpty, "Deleting a schedule cannot remove another Trip in a legacy aggregate")
        let legacy = CrewAccessScheduleIdentity.replacingContainerID(old, with: "CA:legacy:A70001:unknown")
        let legacySelection = try XCTUnwrap(TimelineTripActionSelection(leg: try XCTUnwrap(legacy.legs.first), schedules: [legacy]))
        XCTAssertTrue(legacySelection.resolvedIDs(in: [legacy]).isEmpty)
        XCTAssertNotNil(legacySelection.resolvedSchedule(in: [legacy]), "Read-only single-Trip export still resolves a legacy owner")
    }

    func test_repeatedFlightsUseScheduledSummaryHotelAndUTCContext() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TripSummaryContexts-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: Self.identityTrip(day: "05", prefix: "SAME"), modifiedAt: Date(), domicile: "ANC"))
        let new = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: Self.identityTrip(day: "20", prefix: "SAME"), modifiedAt: Date(), domicile: "ANC"))
        for (day, credit, hotel) in [("05", "4:00", "Old Hotel"), ("20", "8:00", "New Hotel")] {
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.identityTrip(day: day, prefix: "SAME"))) as? [String: Any])
            root["creditTime"] = credit
            root["hotelDetails"] = ["SDF: \(hotel) +1-555-555-5555 (15:30)"]
            // Deliberately unrelated filenames: local-date guessing cannot provide source identity.
            try JSONSerialization.data(withJSONObject: root).write(to: directory.appendingPathComponent("observation-\(day).json"))
        }
        let loaded = CrewAccessTripSummaryStore.load(directory: directory)
        let contexts = CrewAccessTripSummaryStore.contextsByLegID(in: old.legs + new.legs)
        let first = try XCTUnwrap(old.legs.first)
        let second = try XCTUnwrap(new.legs.first)
        XCTAssertNotEqual(contexts[first.id], contexts[second.id])
        XCTAssertEqual(loaded.summary(for: first, contextKey: contexts[first.id])?.creditTime, "4:00")
        XCTAssertEqual(loaded.summary(for: second, contextKey: contexts[second.id])?.creditTime, "8:00")
        XCTAssertEqual(loaded.summary(for: first, contextKey: contexts[first.id])?.hotelByStation["SDF"], "Old Hotel")
        XCTAssertEqual(loaded.summary(for: second, contextKey: contexts[second.id])?.hotelByStation["SDF"], "New Hotel")
        XCTAssertNil(loaded.byTripID["A70001"])
        var missing = first
        missing.depUTC = nil
        missing.arrUTC = "invalid"
        XCTAssertEqual(loaded.departureUTC(for: missing, contextKey: contexts[first.id]), Self.date("2026-07-05T12:00:00Z"))
        XCTAssertEqual(loaded.arrivalUTC(for: missing, contextKey: contexts[first.id]), Self.date("2026-07-05T14:00:00Z"))
        XCTAssertNil(loaded.departureUTC(for: missing, contextKey: nil), "Repeated full flight keys cannot authorize a legacy fallback")
        XCTAssertNil(loaded.departureUTC(for: missing, contextKey: "missing-context"), "A known context never falls back to another observation")
        var actual = first
        actual.depUTC = "2026-07-05T13:00:00Z"
        actual.arrUTC = "2026-07-05T15:00:00Z"
        XCTAssertEqual(loaded.departureUTC(for: actual, contextKey: contexts[first.id]), Self.date("2026-07-05T13:00:00Z"))
        XCTAssertEqual(loaded.arrivalUTC(for: actual, contextKey: contexts[first.id]), Self.date("2026-07-05T15:00:00Z"))
        XCTAssertTrue(TimelineTripPresentationSupport.isPastTrip(startingAt: first, in: old.legs + new.legs, nowUTC: Self.date("2026-07-10T00:00:00Z")) { loaded.arrivalUTC(for: $0, contextKey: contexts[$0.id]) })
        XCTAssertFalse(TimelineTripPresentationSupport.isPastTrip(startingAt: second, in: old.legs + new.legs, nowUTC: Self.date("2026-07-10T00:00:00Z")) { loaded.arrivalUTC(for: $0, contextKey: contexts[$0.id]) })
        var blocks = old.legs + new.legs
        for i in blocks.indices { blocks[i].block = i < old.legs.count ? "1:30" : "2:00" }
        XCTAssertEqual(TimelineTripPresentationSupport.blockCreditHHMM(startingAt: first, in: blocks), "3:00")
        XCTAssertEqual(TimelineTripPresentationSupport.blockCreditHHMM(startingAt: second, in: blocks), "4:00")
    }

    func test_summaryReimportKeepsLatestScheduledObservationAndRejectsDuplicateLegKeys() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SummaryReimport-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let payload = Self.identityTrip(day: "05", prefix: "SAME")
        let schedule = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: payload, modifiedAt: Date(), domicile: "ANC"))
        var leg = try XCTUnwrap(schedule.legs.first)
        let context = try XCTUnwrap(CrewAccessScheduleIdentity.scheduledSignature(schedule))
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
        for (name, credit, modifiedAt) in [("original", "4:00", 100.0), ("revision", "6:00", 200.0)] {
            root["creditTime"] = credit
            let url = directory.appendingPathComponent("\(name).json")
            try JSONSerialization.data(withJSONObject: root).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: modifiedAt)], ofItemAtPath: url.path)
        }
        let latest = CrewAccessTripSummaryStore.load(directory: directory)
        XCTAssertEqual(latest.summary(for: leg, contextKey: context)?.creditTime, "6:00")
        XCTAssertEqual(latest.summary(for: leg, contextKey: nil)?.creditTime, "6:00", "Same-context revisions are one observation")
        var items = try XCTUnwrap(root["items"] as? [[String: Any]])
        items.append(try XCTUnwrap(items.first))
        root["items"] = items
        let duplicateURL = directory.appendingPathComponent("duplicate-key.json")
        try JSONSerialization.data(withJSONObject: root).write(to: duplicateURL)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 300)], ofItemAtPath: duplicateURL.path)
        let duplicate = CrewAccessTripSummaryStore.load(directory: directory)
        leg.depUTC = nil
        XCTAssertNil(duplicate.departureUTC(for: leg, contextKey: context))
        XCTAssertNil(duplicate.departureUTC(for: leg, contextKey: nil))
    }

    func test_legacySourceFallbackRequiresOneUnambiguousObservation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LegacySummaryContexts-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var leg = try XCTUnwrap(AppViewModel.buildCrewAccessSchedule(from: Self.identityTrip(day: "05", prefix: "SAME"), modifiedAt: Date(), domicile: "ANC")?.legs.first)
        leg.depUTC = nil; leg.arrUTC = nil; leg.stdUTC = nil; leg.staUTC = nil; leg.originalSTDUTC = nil; leg.originalSTAUTC = nil
        XCTAssertTrue(CrewAccessTripSummaryStore.contextsByLegID(in: [leg]).isEmpty)
        for day in ["05", "20"] {
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.identityTrip(day: day, prefix: "SAME"))) as? [String: Any])
            var items = try XCTUnwrap(root["items"] as? [[String: Any]])
            for i in items.indices {
                for key in ["stdUtc", "staUtc", "originalStdUtc", "originalStaUtc"] { items[i].removeValue(forKey: key) }
            }
            root["items"] = items
            root["creditTime"] = "5:00"
            try JSONSerialization.data(withJSONObject: root).write(to: directory.appendingPathComponent("legacy-\(day).json"))
            let loaded = CrewAccessTripSummaryStore.load(directory: directory)
            if day == "05" {
                XCTAssertEqual(loaded.departureUTC(for: leg, contextKey: nil), Self.date("2026-07-05T12:00:00Z"))
                XCTAssertEqual(loaded.summary(for: leg, contextKey: nil)?.creditTime, "5:00")
            } else {
                XCTAssertNil(loaded.departureUTC(for: leg, contextKey: nil))
                XCTAssertNil(loaded.arrivalUTC(for: leg, contextKey: nil))
                XCTAssertNil(loaded.summary(for: leg, contextKey: nil))
            }
        }
    }

    // MARK: - Fixtures

    private static let originalGeneratedAt = "2026-07-18T12:00:00Z"
    private static let revisedGeneratedAt = "2026-07-20T23:45:00Z"

    private static func a70393RPreTripPayload(from data: Data) throws -> CrewAccessTripJSON {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let trips = try XCTUnwrap(root["trips"] as? [[String: Any]])
        let trip = try XCTUnwrap(trips.first { ($0["tripNumber"] as? String) == "A70393R" })
        let events = try XCTUnwrap(trip["events"] as? [[String: Any]])
        let flightEvents = events.filter {
            let type = $0["type"] as? String
            return type == "flight" || type == "deadhead"
        }
        let items = try flightEvents.map { event -> CrewAccessTripItemJSON in
            let start = try XCTUnwrap(event["start"] as? [String: Any])
            let end = try XCTUnwrap(event["end"] as? [String: Any])
            let startInstant = try XCTUnwrap(start["instant"] as? String)
            let endInstant = try XCTUnwrap(end["instant"] as? String)
            return CrewAccessTripItemJSON(
                sequence: try XCTUnwrap(event["sequence"] as? Int),
                depAirport: try XCTUnwrap(event["origin"] as? String),
                arrAirport: try XCTUnwrap(event["destination"] as? String),
                deadhead: (event["type"] as? String) == "deadhead",
                flight: try XCTUnwrap(event["flightNumber"] as? String),
                startUtc: startInstant,
                endUtc: endInstant,
                startLocalDisplay: (start["local"] as? String) ?? startInstant,
                endLocalDisplay: (end["local"] as? String) ?? endInstant,
                originTz: start["timeZone"] as? String,
                destinationTz: end["timeZone"] as? String,
                timeDerivation: "bp-export-real-fixture",
                aircraft: (event["aircraft"] as? String) ?? "",
                block: (event["blockTime"] as? String) ?? "",
                stdUtc: nil,
                staUtc: nil,
                atdUtc: nil,
                ataUtc: nil,
                tailNumber: nil,
                stableLegId: UUID().uuidString
            )
        }
        let tripStart = try XCTUnwrap(trip["start"] as? [String: Any])
        let tripStartInstant = try XCTUnwrap(tripStart["instant"] as? String)
        return CrewAccessTripJSON(
            schemaVersion: 1,
            source: "bp-export-real-fixture",
            sourceVersion: root["schemaVersion"] as? String ?? "unknown",
            mappingVersion: "external",
            generatedAt: root["exportedAt"] as? String ?? "2026-08-05T00:00:00Z",
            tripId: "A70393R",
            tripInformationDate: String(tripStartInstant.prefix(10)),
            creditTime: nil,
            tripDays: nil,
            tafb: nil,
            dutyTotals: [],
            hotelDetails: [],
            crew: [],
            items: items
        )
    }

    private static func assertA70393RCanonicalLegs(
        _ legs: [TripLeg],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let sorted = legs.sorted { $0.leg < $1.leg }
        XCTAssertEqual(sorted.map(\.flight), ["5X059", "5X080"], file: file, line: line)
        let first = try XCTUnwrap(sorted.first, file: file, line: line)
        XCTAssertEqual(first.originalSTDUTC, "2026-08-05T23:34:00Z", file: file, line: line)
        XCTAssertEqual(first.stdUTC, "2026-08-05T23:34:00Z", file: file, line: line)
        XCTAssertEqual(first.atdUTC, "2026-08-05T23:45:00Z", file: file, line: line)
        XCTAssertEqual(first.originalSTAUTC, "2026-08-06T04:36:00Z", file: file, line: line)
        XCTAssertEqual(first.staUTC, "2026-08-06T04:36:00Z", file: file, line: line)
        XCTAssertEqual(first.ataUTC, "2026-08-06T04:43:00Z", file: file, line: line)
        XCTAssertNil(first.scheduledDepartureObservedAtUTC, file: file, line: line)
        XCTAssertNil(first.scheduledArrivalObservedAtUTC, file: file, line: line)
        XCTAssertEqual(first.actualDepartureObservedAtUTC, "2026-08-09T02:15:00Z", file: file, line: line)
        XCTAssertEqual(first.actualArrivalObservedAtUTC, "2026-08-09T02:15:00Z", file: file, line: line)
        XCTAssertEqual(first.block, "04:58", file: file, line: line)
        XCTAssertEqual(first.aircraftType, "747", file: file, line: line)
        XCTAssertNil(first.aircraftRegistration, file: file, line: line)

        let second = try XCTUnwrap(sorted.dropFirst().first, file: file, line: line)
        XCTAssertEqual(second.originalSTDUTC, "2026-08-07T09:10:00Z", file: file, line: line)
        XCTAssertEqual(second.stdUTC, "2026-08-07T09:10:00Z", file: file, line: line)
        XCTAssertEqual(second.atdUTC, "2026-08-07T09:26:00Z", file: file, line: line)
        XCTAssertEqual(second.originalSTAUTC, "2026-08-07T14:19:00Z", file: file, line: line)
        XCTAssertEqual(second.staUTC, "2026-08-07T14:19:00Z", file: file, line: line)
        XCTAssertEqual(second.ataUTC, "2026-08-07T14:11:00Z", file: file, line: line)
        XCTAssertNil(second.scheduledDepartureObservedAtUTC, file: file, line: line)
        XCTAssertNil(second.scheduledArrivalObservedAtUTC, file: file, line: line)
        XCTAssertEqual(second.actualDepartureObservedAtUTC, "2026-08-09T02:15:00Z", file: file, line: line)
        XCTAssertEqual(second.actualArrivalObservedAtUTC, "2026-08-09T02:15:00Z", file: file, line: line)
        XCTAssertEqual(second.block, "04:45", file: file, line: line)
        XCTAssertEqual(second.aircraftType, "747", file: file, line: line)
        XCTAssertNil(second.aircraftRegistration, file: file, line: line)
    }

    private static func assertA70393RExport(
        _ events: [ExportEvent],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let first = try XCTUnwrap(events.first, file: file, line: line)
        XCTAssertEqual(first.start.instant, "2026-08-05T23:45:00Z", file: file, line: line)
        XCTAssertEqual(first.end.instant, "2026-08-06T04:43:00Z", file: file, line: line)
        XCTAssertEqual(first.departure?.originalScheduled?.instant, "2026-08-05T23:34:00Z", file: file, line: line)
        XCTAssertEqual(first.departure?.scheduled?.instant, "2026-08-05T23:34:00Z", file: file, line: line)
        XCTAssertNil(first.departure?.scheduled?.observedAt, file: file, line: line)
        XCTAssertEqual(first.departure?.actual?.instant, "2026-08-05T23:45:00Z", file: file, line: line)
        XCTAssertEqual(first.departure?.actual?.observedAt, "2026-08-09T02:15:00Z", file: file, line: line)
        XCTAssertEqual(first.arrival?.originalScheduled?.instant, "2026-08-06T04:36:00Z", file: file, line: line)
        XCTAssertEqual(first.arrival?.scheduled?.instant, "2026-08-06T04:36:00Z", file: file, line: line)
        XCTAssertEqual(first.arrival?.actual?.instant, "2026-08-06T04:43:00Z", file: file, line: line)
        XCTAssertEqual(first.arrival?.actual?.observedAt, "2026-08-09T02:15:00Z", file: file, line: line)
        XCTAssertEqual(first.blockTime, "04:58", file: file, line: line)
        XCTAssertEqual(first.aircraft, "747", file: file, line: line)
        XCTAssertNil(first.aircraftRegistration, file: file, line: line)

        let second = try XCTUnwrap(events.dropFirst().first, file: file, line: line)
        XCTAssertEqual(second.start.instant, "2026-08-07T09:26:00Z", file: file, line: line)
        XCTAssertEqual(second.end.instant, "2026-08-07T14:11:00Z", file: file, line: line)
        XCTAssertEqual(second.departure?.originalScheduled?.instant, "2026-08-07T09:10:00Z", file: file, line: line)
        XCTAssertEqual(second.departure?.scheduled?.instant, "2026-08-07T09:10:00Z", file: file, line: line)
        XCTAssertEqual(second.departure?.actual?.instant, "2026-08-07T09:26:00Z", file: file, line: line)
        XCTAssertEqual(second.arrival?.originalScheduled?.instant, "2026-08-07T14:19:00Z", file: file, line: line)
        XCTAssertEqual(second.arrival?.scheduled?.instant, "2026-08-07T14:19:00Z", file: file, line: line)
        XCTAssertEqual(second.arrival?.actual?.instant, "2026-08-07T14:11:00Z", file: file, line: line)
        XCTAssertEqual(second.arrival?.actual?.observedAt, "2026-08-09T02:15:00Z", file: file, line: line)
        XCTAssertEqual(second.blockTime, "04:45", file: file, line: line)
        XCTAssertEqual(second.aircraft, "747", file: file, line: line)
        XCTAssertNil(second.aircraftRegistration, file: file, line: line)
    }

    /// Both generations use the same pairing and overlap in UTC. Their departure times straddle
    /// the BP26-04 / BP26-05 03:00 ANC boundary, and their information dates use different months,
    /// so production identity classifies the old one as a different-ID time-overlap replacement.
    private func crossBidPeriodOldTrip() -> CrewAccessTripJSON {
        Self.trip(
            tripID: "T910026",
            tripInformationDate: "2026-06-30",
            generatedAt: "2026-07-12T10:30:00Z",
            items: [
                Self.item(
                    sequence: 1,
                    from: "ANC",
                    to: "SDF",
                    flight: "71",
                    startUtc: "2026-07-12T10:00:00Z",
                    endUtc: "2026-07-12T12:30:00Z"
                )
            ]
        )
    }

    private func crossBidPeriodReplacementTrip() -> CrewAccessTripJSON {
        Self.trip(
            tripID: "T910026",
            tripInformationDate: "2026-07-02",
            generatedAt: "2026-07-12T11:30:00Z",
            items: [
                Self.item(
                    sequence: 1,
                    from: "ANC",
                    to: "SDF",
                    flight: "72",
                    startUtc: "2026-07-12T11:15:00Z",
                    endUtc: "2026-07-12T14:00:00Z"
                )
            ]
        )
    }

    /// `ANC–SZX` then a deadhead `SZX–ANC`.
    private func originalTrip() -> CrewAccessTripJSON {
        Self.trip(
            tripID: tripID,
            tripInformationDate: tripInformationDate,
            generatedAt: Self.originalGeneratedAt,
            items: [
                Self.item(
                    sequence: 1,
                    from: "ANC",
                    to: "SZX",
                    flight: "61",
                    startUtc: "2026-07-20T06:00:00Z",
                    endUtc: "2026-07-20T18:30:00Z"
                ),
                Self.item(
                    sequence: 2,
                    from: "SZX",
                    to: "ANC",
                    flight: "8801",
                    startUtc: "2026-07-21T02:00:00Z",
                    endUtc: "2026-07-21T14:00:00Z",
                    deadhead: true
                )
            ]
        )
    }

    /// The rebuild: the already-flown `ANC–SZX` is unchanged, a GND repositioning is inserted, and
    /// the return operates from HKG.
    private func revisedTrip() -> CrewAccessTripJSON {
        Self.trip(
            tripID: tripID,
            tripInformationDate: tripInformationDate,
            generatedAt: Self.revisedGeneratedAt,
            items: [
                Self.item(
                    sequence: 1,
                    from: "ANC",
                    to: "SZX",
                    flight: "61",
                    startUtc: "2026-07-20T06:00:00Z",
                    endUtc: "2026-07-20T18:30:00Z"
                ),
                Self.item(
                    sequence: 2,
                    from: "SZX",
                    to: "HKG",
                    flight: "GND",
                    startUtc: "2026-07-21T01:00:00Z",
                    endUtc: "2026-07-21T04:00:00Z"
                ),
                Self.item(
                    sequence: 3,
                    from: "HKG",
                    to: "ANC",
                    flight: "62",
                    startUtc: "2026-07-21T09:00:00Z",
                    endUtc: "2026-07-21T20:00:00Z"
                )
            ]
        )
    }

    private static let raceDecoyTripID = "T900099"
    private static let raceDecoyTripDate = "2026-07-22"

    /// A second trip, imported and then deleted, purely to leave a deletion intent behind for the
    /// deletion-intent delete branch.
    private static func raceDecoyTrip() -> CrewAccessTripJSON {
        trip(
            tripID: raceDecoyTripID,
            tripInformationDate: raceDecoyTripDate,
            generatedAt: "2026-07-19T12:00:00Z",
            items: [
                item(
                    sequence: 1,
                    from: "ANC",
                    to: "ORD",
                    flight: "990",
                    startUtc: "2026-07-22T06:00:00Z",
                    endUtc: "2026-07-22T12:00:00Z"
                )
            ]
        )
    }

    private static let outOfRetentionTripID = "T900001"
    private static let outOfRetentionGeneratedAt = "2025-12-04T10:00:00Z"

    /// A trip in BP26-01, i.e. outside a "current plus one previous" retention window anchored in
    /// BP26-05.
    private static func outOfRetentionTrip(
        generatedAt: String = outOfRetentionGeneratedAt
    ) -> CrewAccessTripJSON {
        trip(
            tripID: outOfRetentionTripID,
            tripInformationDate: "2025-12-05",
            generatedAt: generatedAt,
            items: [
                item(
                    sequence: 1,
                    from: "ANC",
                    to: "SDF",
                    flight: "70",
                    startUtc: "2025-12-05T06:00:00Z",
                    endUtc: "2025-12-05T12:00:00Z"
                ),
                item(
                    sequence: 2,
                    from: "SDF",
                    to: "ANC",
                    flight: "71",
                    startUtc: "2025-12-06T06:00:00Z",
                    endUtc: "2025-12-06T12:00:00Z"
                )
            ]
        )
    }

    private static func trip(
        tripID: String,
        tripInformationDate: String,
        generatedAt: String,
        items: [CrewAccessTripItemJSON],
        schemaVersion: Int = 1
    ) -> CrewAccessTripJSON {
        CrewAccessTripJSON(
            schemaVersion: schemaVersion,
            source: "crewaccess_print_pdf",
            sourceVersion: "1",
            mappingVersion: "1",
            generatedAt: generatedAt,
            tripId: tripID,
            tripInformationDate: tripInformationDate,
            creditTime: nil,
            tripDays: nil,
            tafb: nil,
            dutyTotals: [],
            hotelDetails: [],
            crew: [],
            items: items
        )
    }

    private static func item(
        sequence: Int,
        from: String,
        to: String,
        flight: String,
        startUtc: String,
        endUtc: String,
        deadhead: Bool = false,
        stdUtc: String? = nil,
        staUtc: String? = nil,
        atdUtc: String? = nil,
        ataUtc: String? = nil
    ) -> CrewAccessTripItemJSON {
        CrewAccessTripItemJSON(
            sequence: sequence,
            depAirport: from,
            arrAirport: to,
            deadhead: deadhead,
            flight: flight,
            startUtc: startUtc,
            endUtc: endUtc,
            startLocalDisplay: startUtc,
            endLocalDisplay: endUtc,
            originTz: "UTC",
            destinationTz: "UTC",
            timeDerivation: "utc",
            aircraft: "B767",
            block: "0:00",
            stdUtc: stdUtc ?? startUtc,
            staUtc: staUtc ?? endUtc,
            atdUtc: atdUtc,
            ataUtc: ataUtc,
            tailNumber: nil
        )
    }

    private static func fileName(tripID: String, date: String) -> String {
        "\(date)_\(tripID).json"
    }

    /// Builds the pending import through the same schedule builder the PDF path uses, so the test
    /// asserts against production leg and trip key formats rather than hand-rolled ones.
    private static func pendingImport(for payload: CrewAccessTripJSON) -> PendingImport {
        PendingImport(
            id: UUID(),
            source: .crewAccessPDF,
            sourceFileName: "synthetic-\(payload.tripId).pdf",
            tripId: payload.tripId,
            tripDate: payload.tripInformationDate,
            parsedSchedule: AppViewModel.buildCrewAccessSchedule(from: payload, modifiedAt: Date(), domicile: "ANC"),
            jsonPayload: payload,
            warnings: [],
            errors: [],
            createdAt: Date(),
            rawExtractStats: RawExtractStats(pageCount: 1, characterCount: 100, lineCount: 10)
        )
    }

    private func legs(in viewModel: AppViewModel, pairing: String) -> [TripLeg] {
        viewModel.schedules
            .flatMap(\.legs)
            .filter { $0.pairing == pairing }
            .sorted { $0.leg < $1.leg }
    }

    func test_schema2OnTimeFlightPreservesScheduledAndActualHistoryAfterConfirm() async throws {
        pinRetentionSelection("ALL")
        let payload = Self.trip(
            tripID: "ONTIME01",
            tripInformationDate: "2026-07-20",
            generatedAt: "2026-07-21T01:00:00Z",
            items: [
                Self.item(
                    sequence: 1, from: "ANC", to: "SDF", flight: "ON1",
                    startUtc: "2026-07-20T12:00:00Z", endUtc: "2026-07-20T14:00:00Z",
                    atdUtc: "2026-07-20T12:00:00Z", ataUtc: "2026-07-20T14:00:00Z"
                ),
                Self.item(
                    sequence: 2, from: "SDF", to: "ANC", flight: "ON2",
                    startUtc: "2026-07-20T16:00:00Z", endUtc: "2026-07-20T18:00:00Z",
                    atdUtc: "2026-07-20T16:00:00Z", ataUtc: "2026-07-20T18:00:00Z"
                )
            ],
            schemaVersion: 2
        )
        let harness = try makeHarness(name: "on-time-history")
        let vm = harness.device.viewModel
        vm.pendingImport = Self.pendingImport(for: payload)
        XCTAssertTrue(try XCTUnwrap(vm.pendingImport).canConfirm)

        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: [])

        XCTAssertTrue(confirmed)
        XCTAssertNil(vm.pendingImport)
        XCTAssertEqual(vm.crewAccessSchedules.flatMap(\.legs).count, 2)
        let url = try XCTUnwrap(harness.device.jsonFileNames().first)
        let persisted = try JSONDecoder().decode(
            CrewAccessTripJSON.self,
            from: Data(contentsOf: harness.device.importsDirectory.appendingPathComponent(url))
        )
        XCTAssertEqual(persisted.items.map(\.stdUtc), payload.items.map(\.stdUtc))
        XCTAssertEqual(persisted.items.map(\.staUtc), payload.items.map(\.staUtc))
        XCTAssertEqual(persisted.items.map(\.atdUtc), payload.items.map(\.atdUtc))
        XCTAssertEqual(persisted.items.map(\.ataUtc), payload.items.map(\.ataUtc))
        await vm.reconcileCrewAccessSchedulesWithImportFiles()
        XCTAssertEqual(vm.crewAccessSchedules.flatMap(\.legs).count, 2)
    }

    // MARK: - Harness

    @MainActor
    private struct Device {
        let viewModel: AppViewModel
        let importsDirectory: URL
        let defaultsSuiteName: String

        func localFileNames() -> [String] {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: importsDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            return urls.map(\.lastPathComponent).sorted()
        }

        /// Visible source files only — stashed stale files are hidden dotfiles and are deliberately
        /// excluded, exactly as the import-file scan excludes them.
        func jsonFileNames() -> [String] {
            localFileNames().filter { $0.lowercased().hasSuffix(".json") }
        }
    }

    @MainActor
    private struct Harness {
        let device: Device
        let cloud: ImportRaceCloud
        let deviceSchedules: RecordingDeviceScheduleService
        let importFingerprintLedger: ImportFingerprintLedger

        /// Drives a full Confirm and waits for its CloudKit upload to land, so the import
        /// transaction is closed before the test asserts.
        func confirm(payload: CrewAccessTripJSON) async {
            device.viewModel.pendingImport = CrewAccessInProgressTripReimportTests.pendingImport(for: payload)
            await device.viewModel.confirmPendingImport()
            await settle()
        }

        /// Wait for the transaction's actual publication boundary, including its owned upload.
        func settle() async {
            let idle = XCTestExpectation(description: "import transaction finished")
            let subscription = device.viewModel.$crewAccessImportTransactionDepth
                .filter { $0 == 0 }.prefix(1).sink { _ in idle.fulfill() }
            defer { subscription.cancel() }
            let result = await XCTWaiter.fulfillment(of: [idle], timeout: 10)
            XCTAssertEqual(result, .completed, "import publication must finish")
        }
    }

    /// - Parameter retentionReferenceDate: pins the retention window. Defaults to a date inside
    ///   BP26-05 so no test depends on the machine clock; the retention *selection* still defaults
    ///   to "ALL", so retention is inert unless a test opts in via `pinRetentionSelection`.
    private func makeHarness(
        name: String = "A",
        cloud: ImportRaceCloud? = nil,
        importsDirectory: URL? = nil,
        retentionReferenceDate: Date = CrewAccessInProgressTripReimportTests.date("2026-07-20T12:00:00Z"),
        replacementDerivedStateInvalidator: (@Sendable () async throws -> Void)? = {},
        replacementInvalidationTimeoutNanoseconds: UInt64 = 2_000_000_000,
        crewAccessImportService: CrewAccessPDFImportServiceProtocol = CrewAccessPDFImportService(),
        importCommitVerificationFaultInjector: (@MainActor @Sendable (URL) throws -> Void)? = nil,
        notificationService: NextReportNotificationServiceProtocol = ReimportNotificationNoop(),
        flightCountdownCoordinator: FlightCountdownCoordinator = FlightCountdownCoordinator(),
        crewAccessImportCloudKitService: ((ImportRaceCloud) -> CrewAccessImportCloudKitServicing)? = nil
    ) throws -> Harness {
        let cloud = cloud ?? ImportRaceCloud()
        let directory = importsDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("CrewAccessReimportTests-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suiteName = "CrewAccessReimportTests.\(name).\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let deviceSchedules = RecordingDeviceScheduleService()
        let importFingerprintLedger = ImportFingerprintLedger(defaults: defaults)
        let resolvedImportCloudKitService: CrewAccessImportCloudKitServicing
        if let crewAccessImportCloudKitService {
            resolvedImportCloudKitService = crewAccessImportCloudKitService(cloud)
        } else {
            resolvedImportCloudKitService = ImportRaceService(cloud: cloud)
        }

        let viewModel = AppViewModel(
            cacheService: ReimportTestCacheService(),
            notificationService: notificationService,
            crewAccessImportService: crewAccessImportService,
            friendScheduleCloudKitService: ReimportTestFriendService(),
            deviceScheduleCloudKitService: deviceSchedules,
            crewAccessImportCloudKitService: resolvedImportCloudKitService,
            syncStateDefaults: defaults,
            importFingerprintLedger: importFingerprintLedger,
            replacementDerivedStateInvalidator: replacementDerivedStateInvalidator,
            replacementInvalidationTimeoutNanoseconds: replacementInvalidationTimeoutNanoseconds,
            importCommitVerificationFaultInjector: importCommitVerificationFaultInjector,
            flightCountdownCoordinator: flightCountdownCoordinator,
            crewAccessImportsDirectory: directory,
            retentionReferenceDate: { retentionReferenceDate }
        )
        viewModel.verifiedIdentity = VerifiedIdentityProfile(
            cloudKitRecordName: "_rec_\(gemsID)",
            name: "Test Pilot",
            gemsID: gemsID,
            domicile: "ANC",
            equipment: "747",
            seat: "CA",
            dateOfHire: "2000-01-01",
            isAdminEligible: false,
            adminPolicyFingerprint: nil,
            verifiedAt: Date()
        )
        viewModel.currentCloudKitRecordName = "_rec_\(gemsID)"

        let device = Device(viewModel: viewModel, importsDirectory: directory, defaultsSuiteName: suiteName)
        devices.append(device)
        return Harness(
            device: device,
            cloud: cloud,
            deviceSchedules: deviceSchedules,
            importFingerprintLedger: importFingerprintLedger
        )
    }

    /// Failure guard so a never-satisfied continuation fails the test instead of hanging CI.
    private func awaitOrFail(
        _ description: String,
        timeout: TimeInterval = 10,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ work: @escaping @Sendable () async -> Void
    ) async {
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask { await work(); return true }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if !finished {
            XCTFail("Timed out after \(timeout)s waiting for \(description)", file: file, line: line)
        }
    }
}

private actor ReplacementInvalidationSpy {
    private var calls = 0
    private let delayNanoseconds: UInt64

    init(delayNanoseconds: UInt64 = 0) {
        self.delayNanoseconds = delayNanoseconds
    }

    func recordCall() async {
        calls += 1
        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
    }

    func callCount() -> Int {
        calls
    }
}

// MARK: - Fake CloudKit collection with a pausable upload

/// Like the deletion-outbox tests' fake, plus the ability to hold an upload open so a test can
/// raise a foreground sync while the import transaction is still in flight.
private actor ImportRaceCloud {
    private struct Stored {
        var jsonData: Data
        var tripInformationDate: String?
        var updatedAt: Date
        var deletedAt: Date?
    }

    private var records: [String: Stored] = [:]
    private var clientTick: TimeInterval = 0
    private var uploadsPaused = false
    private var pausedUploads: [CheckedContinuation<Void, Never>] = []
    private var liveWaiters: [(tripID: String, continuation: CheckedContinuation<Void, Never>)] = []

    func setUploadsPaused(_ paused: Bool) {
        uploadsPaused = paused
        guard !paused else { return }
        let waiting = pausedUploads
        pausedUploads = []
        for continuation in waiting { continuation.resume() }
    }

    func upload(fileName: String, jsonData: Data, tripInformationDate: String?) async {
        if uploadsPaused {
            await withCheckedContinuation { pausedUploads.append($0) }
        }
        clientTick += 1
        records[fileName] = Stored(
            jsonData: jsonData,
            tripInformationDate: tripInformationDate,
            updatedAt: Date(timeIntervalSince1970: 1_000_000 + clientTick),
            deletedAt: nil
        )
        signal()
    }

    func tombstone(fileName: String) {
        guard var record = records[fileName] else { return }
        clientTick += 1
        record.deletedAt = Date(timeIntervalSince1970: 1_000_000 + clientTick)
        records[fileName] = record
    }

    /// Every record for the trip, as another device holding the previous view would tombstone it.
    func tombstoneAll(tripID: String) {
        let fileNames = records
            .filter { Self.tripID(in: $0.value.jsonData) == tripID }
            .map(\.key)
        for fileName in fileNames { tombstone(fileName: fileName) }
    }

    func liveGeneratedAt(tripID: String) -> String? {
        records.values
            .filter { $0.deletedAt == nil }
            .compactMap { try? JSONDecoder().decode(CrewAccessTripJSON.self, from: $0.jsonData) }
            .first { $0.tripId == tripID }?
            .generatedAt
    }

    func isTombstoned(fileName: String) -> Bool {
        records[fileName]?.deletedAt != nil
    }

    func waitUntilLive(tripID: String) async {
        if liveGeneratedAt(tripID: tripID) != nil { return }
        await withCheckedContinuation { liveWaiters.append((tripID, $0)) }
    }

    func allRecords() -> [CrewAccessImportCloudKitRecord] {
        records.map { name, stored in
            CrewAccessImportCloudKitRecord(
                fileName: name,
                jsonData: stored.jsonData,
                tripInformationDate: stored.tripInformationDate,
                firstDepartureUTC: nil,
                updatedAt: stored.updatedAt,
                deletedAt: stored.deletedAt
            )
        }
    }

    private func signal() {
        guard !liveWaiters.isEmpty else { return }
        var remaining: [(tripID: String, continuation: CheckedContinuation<Void, Never>)] = []
        for waiter in liveWaiters {
            if liveGeneratedAt(tripID: waiter.tripID) != nil {
                waiter.continuation.resume()
            } else {
                remaining.append(waiter)
            }
        }
        liveWaiters = remaining
    }

    private static func tripID(in jsonData: Data) -> String? {
        (try? JSONDecoder().decode(CrewAccessTripJSON.self, from: jsonData))?.tripId
    }
}

/// Holds one `fetchImportFiles` call open on the "network" so a test can drive
/// `confirmPendingImport` into its commit window while a fetch that already passed the
/// import-transaction entry gate is parked mid-flight. Only the first armed call is held; every
/// other call passes straight through to the fake cloud, so the deferred replay after the
/// transaction closes behaves normally.
private actor SuspendedFetchGate {
    private var isArmed = false
    private var hasParked = false
    private var parkedWaiters: [CheckedContinuation<Void, Never>] = []
    private var parked: CheckedContinuation<[CrewAccessImportCloudKitRecord], Never>?
    private var queuedRelease: [CrewAccessImportCloudKitRecord]?
    private var fetchCount = 0

    func arm() {
        isArmed = true
        hasParked = false
    }

    func fetchCallCount() -> Int { fetchCount }

    /// Resolves once the armed fetch is parked inside `fetchImportFiles`.
    func waitUntilParked() async {
        if hasParked { return }
        await withCheckedContinuation { parkedWaiters.append($0) }
    }

    func enter(passthrough: [CrewAccessImportCloudKitRecord]) async -> [CrewAccessImportCloudKitRecord] {
        fetchCount += 1
        guard isArmed else { return passthrough }
        isArmed = false
        hasParked = true
        let waiters = parkedWaiters
        parkedWaiters = []
        for waiter in waiters { waiter.resume() }
        if let queuedRelease {
            self.queuedRelease = nil
            return queuedRelease
        }
        return await withCheckedContinuation { parked = $0 }
    }

    /// Resumes the parked fetch with the record set it should apply.
    func release(returning records: [CrewAccessImportCloudKitRecord]) {
        if let parked {
            self.parked = nil
            parked.resume(returning: records)
        } else {
            queuedRelease = records
        }
    }
}

private struct SuspendableImportRaceService: CrewAccessImportCloudKitServicing {
    let cloud: ImportRaceCloud
    let gate: SuspendedFetchGate

    func uploadImportFile(
        gemsID: String,
        fileName: String,
        jsonData: Data,
        tripInformationDate: String?,
        firstDepartureUTC: String?
    ) async throws {
        await cloud.upload(fileName: fileName, jsonData: jsonData, tripInformationDate: tripInformationDate)
    }

    func fetchImportFiles(gemsID: String) async throws -> [CrewAccessImportCloudKitRecord] {
        let live = await cloud.allRecords()
        return await gate.enter(passthrough: live)
    }

    func tombstoneImportFile(gemsID: String, fileName: String) async throws {
        await cloud.tombstone(fileName: fileName)
    }
}

private struct ImportRaceService: CrewAccessImportCloudKitServicing {
    let cloud: ImportRaceCloud

    func uploadImportFile(
        gemsID: String,
        fileName: String,
        jsonData: Data,
        tripInformationDate: String?,
        firstDepartureUTC: String?
    ) async throws {
        await cloud.upload(fileName: fileName, jsonData: jsonData, tripInformationDate: tripInformationDate)
    }

    func fetchImportFiles(gemsID: String) async throws -> [CrewAccessImportCloudKitRecord] {
        await cloud.allRecords()
    }

    func tombstoneImportFile(gemsID: String, fileName: String) async throws {
        await cloud.tombstone(fileName: fileName)
    }
}

// MARK: - Stubs

private final class ReimportRoutedImportService: CrewAccessPDFImportServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private let payloadsByData: [Data: CrewAccessTripJSON]
    private var callCounts: [Data: Int] = [:]

    init(payloadsByData: [Data: CrewAccessTripJSON]) {
        self.payloadsByData = payloadsByData
    }

    func analyzeTrip(pdfData: Data, sourceFileName: String?) -> CrewAccessImportDraft {
        lock.lock()
        callCounts[pdfData, default: 0] += 1
        lock.unlock()

        guard let payload = payloadsByData[pdfData] else {
            return CrewAccessImportDraft(
                sourceFileName: sourceFileName,
                tripId: "",
                tripDate: "",
                parsedSchedule: nil,
                jsonPayload: nil,
                warnings: [],
                errors: [ImportErrorItem(
                    code: .schemaMismatch,
                    message: "Unexpected synthetic PDF payload",
                    remediation: "Register the payload in the routed test service."
                )],
                rawExtractStats: RawExtractStats(pageCount: 0, characterCount: 0, lineCount: 0)
            )
        }
        return CrewAccessImportDraft(
            sourceFileName: sourceFileName,
            tripId: payload.tripId,
            tripDate: payload.tripInformationDate,
            parsedSchedule: AppViewModel.buildCrewAccessSchedule(from: payload, modifiedAt: Date(), domicile: "ANC"),
            jsonPayload: payload,
            warnings: [],
            errors: [],
            rawExtractStats: RawExtractStats(pageCount: 1, characterCount: pdfData.count, lineCount: 1)
        )
    }

    func callCount(for data: Data) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return callCounts[data, default: 0]
    }
}

private final class CommitVerificationFileRemover: @unchecked Sendable {
    private let lock = NSLock()
    private var isArmed = false

    func arm() {
        lock.lock()
        isArmed = true
        lock.unlock()
    }

    func removeIfArmed(_ url: URL) throws {
        lock.lock()
        let shouldRemove = isArmed
        isArmed = false
        lock.unlock()
        guard shouldRemove else { return }
        try FileManager.default.removeItem(at: url)
    }
}

private final class OneShotDuplicateOwnerInjector: @unchecked Sendable {
    private let lock = NSLock()
    private let directory: URL
    private var armed = true

    init(directory: URL) {
        self.directory = directory
    }

    func injectOnce(from finalURL: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        guard armed else { return }
        armed = false
        try Data(contentsOf: finalURL).write(
            to: directory.appendingPathComponent("duplicate-owner.json"),
            options: .atomic
        )
    }
}

private final class CommitVerificationFileObservation: @unchecked Sendable {
    struct Snapshot {
        let finalURLExists: Bool
        let visibleFileNames: Set<String>
        let hiddenFileNames: Set<String>
    }

    private let lock = NSLock()
    private var capturedSnapshot: Snapshot?

    func capture(finalURL: URL) {
        let fm = FileManager.default
        let fileURLs = (try? fm.contentsOfDirectory(
            at: finalURL.deletingLastPathComponent(),
            includingPropertiesForKeys: nil
        )) ?? []
        let fileNames = fileURLs.map(\.lastPathComponent)
        let snapshot = Snapshot(
            finalURLExists: fm.fileExists(atPath: finalURL.standardizedFileURL.path),
            visibleFileNames: Set(fileNames.filter { !$0.hasPrefix(".") }),
            hiddenFileNames: Set(fileNames.filter { $0.hasPrefix(".") })
        )
        lock.lock()
        capturedSnapshot = snapshot
        lock.unlock()
    }

    func snapshot() -> Snapshot? {
        lock.lock()
        defer { lock.unlock() }
        return capturedSnapshot
    }
}

private struct ReimportNotificationNoop: NextReportNotificationServiceProtocol {
    func authorizationStatus() async -> UNAuthorizationStatus { .notDetermined }
    func requestAuthorization() async throws -> Bool { false }
    func invalidateNextReportNotifications() async {}
    func reschedule(
        schedules: [PayPeriodSchedule],
        notify48h: Bool,
        notify24h: Bool,
        notify12h: Bool
    ) async -> NotificationRescheduleResult {
        NotificationRescheduleResult(requested: 0, scheduled: 0, failed: 0)
    }
}

private actor ReimportNotificationSpy: NextReportNotificationServiceProtocol {
    private var oldIDs: Set<String> = []
    private var invalidations = 0

    func authorizationStatus() async -> UNAuthorizationStatus { .authorized }
    func requestAuthorization() async throws -> Bool { true }

    func invalidateNextReportNotifications() async {
        invalidations += 1
        oldIDs.removeAll()
    }

    func reschedule(
        schedules: [PayPeriodSchedule],
        notify48h: Bool,
        notify24h: Bool,
        notify12h: Bool
    ) async -> NotificationRescheduleResult {
        NotificationRescheduleResult(requested: 0, scheduled: 0, failed: 0)
    }

    func seedOldNotifications(_ ids: Set<String>) {
        oldIDs = ids
    }

    func invalidationCount() -> Int { invalidations }
    func oldNotificationIDs() -> Set<String> { oldIDs }
}

private actor SuspendedRescheduleNotificationService: NextReportNotificationServiceProtocol {
    private var reschedulesToPassBeforeSuspension: Int?
    private var suspendedRescheduleContinuation: CheckedContinuation<Void, Never>?
    private var suspensionObservedContinuations: [CheckedContinuation<Void, Never>] = []

    func authorizationStatus() async -> UNAuthorizationStatus { .authorized }
    func requestAuthorization() async throws -> Bool { true }
    func invalidateNextReportNotifications() async {}

    func reschedule(
        schedules: [PayPeriodSchedule],
        notify48h: Bool,
        notify24h: Bool,
        notify12h: Bool
    ) async -> NotificationRescheduleResult {
        if let remaining = reschedulesToPassBeforeSuspension, remaining > 0 {
            reschedulesToPassBeforeSuspension = remaining - 1
        } else if reschedulesToPassBeforeSuspension != nil {
            reschedulesToPassBeforeSuspension = nil
            let observers = suspensionObservedContinuations
            suspensionObservedContinuations.removeAll()
            for observer in observers { observer.resume() }
            await withCheckedContinuation { continuation in
                suspendedRescheduleContinuation = continuation
            }
        }
        return NotificationRescheduleResult(requested: 0, scheduled: 0, failed: 0)
    }

    func suspendReschedule(afterPassingCalls callCount: Int) {
        reschedulesToPassBeforeSuspension = callCount
    }

    func waitUntilRescheduleIsSuspended() async {
        if suspendedRescheduleContinuation != nil { return }
        await withCheckedContinuation { continuation in
            suspensionObservedContinuations.append(continuation)
        }
    }

    func resumeSuspendedReschedule() {
        suspendedRescheduleContinuation?.resume()
        suspendedRescheduleContinuation = nil
    }
}

private actor ReimportSnapshotNoop: FlightCountdownSnapshotClient {
    func persist(_ snapshot: FlightCountdownSnapshot?) async {}
    func reloadWidgets() async {}
}

/// Counts snapshot uploads so a test can assert that a failed import published nothing.
private actor RecordingDeviceScheduleService: DeviceScheduleCloudKitServicing {
    private var uploads = 0

    func uploadCount() -> Int { uploads }

    func uploadDeviceSchedule(
        gemsID: String,
        cloudKitRecordName: String,
        schedules: [PayPeriodSchedule],
        deviceID: String,
        source: DeviceScheduleSyncSource
    ) async throws {
        uploads += 1
    }

    func fetchDeviceSchedule(gemsID: String) async throws -> DeviceScheduleSnapshot? { nil }
}

private final class ReimportTestCacheService: ScheduleCacheServiceProtocol, @unchecked Sendable {
    private var snapshot: ScheduleCacheSnapshotV2?
    func load() -> ScheduleCacheSnapshotV2? { snapshot }
    func save(_ snapshot: ScheduleCacheSnapshotV2) throws { self.snapshot = snapshot }
    func clear() { snapshot = nil }
}

private struct ReimportTestFriendService: FriendScheduleCloudKitServicing {
    func uploadSchedule(gemsID: String, cloudKitRecordName: String, schedules: [PayPeriodSchedule]) async throws {}
    func uploadScheduleSnapshot(gemsID: String, ownerDisplayName: String, crewAccessTrips: [CrewAccessTripJSON]) async throws {}
    func requestFriend(myGEMSID: String, friendGEMSID: String, friendResetAt: Date?) async throws -> FriendScheduleCloudKitLink {
        FriendScheduleCloudKitLink(friendGEMSID: friendGEMSID, isAccepted: false, linkedAt: nil, requestedAt: Date())
    }
    func cancelFriendRequest(myGEMSID: String, friendGEMSID: String) async throws {}
    func deleteSharedScheduleData(gemsID: String) async throws {}
    func deleteFriendSharingData(gemsID: String) async throws {}
    func refreshConnections(myGEMSID: String, connections: [FriendConnection], friendResetAt: Date?) async throws -> FriendConnectionRefreshResult {
        FriendConnectionRefreshResult(connections: connections)
    }
}

private final class IdentityProjectionKeychain: KeychainServiceProtocol {
    private var identity: Data?
    init(identity: Data) { self.identity = identity }
    func save(data: Data, account: String) throws {
        if account == "verified_identity_profile_v1" { identity = data }
    }
    func load(account: String) throws -> Data? {
        account == "verified_identity_profile_v1" ? identity : nil
    }
    func delete(account: String) throws {
        if account == "verified_identity_profile_v1" { identity = nil }
    }
}
