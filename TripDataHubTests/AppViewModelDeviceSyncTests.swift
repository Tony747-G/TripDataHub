import CloudKit
import Combine
import CryptoKit
import UIKit
import UserNotifications
import XCTest
@testable import TripDataHub

@MainActor
final class AppViewModelDeviceSyncTests: XCTestCase {

    private let crewAccessOutboxStateKeys = [
        "crewaccess_tombstone_observed_v1",
        "crewaccess_deleted_payload_fingerprints_v1",
        "crewaccess_reimported_trip_keys_v1"
    ]

    override func setUp() {
        super.setUp()
        clearCrewAccessOutboxState()
    }

    override func tearDown() {
        clearCrewAccessOutboxState()
        super.tearDown()
    }

    func test_uploadDeviceSchedule_differentSchedules_uploadsAgain() async throws {
        let deviceService = FakeDeviceScheduleCloudKitService()
        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)

        vm.crewAccessSchedules = [makeSchedule(id: "CA26-01")]
        await vm.uploadDeviceScheduleIfNeeded(reason: "first")

        vm.crewAccessSchedules = [makeSchedule(id: "CA26-02")]
        await vm.uploadDeviceScheduleIfNeeded(reason: "second")

        let count = await deviceService.uploadCallCount
        XCTAssertEqual(count, 2)
    }

    func test_uploadDeviceSchedule_noVerifiedIdentity_skips() async throws {
        let deviceService = FakeDeviceScheduleCloudKitService()
        let vm = makeViewModel(deviceService: deviceService)
        vm.crewAccessSchedules = [makeSchedule(id: "CA26-01")]
        // no setVerifiedIdentity

        await vm.uploadDeviceScheduleIfNeeded(reason: "test")

        let count = await deviceService.uploadCallCount
        XCTAssertEqual(count, 0)
    }

    func test_uploadDeviceSchedule_emptySchedules_uploadsEmptySnapshot() async throws {
        // Empty crewAccessSchedules must still upload to propagate "all trips deleted" to other devices.
        let deviceService = FakeDeviceScheduleCloudKitService()
        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)
        // crewAccessSchedules stays empty

        await vm.uploadDeviceScheduleIfNeeded(reason: "test")

        let count = await deviceService.uploadCallCount
        XCTAssertEqual(count, 1)
        let uploaded = await deviceService.lastUploadedSchedules
        XCTAssertEqual(uploaded?.count, 0)
    }

    func test_InboxProvenanceSuppressesAggregateAndSelfClearsWithoutNegationMatching() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxProvenance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jsonURL = directory.appendingPathComponent("canonical.json")
        let payload = try XCTUnwrap(makeImportDraft(legCount: 2).jsonPayload)
        try JSONEncoder().encode(payload.replacingSource(with: "tdh-export-inbox"))
            .write(to: jsonURL, options: .atomic)

        let deviceService = FakeDeviceScheduleCloudKitService()
        let inboxVM = makeViewModel(
            deviceService: deviceService,
            crewAccessImportsDirectory: directory
        )
        setVerifiedIdentity(on: inboxVM)
        inboxVM.crewAccessSchedules = [makeSchedule(id: "CA26-06-INBOX")]
        let suppressed = await inboxVM.uploadDeviceScheduleIfNeeded(reason: "inbox provenance")

        XCTAssertFalse(suppressed)
        var uploadCount = await deviceService.uploadCallCount
        XCTAssertEqual(uploadCount, 0)

        try JSONEncoder().encode(payload.replacingSource(with: "not-tdh-export-inbox"))
            .write(to: jsonURL, options: .atomic)
        let nonInboxVM = makeViewModel(
            deviceService: deviceService,
            crewAccessImportsDirectory: directory
        )
        setVerifiedIdentity(on: nonInboxVM)
        nonInboxVM.crewAccessSchedules = [makeSchedule(id: "CA26-06-NONINBOX")]
        let exactNonMatchUploaded = await nonInboxVM.uploadDeviceScheduleIfNeeded(
            reason: "exact provenance non-match"
        )

        XCTAssertTrue(exactNonMatchUploaded)
        uploadCount = await deviceService.uploadCallCount
        XCTAssertEqual(uploadCount, 1)

        try Data("unreadable".utf8).write(to: jsonURL, options: .atomic)
        let indeterminateVM = makeViewModel(
            deviceService: deviceService,
            crewAccessImportsDirectory: directory
        )
        setVerifiedIdentity(on: indeterminateVM)
        indeterminateVM.crewAccessSchedules = [makeSchedule(id: "CA26-06-INDETERMINATE")]
        let indeterminateSuppressed = await indeterminateVM.uploadDeviceScheduleIfNeeded(
            reason: "indeterminate provenance"
        )

        XCTAssertFalse(indeterminateSuppressed)
        uploadCount = await deviceService.uploadCallCount
        XCTAssertEqual(uploadCount, 1)

        try FileManager.default.removeItem(at: jsonURL)
        let clearedVM = makeViewModel(
            deviceService: deviceService,
            crewAccessImportsDirectory: directory
        )
        setVerifiedIdentity(on: clearedVM)
        clearedVM.crewAccessSchedules = [makeSchedule(id: "CA26-06-CLEARED")]
        let resumed = await clearedVM.uploadDeviceScheduleIfNeeded(reason: "provenance cleared")

        XCTAssertTrue(resumed)
        uploadCount = await deviceService.uploadCallCount
        XCTAssertEqual(uploadCount, 2)
    }

    func test_InboxProvenanceSuppressesEveryPublicPublisherAndAllResumeAfterRemoval() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxPublicOrchestration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jsonURL = directory.appendingPathComponent("canonical.json")
        let basePayload = try XCTUnwrap(makeImportDraft(legCount: 2).jsonPayload)
        let inboxPayload = basePayload.replacingSource(with: PendingImportSource.tdhExportInbox.rawValue)
        try JSONEncoder().encode(inboxPayload).write(to: jsonURL, options: .atomic)

        let friendService = RecordingFriendCloudKitService()
        let deviceService = FakeDeviceScheduleCloudKitService()
        let fileService = RecordingCrewAccessImportCloudKitService()
        let vm = makeViewModel(
            importService: NoopImportService(),
            crewAccessImportsDirectory: directory,
            crewAccessImportCloudKitService: fileService,
            friendScheduleCloudKitService: friendService,
            deviceScheduleCloudKitService: deviceService
        )
        setVerifiedIdentity(on: vm)
        vm.isScheduleSharingEnabled = true
        vm.crewAccessSchedules = [makeSchedule(id: "CA26-06-PUBLIC1")]

        await vm.uploadSharedScheduleIfNeeded(reason: "inbox provenance")
        let deviceSuppressed = await vm.uploadDeviceScheduleIfNeeded(reason: "inbox provenance")
        let perFileSuppressed = await vm.uploadCrewAccessImportFile(at: jsonURL, json: inboxPayload)
        let tombstoneSuppressed = await vm.tombstoneCrewAccessImportFiles(fileNames: [jsonURL.lastPathComponent])
        let suppressedFriendCounts = await friendService.counts()
        let suppressedDeviceCount = await deviceService.uploadCallCount
        let suppressedFileUploads = await fileService.uploadCount()
        let suppressedTombstones = await fileService.tombstoneCount()
        XCTAssertEqual(suppressedFriendCounts.shared, 0)
        XCTAssertEqual(suppressedFriendCounts.web, 0)
        XCTAssertFalse(deviceSuppressed)
        XCTAssertEqual(suppressedDeviceCount, 0)
        XCTAssertTrue(perFileSuppressed, "an intentional no-op is a successful per-file outcome")
        XCTAssertEqual(suppressedFileUploads, 0)
        XCTAssertFalse(tombstoneSuppressed)
        XCTAssertEqual(suppressedTombstones, 0)

        let normalPayload = basePayload.replacingSource(with: "crewaccess-pdf")
        try JSONEncoder().encode(normalPayload).write(to: jsonURL, options: .atomic)
        await vm.uploadSharedScheduleIfNeeded(reason: "provenance removed")
        let devicePublished = await vm.uploadDeviceScheduleIfNeeded(reason: "provenance removed")
        let perFilePublished = await vm.uploadCrewAccessImportFile(at: jsonURL, json: normalPayload)
        let tombstonePublished = await vm.tombstoneCrewAccessImportFiles(fileNames: [jsonURL.lastPathComponent])
        let resumedFriendCounts = await friendService.counts()
        let resumedDeviceCount = await deviceService.uploadCallCount
        let resumedFileUploads = await fileService.uploadCount()
        let resumedTombstones = await fileService.tombstoneCount()
        XCTAssertEqual(resumedFriendCounts.shared, 1)
        XCTAssertEqual(resumedFriendCounts.web, 1)
        XCTAssertTrue(devicePublished)
        XCTAssertEqual(resumedDeviceCount, 1)
        XCTAssertTrue(perFilePublished)
        XCTAssertEqual(resumedFileUploads, 1)
        XCTAssertTrue(tombstonePublished)
        XCTAssertEqual(resumedTombstones, 1)
    }

    // MARK: - Fetch: newer remote replaces local

    func test_fetchLegacyFallback_appliesSnapshotWhenTimelineIsEmpty() async throws {
        let deviceService = FakeDeviceScheduleCloudKitService()
        let fetchKey = "device_schedule_last_fetch_at_v1"
        UserDefaults.standard.removeObject(forKey: fetchKey)
        defer { UserDefaults.standard.removeObject(forKey: fetchKey) }
        await deviceService.setSnapshot(DeviceScheduleSnapshot(
            ownerGEMSID: "7793942",
            ownerRecordName: "_rec",
            schedules: [makeSchedule(id: "CA26-99")],
            schemaVersion: 1,
            updatedAt: Date(),
            deviceID: "other-device",
            source: .iphone
        ))

        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = []

        await vm.fetchLegacyDeviceScheduleFallbackIfNeeded(reason: "test")

        XCTAssertEqual(vm.crewAccessSchedules.count, 1)
        XCTAssertEqual(vm.crewAccessSchedules[0].label, "CA26-99")
    }

    /// The legacy snapshot has no per-trip merge, so it must never overwrite a Timeline that
    /// the file-backed sync layer already rebuilt — regardless of how new the snapshot looks.
    func test_fetchLegacyFallback_neverOverwritesTimelineRebuiltFromFiles() async throws {
        let deviceService = FakeDeviceScheduleCloudKitService()
        let fetchKey = "device_schedule_last_fetch_at_v1"
        UserDefaults.standard.removeObject(forKey: fetchKey)
        defer { UserDefaults.standard.removeObject(forKey: fetchKey) }
        await deviceService.setSnapshot(DeviceScheduleSnapshot(
            ownerGEMSID: "7793942",
            ownerRecordName: "_rec",
            schedules: [makeSchedule(id: "CA26-99")],
            schemaVersion: 1,
            updatedAt: Date(timeIntervalSinceNow: 3600),
            deviceID: "other-device",
            source: .iphone
        ))

        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [makeSchedule(id: "CA26-from-files")]

        await vm.fetchLegacyDeviceScheduleFallbackIfNeeded(reason: "test")

        XCTAssertEqual(vm.crewAccessSchedules.map(\.id), ["CA26-from-files"])
        let fetchCount = await deviceService.fetchCallCount
        XCTAssertEqual(fetchCount, 0, "A non-empty Timeline must short-circuit before the network call")
    }

    func test_fetchLegacyFallback_alreadySeenSnapshot_isSkipped() async throws {
        let deviceService = FakeDeviceScheduleCloudKitService()
        let olderDate = Date(timeIntervalSinceNow: -3600)
        let newerDate = Date()
        await deviceService.setSnapshot(DeviceScheduleSnapshot(
            ownerGEMSID: "7793942",
            ownerRecordName: "_rec",
            schedules: [makeSchedule(id: "CA26-remote")],
            schemaVersion: 1,
            updatedAt: olderDate,
            deviceID: "other-device",
            source: .iphone
        ))

        let fetchKey = "device_schedule_last_fetch_at_v1"
        UserDefaults.standard.set(newerDate, forKey: fetchKey)
        defer { UserDefaults.standard.removeObject(forKey: fetchKey) }
        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = []

        await vm.fetchLegacyDeviceScheduleFallbackIfNeeded(reason: "test")

        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
    }

    func test_fetchLegacyFallback_sameDevice_isSkipped() async throws {
        let deviceService = FakeDeviceScheduleCloudKitService()
        let knownDeviceID = try XCTUnwrap(UIDevice.current.identifierForVendor?.uuidString)
        let fetchKey = "device_schedule_last_fetch_at_v1"
        UserDefaults.standard.removeObject(forKey: fetchKey)
        defer { UserDefaults.standard.removeObject(forKey: fetchKey) }

        await deviceService.setSnapshot(DeviceScheduleSnapshot(
            ownerGEMSID: "7793942",
            ownerRecordName: "_rec",
            schedules: [makeSchedule(id: "CA26-remote")],
            schemaVersion: 1,
            updatedAt: Date(),
            deviceID: knownDeviceID,
            source: .iphone
        ))

        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = []

        await vm.fetchLegacyDeviceScheduleFallbackIfNeeded(reason: "test")

        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
    }

    /// Server modification dates and local file mtimes measure different events, so the
    /// fallback must not compare them. With an empty Timeline a snapshot older than local
    /// file mtimes is still the best available data.
    func test_fetchLegacyFallback_doesNotCompareServerSnapshotToLocalFileTimestamp() async throws {
        let deviceService = FakeDeviceScheduleCloudKitService()
        let pastSnapshot = Date(timeIntervalSinceNow: -3600)
        let fetchKey = "device_schedule_last_fetch_at_v1"
        UserDefaults.standard.removeObject(forKey: fetchKey)
        defer { UserDefaults.standard.removeObject(forKey: fetchKey) }
        await deviceService.setSnapshot(DeviceScheduleSnapshot(
            ownerGEMSID: "7793942",
            ownerRecordName: "_rec",
            schedules: [makeSchedule(id: "CA26-remote-old")],
            schemaVersion: 1,
            updatedAt: pastSnapshot,
            deviceID: "other-device",
            source: .iphone
        ))

        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)
        // makeSchedule stamps updatedAt with Date(), i.e. newer than the snapshot.
        vm.crewAccessSchedules = []
        vm.bidproSchedules = [makeSchedule(id: "PP26-local-new")]

        await vm.fetchLegacyDeviceScheduleFallbackIfNeeded(reason: "test")

        XCTAssertEqual(vm.crewAccessSchedules.map(\.label), ["CA26-remote-old"])
    }

    func test_fetchLegacyFallback_noVerifiedIdentity_skips() async throws {
        let deviceService = FakeDeviceScheduleCloudKitService()
        await deviceService.setSnapshot(DeviceScheduleSnapshot(
            ownerGEMSID: "7793942",
            ownerRecordName: "_rec",
            schedules: [makeSchedule(id: "CA26-remote")],
            schemaVersion: 1,
            updatedAt: Date(),
            deviceID: "other",
            source: .iphone
        ))

        let vm = makeViewModel(deviceService: deviceService)
        vm.crewAccessSchedules = []

        await vm.fetchLegacyDeviceScheduleFallbackIfNeeded(reason: "test")

        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
    }

    func test_syncCrewAccessDeviceData_importFetchFailure_preservesLocalAndSkipsSnapshot() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let deviceService = FakeDeviceScheduleCloudKitService()
        let vm = makeViewModel(
            deviceService: deviceService,
            importCloudKitService: FailingCrewAccessImportCloudKitService()
        )
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [makeSchedule(id: "CA26-local")]

        await vm.syncCrewAccessDeviceData(reason: "import fetch failure")

        XCTAssertEqual(vm.crewAccessSchedules.map(\.id), ["CA26-local"])
        let fetchCount = await deviceService.fetchCallCount
        let uploadCount = await deviceService.uploadCallCount
        XCTAssertEqual(fetchCount, 0)
        XCTAssertEqual(uploadCount, 0)
    }

    func test_syncCrewAccessDeviceData_snapshotFetchFailure_preservesLocalAndSkipsUpload() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let deviceService = FakeDeviceScheduleCloudKitService()
        await deviceService.setShouldFailFetch(true)
        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [makeSchedule(id: "CA26-local")]

        await vm.syncCrewAccessDeviceData(reason: "snapshot fetch failure")

        XCTAssertEqual(vm.crewAccessSchedules.map(\.id), ["CA26-local"])
        let fetchCount = await deviceService.fetchCallCount
        let uploadCount = await deviceService.uploadCallCount
        XCTAssertEqual(fetchCount, 1)
        XCTAssertEqual(uploadCount, 0)
    }

    func test_fetchCrewAccessImports_retriesPreviouslySkippedLocalUpload() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let fileName = "2026-06-01_RETRY01.json"
        let payload = makeCrewAccessJSON(
            tripId: "RETRY01",
            tripInformationDate: "01Jun2026",
            startUtc: "2026-06-01T08:00:00Z",
            endUtc: "2026-06-01T10:00:00Z"
        )
        try writeCrewAccessJSON(payload, fileName: fileName)

        let importCloudKitService = CapturingCrewAccessImportCloudKitService()
        let vm = makeViewModel(
            deviceService: FakeDeviceScheduleCloudKitService(),
            importCloudKitService: importCloudKitService
        )
        setVerifiedIdentity(on: vm)

        await vm.fetchCrewAccessImportFilesIfNeeded(reason: "test recovery")

        let uploadedFileNames = await importCloudKitService.uploadedFileNames
        XCTAssertEqual(uploadedFileNames, [fileName])
    }

    func test_syncCrewAccessDeviceData_fetchesCanonicalFilesBeforeReconcile() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let payload = makeCrewAccessJSON(
            tripId: "ORDER01",
            tripInformationDate: "01Jun2026",
            startUtc: "2026-06-01T08:00:00Z",
            endUtc: "2026-06-01T10:00:00Z"
        )
        let importCloudKitService = StatefulCrewAccessImportCloudKitService(records: [
            CrewAccessImportCloudKitRecord(
                fileName: "2026-06-01_ORDER01.json",
                jsonData: try JSONEncoder().encode(payload),
                tripInformationDate: payload.tripInformationDate,
                firstDepartureUTC: payload.items.first?.startUtc,
                updatedAt: Date(),
                deletedAt: nil
            )
        ])
        let deviceService = FakeDeviceScheduleCloudKitService()
        let vm = makeViewModel(
            deviceService: deviceService,
            importCloudKitService: importCloudKitService
        )
        setVerifiedIdentity(on: vm)

        await vm.syncCrewAccessDeviceData(reason: "fetch-before-reconcile regression")

        XCTAssertEqual(
            Set(vm.crewAccessSchedules.flatMap { $0.legs.map(\.pairing) }),
            ["ORDER01"],
            "reconcile must consume the file fetched during this sync"
        )
        let legacySnapshotFetches = await deviceService.fetchCallCount
        XCTAssertEqual(
            legacySnapshotFetches,
            0,
            "a successful file rebuild must not fall through to the legacy snapshot"
        )
    }

    func test_fetchCrewAccessImports_legacyDeletionIntentTombstonesLiveRemoteOnFirstSync() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let legacyDeletionKey = "deleted_crewaccess_trip_keys_v1"
        let deletionIntentsKey = "deleted_crewaccess_trip_intents_v2"
        UserDefaults.standard.removeObject(forKey: deletionIntentsKey)
        UserDefaults.standard.set(["2605:40303"], forKey: legacyDeletionKey)
        defer {
            UserDefaults.standard.removeObject(forKey: legacyDeletionKey)
            UserDefaults.standard.removeObject(forKey: deletionIntentsKey)
        }

        let trip40303 = makeCrewAccessJSON(
            tripId: "40303",
            tripInformationDate: "12Jul2026",
            startUtc: "2026-07-12T21:55:00Z",
            endUtc: "2026-07-14T13:56:00Z"
        )
        let tripA70606 = makeCrewAccessJSON(
            tripId: "A70606",
            tripInformationDate: "15Jul2026",
            startUtc: "2026-07-15T07:13:00Z",
            endUtc: "2026-07-18T19:32:00Z"
        )
        let encoder = JSONEncoder()
        let reimportedAt = Date()
        let importCloudKitService = StatefulCrewAccessImportCloudKitService(records: [
            CrewAccessImportCloudKitRecord(
                fileName: "2026-07-12_40303.json",
                jsonData: try encoder.encode(trip40303),
                tripInformationDate: trip40303.tripInformationDate,
                firstDepartureUTC: trip40303.items.first?.startUtc,
                updatedAt: reimportedAt,
                deletedAt: nil
            ),
            CrewAccessImportCloudKitRecord(
                fileName: "2026-07-15_A70606.json",
                jsonData: try encoder.encode(tripA70606),
                tripInformationDate: tripA70606.tripInformationDate,
                firstDepartureUTC: tripA70606.items.first?.startUtc,
                updatedAt: reimportedAt,
                deletedAt: nil
            )
        ])
        let vm = makeViewModel(
            deviceService: FakeDeviceScheduleCloudKitService(),
            importCloudKitService: importCloudKitService
        )
        setVerifiedIdentity(on: vm)

        let fetched = await vm.fetchCrewAccessImportFilesIfNeeded(reason: "iPad cold sync")
        await vm.reconcileCrewAccessSchedulesWithImportFiles()

        XCTAssertTrue(fetched)
        XCTAssertEqual(
            Set(vm.crewAccessSchedules.flatMap { $0.legs.map(\.pairing) }),
            ["A70606"]
        )
        let tombstonedAfterReimport = await importCloudKitService.tombstonedFileNames
        XCTAssertEqual(tombstonedAfterReimport, ["2026-07-12_40303.json"])
        let storedIntents = UserDefaults.standard.dictionary(forKey: deletionIntentsKey) ?? [:]
        XCTAssertNotNil(storedIntents["2605:40303"])
        XCTAssertNil(UserDefaults.standard.object(forKey: legacyDeletionKey))
    }

    func test_fetchCrewAccessImports_deletionIntentTombstonesLiveRemoteWithoutClockComparison() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let legacyDeletionKey = "deleted_crewaccess_trip_keys_v1"
        let deletionIntentsKey = "deleted_crewaccess_trip_intents_v2"
        UserDefaults.standard.removeObject(forKey: legacyDeletionKey)
        UserDefaults.standard.set(
            ["2605:40303": Date(timeIntervalSinceNow: 60).timeIntervalSince1970],
            forKey: deletionIntentsKey
        )
        defer {
            UserDefaults.standard.removeObject(forKey: legacyDeletionKey)
            UserDefaults.standard.removeObject(forKey: deletionIntentsKey)
        }

        let trip40303 = makeCrewAccessJSON(
            tripId: "40303",
            tripInformationDate: "12Jul2026",
            startUtc: "2026-07-12T21:55:00Z",
            endUtc: "2026-07-14T13:56:00Z"
        )
        let importCloudKitService = StatefulCrewAccessImportCloudKitService(records: [
            CrewAccessImportCloudKitRecord(
                fileName: "2026-07-12_40303.json",
                jsonData: try JSONEncoder().encode(trip40303),
                tripInformationDate: trip40303.tripInformationDate,
                firstDepartureUTC: trip40303.items.first?.startUtc,
                updatedAt: Date(),
                deletedAt: nil
            )
        ])
        let vm = makeViewModel(
            deviceService: FakeDeviceScheduleCloudKitService(),
            importCloudKitService: importCloudKitService
        )
        setVerifiedIdentity(on: vm)

        let fetched = await vm.fetchCrewAccessImportFilesIfNeeded(reason: "newer delete")
        await vm.reconcileCrewAccessSchedulesWithImportFiles()

        XCTAssertTrue(fetched)
        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
        let tombstonedAfterDelete = await importCloudKitService.tombstonedFileNames
        XCTAssertEqual(tombstonedAfterDelete, ["2026-07-12_40303.json"])
    }

    func test_fetchCrewAccessImports_automaticLocalFileDoesNotOverrideRemoteTombstone() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let legacyDeletionKey = "deleted_crewaccess_trip_keys_v1"
        let deletionIntentsKey = "deleted_crewaccess_trip_intents_v2"
        UserDefaults.standard.removeObject(forKey: legacyDeletionKey)
        UserDefaults.standard.set(
            ["2605:40303": Date(timeIntervalSinceNow: -120).timeIntervalSince1970],
            forKey: deletionIntentsKey
        )
        defer {
            UserDefaults.standard.removeObject(forKey: legacyDeletionKey)
            UserDefaults.standard.removeObject(forKey: deletionIntentsKey)
        }

        let fileName = "2026-07-12_40303.json"
        let trip40303 = makeCrewAccessJSON(
            tripId: "40303",
            tripInformationDate: "12Jul2026",
            startUtc: "2026-07-12T21:55:00Z",
            endUtc: "2026-07-14T13:56:00Z"
        )
        try writeCrewAccessJSON(trip40303, fileName: fileName)
        let encodedTrip = try JSONEncoder().encode(trip40303)
        let importCloudKitService = StatefulCrewAccessImportCloudKitService(records: [
            CrewAccessImportCloudKitRecord(
                fileName: fileName,
                jsonData: encodedTrip,
                tripInformationDate: trip40303.tripInformationDate,
                firstDepartureUTC: trip40303.items.first?.startUtc,
                updatedAt: Date(timeIntervalSinceNow: -120),
                deletedAt: Date(timeIntervalSinceNow: -120)
            )
        ])
        let vm = makeViewModel(
            deviceService: FakeDeviceScheduleCloudKitService(),
            importCloudKitService: importCloudKitService
        )
        setVerifiedIdentity(on: vm)

        let fetched = await vm.fetchCrewAccessImportFilesIfNeeded(reason: "local reimport recovery")
        await vm.reconcileCrewAccessSchedulesWithImportFiles()

        XCTAssertTrue(fetched)
        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
        let uploadedAfterRecovery = await importCloudKitService.uploadedFileNames
        XCTAssertTrue(uploadedAfterRecovery.isEmpty)
        let storedIntents = UserDefaults.standard.dictionary(forKey: deletionIntentsKey) ?? [:]
        XCTAssertNotNil(storedIntents["2605:40303"])
    }

    // MARK: - LogTen backlog survival

    func test_fetchLegacyFallback_logTenBacklogSurvivesRemoteReplacement() async throws {
        let deviceService = FakeDeviceScheduleCloudKitService()
        let futureSnapshot = Date(timeIntervalSinceNow: 60)
        let fetchKey = "device_schedule_last_fetch_at_v1"
        UserDefaults.standard.removeObject(forKey: fetchKey)
        defer { UserDefaults.standard.removeObject(forKey: fetchKey) }
        await deviceService.setSnapshot(DeviceScheduleSnapshot(
            ownerGEMSID: "7793942",
            ownerRecordName: "_rec",
            schedules: [makeSchedule(id: "CA26-99")],
            schemaVersion: 1,
            updatedAt: futureSnapshot,
            deviceID: "other-device",
            source: .iphone
        ))

        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = []

        await vm.fetchLegacyDeviceScheduleFallbackIfNeeded(reason: "test")

        // Remote schedule applied to the empty Timeline
        XCTAssertEqual(vm.crewAccessSchedules[0].label, "CA26-99")
        // LogTen export must not crash after replacement
        _ = vm.exportCrewAccessFlightsLogTenCSV()
    }

    /// reconcile → prune wipes the LogTen reference times when the Timeline rebuilds to empty.
    /// A failed fallback fetch rolls the Timeline back, and the reference times must roll back
    /// with it — otherwise a plain network error silently destroys the export backlog.
    func test_syncCrewAccessDeviceData_snapshotFetchFailure_restoresLogTenReferenceTimes() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let referenceKey = "crewaccess_leg_import_reference_times_v1"
        UserDefaults.standard.removeObject(forKey: referenceKey)
        defer { UserDefaults.standard.removeObject(forKey: referenceKey) }

        let deviceService = FakeDeviceScheduleCloudKitService()
        await deviceService.setShouldFailFetch(true)
        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [makeSchedule(id: "CA26-local")]
        // Backfill derives reference times from the current schedules and persists them.
        vm.backfillCrewAccessLegImportReferenceTimesIfNeeded()
        let referenceTimesBefore = vm.crewAccessLegImportReferenceTimes
        XCTAssertFalse(referenceTimesBefore.isEmpty, "precondition: backlog reference times exist")

        await vm.syncCrewAccessDeviceData(reason: "snapshot fetch failure")

        XCTAssertEqual(vm.crewAccessSchedules.map(\.id), ["CA26-local"])
        XCTAssertEqual(
            vm.crewAccessLegImportReferenceTimes,
            referenceTimesBefore,
            "LogTen reference times must be restored alongside the rolled-back Timeline"
        )
        let persisted = UserDefaults.standard.dictionary(forKey: referenceKey) as? [String: Double]
        XCTAssertEqual(persisted?.count, referenceTimesBefore.count, "restore must also persist")
    }

    /// The success path is the easier one to get wrong: the fallback preserves whatever
    /// reference-time map it finds on entry, so if reconcile's prune is not undone *before*
    /// the fallback runs, a successful fetch quietly persists the emptied map.
    func test_syncCrewAccessDeviceData_snapshotFetchSuccess_restoresLogTenReferenceTimes() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let referenceKey = "crewaccess_leg_import_reference_times_v1"
        let fetchKey = "device_schedule_last_fetch_at_v1"
        UserDefaults.standard.removeObject(forKey: referenceKey)
        UserDefaults.standard.removeObject(forKey: fetchKey)
        defer {
            UserDefaults.standard.removeObject(forKey: referenceKey)
            UserDefaults.standard.removeObject(forKey: fetchKey)
        }

        let deviceService = FakeDeviceScheduleCloudKitService()
        await deviceService.setSnapshot(DeviceScheduleSnapshot(
            ownerGEMSID: "7793942",
            ownerRecordName: "_rec",
            schedules: [makeSchedule(id: "CA26-remote")],
            schemaVersion: 1,
            updatedAt: Date(),
            deviceID: "other-device",
            source: .iphone
        ))

        let vm = makeViewModel(deviceService: deviceService)
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [makeSchedule(id: "CA26-local")]
        vm.backfillCrewAccessLegImportReferenceTimesIfNeeded()
        let referenceTimesBefore = vm.crewAccessLegImportReferenceTimes
        XCTAssertFalse(referenceTimesBefore.isEmpty, "precondition: backlog reference times exist")

        await vm.syncCrewAccessDeviceData(reason: "snapshot fetch success")

        XCTAssertEqual(
            vm.crewAccessSchedules.map(\.label),
            ["CA26-remote"],
            "precondition: the fallback actually applied the snapshot"
        )
        XCTAssertEqual(
            vm.crewAccessLegImportReferenceTimes,
            referenceTimesBefore,
            "LogTen reference times must survive a successful fallback, not just a failed one"
        )
        let persisted = UserDefaults.standard.dictionary(forKey: referenceKey) as? [String: Double]
        XCTAssertEqual(persisted?.count, referenceTimesBefore.count, "restore must also persist")
    }

    // MARK: - CrewAccess deletion

    func test_deleteImportedCrewAccessTrip_removesJSONSoReconciliationDoesNotResurrect() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let deviceService = FakeDeviceScheduleCloudKitService()
        let syncStateDefaults = try XCTUnwrap(UserDefaults(
            suiteName: "AppViewModelDeviceSyncTests.Import.\(UUID().uuidString)"
        ))
        let vm = AppViewModel(
            syncService: NoopSyncService(),
            authService: NoopAuthService(),
            cacheService: InMemoryCacheService(),
            notificationService: NoopNotificationService(),
            crewAccessImportService: CrewAccessPDFImportService(),
            friendScheduleCloudKitService: NoopFriendCloudKitService(),
            gemsVerificationCloudKitService: NoopGEMSVerificationService(),
            deviceScheduleCloudKitService: deviceService,
            crewAccessImportCloudKitService: NoopCrewAccessImportCloudKitService(),
            keychainService: EmptyKeychainService(),
            syncStateDefaults: syncStateDefaults
        )
        vm.verifiedIdentity = VerifiedIdentityProfile(
            cloudKitRecordName: "_test_record",
            name: "Test Pilot",
            gemsID: "5550001",
            domicile: "ANC",
            equipment: "747",
            seat: "CA",
            dateOfHire: "2000-01-01",
            isAdminEligible: false,
            adminPolicyFingerprint: nil,
            verifiedAt: Date()
        )

        let sampleURL = repositoryRootURL()
            .appendingPathComponent("web")
            .appendingPathComponent("sample")
            .appendingPathComponent("TripDataHub_App_Review_Sample_A00001.pdf")
        let data = try Data(contentsOf: sampleURL)

        let importAccepted = await vm.importCrewAccessPDFData(data, sourceFileName: sampleURL.lastPathComponent)
        XCTAssertTrue(importAccepted)
        XCTAssertEqual(vm.pendingImport?.tripId, "A00001")
        await vm.confirmPendingImport()

        XCTAssertNil(vm.pendingImport)
        XCTAssertEqual(Set(vm.crewAccessSchedules.flatMap { $0.legs.map(\.pairing) }), ["A00001"])
        XCTAssertFalse(crewAccessImportJSONFiles().isEmpty)

        await vm.deleteCrewAccessTrips(ids: Set(vm.crewAccessSchedules.map(\.id)))

        XCTAssertTrue(crewAccessImportJSONFiles().isEmpty)

        await vm.applyCrewAccessRetentionPolicy()

        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
        XCTAssertTrue(vm.schedules.allSatisfy { schedule in
            !schedule.legs.contains { $0.pairing == "A00001" }
        })
    }

    func test_deleteImportedCrewAccessTrip_removesLegacyNamedJSONByPayloadTripID() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let deviceService = FakeDeviceScheduleCloudKitService()
        let vm = AppViewModel(
            syncService: NoopSyncService(),
            authService: NoopAuthService(),
            cacheService: InMemoryCacheService(),
            notificationService: NoopNotificationService(),
            crewAccessImportService: CrewAccessPDFImportService(),
            friendScheduleCloudKitService: NoopFriendCloudKitService(),
            gemsVerificationCloudKitService: NoopGEMSVerificationService(),
            deviceScheduleCloudKitService: deviceService,
            crewAccessImportCloudKitService: NoopCrewAccessImportCloudKitService(),
            keychainService: EmptyKeychainService()
        )
        setVerifiedIdentity(on: vm)

        let payload = makeCrewAccessJSON(
            tripId: "B00001",
            tripInformationDate: "01Jun2026",
            startUtc: "2026-06-01T08:00:00Z",
            endUtc: "2026-06-01T10:00:00Z"
        )
        try writeCrewAccessJSON(payload, fileName: "legacy-import-\(UUID().uuidString).json")
        vm.crewAccessSchedules = [
            makeSchedule(
                id: "CA26-06-B00001",
                pairing: "B00001",
                depUTC: "2026-06-01T08:00:00Z",
                arrUTC: "2026-06-01T10:00:00Z"
            )
        ]

        await vm.deleteCrewAccessTrips(ids: Set(vm.crewAccessSchedules.map(\.id)))

        XCTAssertFalse(crewAccessImportJSONFilesContainTripID("B00001"))

        await vm.applyCrewAccessRetentionPolicy()

        XCTAssertFalse(vm.crewAccessSchedules.contains { schedule in
            schedule.legs.contains { $0.pairing == "B00001" }
        })
    }

    func test_confirmImport_preserves40303AndA70606WhenOnlyBaseLocalDatesOverlap() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let existingJSON = makeCrewAccessJSON(
            tripId: "40303",
            tripInformationDate: "12Jul2026",
            startUtc: "2026-07-12T21:55:00Z",
            endUtc: "2026-07-14T13:56:00Z"
        )
        let incomingJSON = makeCrewAccessJSON(
            tripId: "A70606",
            tripInformationDate: "15Jul2026",
            startUtc: "2026-07-15T07:13:00Z",
            endUtc: "2026-07-18T19:32:00Z",
            itemCount: 2
        )
        try writeCrewAccessJSON(existingJSON, fileName: "2026-07-12_40303.json")

        let incomingSchedule = makeSchedule(
            id: "CA26-05-A70606",
            pairing: "A70606",
            depUTC: "2026-07-15T07:13:00Z",
            arrUTC: "2026-07-18T19:32:00Z",
            legCount: 2
        )
        let vm = makeImportViewModel(
            schedule: incomingSchedule,
            json: incomingJSON,
            sourceFileName: "Trip_Id_A70606.pdf"
        )
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [
            makeSchedule(
                id: "CA26-05-40303",
                pairing: "40303",
                depUTC: "2026-07-12T21:55:00Z",
                arrUTC: "2026-07-14T13:56:00Z"
            )
        ]

        let importAccepted = await vm.importCrewAccessPDFData(
            Data([0x25, 0x50, 0x44, 0x46]),
            sourceFileName: "Trip_Id_A70606.pdf"
        )
        XCTAssertTrue(importAccepted)
        XCTAssertFalse(vm.pendingImportReplacementCandidates.contains { candidate in
            candidate.tripId == "40303" && candidate.reason == .timeOverlap
        })

        await vm.confirmPendingImport()

        XCTAssertEqual(
            Set(vm.crewAccessSchedules.flatMap { $0.legs.map(\.pairing) }),
            ["40303", "A70606"]
        )
        XCTAssertTrue(crewAccessImportJSONFilesContainTripID("40303"))
        XCTAssertTrue(crewAccessImportJSONFilesContainTripID("A70606"))
    }

    func test_pendingImport_preservesMorningArrivalAndNoonDepartureOnSameLocalDay() async throws {
        let sourceFileName = "NOON02-\(UUID().uuidString).pdf"
        let pdfData = Data("%PDF-NOON02-\(UUID().uuidString)".utf8)
        let incomingJSON = makeCrewAccessJSON(
            tripId: "NOON02",
            tripInformationDate: "20Jul2026",
            // 12:00 in Anchorage (AKDT). Report begins at 10:30 local.
            startUtc: "2026-07-20T20:00:00Z",
            endUtc: "2026-07-20T22:00:00Z",
            itemCount: 2
        )
        let incomingSchedule = makeSchedule(
            id: "CA26-05-NOON02",
            pairing: "NOON02",
            depUTC: "2026-07-20T20:00:00Z",
            arrUTC: "2026-07-20T22:00:00Z",
            legCount: 2
        )
        let vm = makeImportViewModel(
            schedule: incomingSchedule,
            json: incomingJSON,
            sourceFileName: sourceFileName
        )
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [
            makeSchedule(
                id: "CA26-05-MORN01",
                pairing: "MORN01",
                depUTC: "2026-07-20T12:00:00Z",
                // 10:00 in Anchorage; post-flight duty ends at 10:30 local.
                arrUTC: "2026-07-20T18:00:00Z"
            )
        ]

        let importAccepted = await vm.importCrewAccessPDFData(
            pdfData,
            sourceFileName: sourceFileName
        )

        XCTAssertTrue(importAccepted)
        XCTAssertFalse(vm.pendingImportReplacementCandidates.contains { candidate in
            candidate.tripId == "MORN01" && candidate.reason == .timeOverlap
        })
        await vm.discardPendingImport()
    }

    func test_pendingImport_detectsOverlapWhenOperationalDutyBuffersIntersect() async throws {
        let sourceFileName = "NEXT02-\(UUID().uuidString).pdf"
        let pdfData = Data("%PDF-NEXT02-\(UUID().uuidString)".utf8)
        let incomingJSON = makeCrewAccessJSON(
            tripId: "NEXT02",
            tripInformationDate: "20Jul2026",
            // Flight times do not overlap, but the 17:30Z report is before the
            // existing trip's 18:30Z post-flight release.
            startUtc: "2026-07-20T19:00:00Z",
            endUtc: "2026-07-20T21:00:00Z",
            itemCount: 2
        )
        let incomingSchedule = makeSchedule(
            id: "CA26-05-NEXT02",
            pairing: "NEXT02",
            depUTC: "2026-07-20T19:00:00Z",
            arrUTC: "2026-07-20T21:00:00Z",
            legCount: 2
        )
        let vm = makeImportViewModel(
            schedule: incomingSchedule,
            json: incomingJSON,
            sourceFileName: sourceFileName
        )
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [
            makeSchedule(
                id: "CA26-05-FIRST01",
                pairing: "FIRST01",
                depUTC: "2026-07-20T12:00:00Z",
                arrUTC: "2026-07-20T18:00:00Z"
            )
        ]

        let importAccepted = await vm.importCrewAccessPDFData(
            pdfData,
            sourceFileName: sourceFileName
        )

        XCTAssertTrue(importAccepted)
        XCTAssertTrue(vm.pendingImportReplacementCandidates.contains { candidate in
            candidate.tripId == "FIRST01" && candidate.reason == .timeOverlap
        })
        await vm.discardPendingImport()
    }

    func test_pendingImport_usesBaseLocalDayFallbackWhenIncomingUTCMissing() async throws {
        let sourceFileName = "NO-UTC-\(UUID().uuidString).pdf"
        let pdfData = Data("%PDF-NO-UTC-\(UUID().uuidString)".utf8)
        let incomingJSON = makeCrewAccessJSON(
            tripId: "NO-UTC",
            tripInformationDate: "20Jul2026",
            startUtc: "",
            endUtc: "",
            itemCount: 2
        )
        let incomingSchedule = makeSchedule(
            id: "CA26-05-NO-UTC",
            pairing: "NO-UTC",
            depUTC: "",
            arrUTC: "",
            legCount: 2
        )
        let vm = makeImportViewModel(
            schedule: incomingSchedule,
            json: incomingJSON,
            sourceFileName: sourceFileName
        )
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [
            makeSchedule(
                id: "CA26-05-EXISTING",
                pairing: "EXISTING",
                depUTC: "2026-07-20T12:00:00Z",
                arrUTC: "2026-07-20T18:00:00Z"
            )
        ]

        let importAccepted = await vm.importCrewAccessPDFData(
            pdfData,
            sourceFileName: sourceFileName
        )

        XCTAssertTrue(importAccepted)
        XCTAssertTrue(vm.pendingImportReplacementCandidates.contains { candidate in
            candidate.tripId == "EXISTING" && candidate.reason == .timeOverlap
        })
        await vm.discardPendingImport()
    }

    func test_confirmImport_removesCommittedJSONBackup() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let existingJSON = makeCrewAccessJSON(
            tripId: "BACKUP1",
            tripInformationDate: "20Jul2026",
            startUtc: "2026-07-20T12:00:00Z",
            endUtc: "2026-07-20T18:00:00Z"
        )
        let incomingJSON = makeCrewAccessJSON(
            tripId: "BACKUP1",
            tripInformationDate: "20Jul2026",
            startUtc: "2026-07-20T13:00:00Z",
            endUtc: "2026-07-20T19:00:00Z",
            itemCount: 2
        )
        try writeCrewAccessJSON(existingJSON, fileName: "2026-07-20_BACKUP1.json")

        let incomingSchedule = makeSchedule(
            id: "CA26-05-BACKUP1",
            pairing: "BACKUP1",
            depUTC: "2026-07-20T13:00:00Z",
            arrUTC: "2026-07-20T19:00:00Z",
            legCount: 2
        )
        let vm = makeImportViewModel(
            schedule: incomingSchedule,
            json: incomingJSON,
            sourceFileName: "BACKUP1.pdf"
        )
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [
            makeSchedule(
                id: "CA26-05-BACKUP1",
                pairing: "BACKUP1",
                depUTC: "2026-07-20T12:00:00Z",
                arrUTC: "2026-07-20T18:00:00Z"
            )
        ]

        let importAccepted = await vm.importCrewAccessPDFData(
            Data([0x25, 0x50, 0x44, 0x46]),
            sourceFileName: "BACKUP1.pdf"
        )
        XCTAssertTrue(importAccepted)
        await vm.confirmPendingImport()

        let allFiles = try FileManager.default.contentsOfDirectory(
            at: crewAccessImportDirectory(),
            includingPropertiesForKeys: nil,
            options: []
        )
        XCTAssertFalse(allFiles.contains { $0.lastPathComponent.contains(".bak-") })
    }

    func test_confirmImport_replacesSameTripIDWithinBidPeriodButPreservesDifferentBidPeriod() async throws {
        try removeCrewAccessImportDirectory()
        defer { try? removeCrewAccessImportDirectory() }

        let previousBPJSON = makeCrewAccessJSON(
            tripId: "B00001",
            tripInformationDate: "01Dec2025",
            startUtc: "2025-12-01T08:00:00Z",
            endUtc: "2025-12-01T10:00:00Z"
        )
        let existingSameBPJSON = makeCrewAccessJSON(
            tripId: "B00001",
            tripInformationDate: "01Jun2026",
            startUtc: "2026-06-01T08:00:00Z",
            endUtc: "2026-06-01T10:00:00Z"
        )
        let incomingJSON = makeCrewAccessJSON(
            tripId: "B00001",
            tripInformationDate: "02Jun2026",
            startUtc: "2026-06-02T08:00:00Z",
            endUtc: "2026-06-02T10:00:00Z",
            itemCount: 2
        )
        try writeCrewAccessJSON(previousBPJSON, fileName: "2025-12-01_B00001.json")
        try writeCrewAccessJSON(existingSameBPJSON, fileName: "2026-06-01_B00001.json")

        let incomingSchedule = makeSchedule(
            id: "CA26-06-B00001",
            pairing: "B00001",
            depUTC: "2026-06-02T08:00:00Z",
            arrUTC: "2026-06-02T10:00:00Z",
            legCount: 2
        )
        let importService = FixedImportService(draft: CrewAccessImportDraft(
            sourceFileName: "B00001.pdf",
            tripId: "B00001",
            tripDate: "02Jun2026",
            parsedSchedule: incomingSchedule,
            jsonPayload: incomingJSON,
            warnings: [],
            errors: [],
            rawExtractStats: RawExtractStats(pageCount: 1, characterCount: 1, lineCount: 1)
        ))
        let syncStateDefaults = try XCTUnwrap(UserDefaults(
            suiteName: "AppViewModelDeviceSyncTests.Import.\(UUID().uuidString)"
        ))
        let vm = AppViewModel(
            syncService: NoopSyncService(),
            authService: NoopAuthService(),
            cacheService: InMemoryCacheService(),
            notificationService: NoopNotificationService(),
            crewAccessImportService: importService,
            friendScheduleCloudKitService: NoopFriendCloudKitService(),
            gemsVerificationCloudKitService: NoopGEMSVerificationService(),
            deviceScheduleCloudKitService: FakeDeviceScheduleCloudKitService(),
            crewAccessImportCloudKitService: NoopCrewAccessImportCloudKitService(),
            keychainService: EmptyKeychainService(),
            syncStateDefaults: syncStateDefaults
        )
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [
            makeSchedule(
                id: "CA25-12-B00001",
                pairing: "B00001",
                depUTC: "2025-12-01T08:00:00Z",
                arrUTC: "2025-12-01T10:00:00Z"
            ),
            makeSchedule(
                id: "CA26-06-B00001",
                pairing: "B00001",
                depUTC: "2026-06-01T08:00:00Z",
                arrUTC: "2026-06-01T10:00:00Z"
            )
        ]

        let importAccepted = await vm.importCrewAccessPDFData(Data([0x25, 0x50, 0x44, 0x46]), sourceFileName: "B00001.pdf")
        XCTAssertTrue(importAccepted)
        await vm.confirmPendingImport()

        let starts = Set(vm.crewAccessSchedules.flatMap { $0.legs.compactMap(\.depUTC) })
        XCTAssertEqual(starts, ["2025-12-01T08:00:00Z", "2026-06-02T08:00:00Z"])
        XCTAssertTrue(crewAccessImportJSONFilesContainTripID("B00001", tripInformationDate: "01Dec2025"))
        XCTAssertTrue(crewAccessImportJSONFilesContainTripID("B00001", tripInformationDate: "02Jun2026"))
        XCTAssertFalse(crewAccessImportJSONFilesContainTripID("B00001", tripInformationDate: "01Jun2026"))
    }

    func test_T5_samePDFAcrossDirectAndQueuedDeliveryProducesOnePreview() async throws {
        let schedule = makeSchedule(
            id: "CA26-06-T50001",
            pairing: "T50001",
            depUTC: "2026-06-02T08:00:00Z",
            arrUTC: "2026-06-02T10:00:00Z",
            legCount: 2
        )
        let json = makeCrewAccessJSON(
            tripId: "T50001",
            tripInformationDate: "02Jun2026",
            startUtc: "2026-06-02T08:00:00Z",
            endUtc: "2026-06-02T10:00:00Z",
            itemCount: 2
        )
        let suite = "AppViewModelDeviceSyncTests.T5.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let coordinator = ExternalOpenImportCoordinator(dedupTTL: 30)
        let ledger = ImportFingerprintLedger(defaults: defaults)
        let vm = makeImportViewModel(
            schedule: schedule,
            json: json,
            sourceFileName: "T50001.pdf",
            syncStateDefaults: defaults,
            externalOpenCoordinator: coordinator,
            importFingerprintLedger: ledger
        )

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("T5DuplicateDelivery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = Data("%PDF-1.7 synthetic duplicate".utf8)
        let secondURL = directory.appendingPathComponent("inbox-copy.pdf")
        try data.write(to: secondURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 2_000)],
            ofItemAtPath: secondURL.path
        )

        let accepted = await vm.importCrewAccessPDFData(data, sourceFileName: "browser-download.pdf")
        XCTAssertTrue(accepted)
        let previewID = try XCTUnwrap(vm.pendingImport?.id)

        // External-open and App Group handoffs both enter this queued sink. The direct browser
        // delivery above and this queued delivery must therefore consult the same content ledger.
        vm.queueExternalOpenURL(secondURL)
        for _ in 0..<500 {
            await Task.yield()
        }

        XCTAssertEqual(vm.pendingImport?.id, previewID)
        XCTAssertFalse(vm.hasQueuedImport, "a content duplicate is consumed, not parked")

        await vm.discardPendingImport()
        for _ in 0..<200 { await Task.yield() }
        XCTAssertNil(vm.pendingImport, "the duplicate must not reopen after the first preview closes")
    }

    func test_T26_distinctImportImmediatelyAfterConfirmedImportProducesOneNewPreview() async throws {
        let dataA = Data("%PDF synthetic sequential A".utf8)
        let dataB = Data("%PDF synthetic sequential B".utf8)
        let context = try makeSequentialImportContext([
            dataA: makeSequentialDraft(
                tripID: "A26001",
                tripInformationDate: "02Jun2026",
                startUTC: "2026-06-02T08:00:00Z",
                endUTC: "2026-06-02T10:00:00Z"
            ),
            dataB: makeSequentialDraft(
                tripID: "B26001",
                tripInformationDate: "06Jun2026",
                startUTC: "2026-06-06T08:00:00Z",
                endUTC: "2026-06-06T10:00:00Z"
            )
        ])
        defer { cleanupSequentialImportContext(context) }

        let acceptedA = await context.viewModel.importCrewAccessPDFData(dataA, sourceFileName: "A.pdf")
        XCTAssertTrue(acceptedA)
        let previewA = try XCTUnwrap(context.viewModel.pendingImport?.id)
        let confirmedA = await context.viewModel.confirmPendingImport(expectedReplacementIDs: [])
        XCTAssertTrue(confirmedA)
        XCTAssertNil(context.viewModel.pendingImport)
        XCTAssertEqual(context.ledger.suppressionState(for: fingerprint(dataA)), .consumed)

        let acceptedB = await context.viewModel.importCrewAccessPDFData(dataB, sourceFileName: "B.pdf")
        XCTAssertTrue(acceptedB)
        let previewB = try XCTUnwrap(context.viewModel.pendingImport?.id)
        XCTAssertNotEqual(previewB, previewA)
        XCTAssertEqual(context.viewModel.pendingImport?.tripId, "B26001")
        XCTAssertEqual(context.ledger.suppressionState(for: fingerprint(dataB)), .active)

        let duplicateB = await context.viewModel.importCrewAccessPDFData(dataB, sourceFileName: "B-copy.pdf")
        XCTAssertFalse(duplicateB)
        XCTAssertEqual(context.viewModel.pendingImport?.id, previewB)
        await context.viewModel.discardPendingImport()
    }

    func test_T27_threeDistinctImportsTransitionPreviewAndLedgerExactlyOnceInOneSession() async throws {
        let inputs: [(data: Data, fileName: String, tripID: String, date: String, start: String, end: String)] = [
            (Data("%PDF synthetic sequential A".utf8), "A.pdf", "A27001", "02Jun2026", "2026-06-02T08:00:00Z", "2026-06-02T10:00:00Z"),
            (Data("%PDF synthetic sequential B".utf8), "B.pdf", "B27001", "06Jun2026", "2026-06-06T08:00:00Z", "2026-06-06T10:00:00Z"),
            (Data("%PDF synthetic sequential C".utf8), "C.pdf", "C27001", "10Jun2026", "2026-06-10T08:00:00Z", "2026-06-10T10:00:00Z")
        ]
        let drafts = Dictionary(uniqueKeysWithValues: inputs.map { input in
            (
                input.data,
                makeSequentialDraft(
                    tripID: input.tripID,
                    tripInformationDate: input.date,
                    startUTC: input.start,
                    endUTC: input.end
                )
            )
        })
        let context = try makeSequentialImportContext(drafts)
        defer { cleanupSequentialImportContext(context) }
        var previewIDs: Set<UUID> = []

        for input in inputs {
            let accepted = await context.viewModel.importCrewAccessPDFData(
                input.data,
                sourceFileName: input.fileName
            )
            XCTAssertTrue(accepted)
            let previewID = try XCTUnwrap(context.viewModel.pendingImport?.id)
            XCTAssertTrue(previewIDs.insert(previewID).inserted)
            XCTAssertEqual(context.viewModel.pendingImport?.tripId, input.tripID)
            XCTAssertEqual(context.ledger.suppressionState(for: fingerprint(input.data)), .active)

            let duplicate = await context.viewModel.importCrewAccessPDFData(
                input.data,
                sourceFileName: "duplicate-\(input.fileName)"
            )
            XCTAssertFalse(duplicate)
            XCTAssertEqual(context.viewModel.pendingImport?.id, previewID)

            await waitForImportTransactionIdle(context.viewModel)
            let confirmed = await context.viewModel.confirmPendingImport(expectedReplacementIDs: [])
            XCTAssertTrue(confirmed)
            XCTAssertNil(context.viewModel.pendingImport)
            XCTAssertEqual(context.ledger.suppressionState(for: fingerprint(input.data)), .consumed)
        }

        XCTAssertEqual(previewIDs.count, 3)
        XCTAssertEqual(
            Set(context.viewModel.crewAccessSchedules.flatMap { $0.legs.map(\.pairing) }),
            Set(inputs.map(\.tripID))
        )
    }

    func test_incompleteTripLegCountValidationRejectsZeroAndOneAndAcceptsTwoOrMore() async {
        XCTAssertFalse(CrewAccessTripLegCountValidator.isValid(legCount: 0))
        XCTAssertFalse(CrewAccessTripLegCountValidator.isValid(legCount: 1))
        XCTAssertTrue(CrewAccessTripLegCountValidator.isValid(legCount: 2))
        XCTAssertTrue(CrewAccessTripLegCountValidator.isValid(legCount: 4))

        for (legCount, expectedResult) in [
            (0, CrewAccessPDFImportResult.incompleteTrip),
            (1, .incompleteTrip),
            (2, .previewReady),
            (4, .previewReady)
        ] {
            let service = SequencedDraftImportService(drafts: [makeImportDraft(legCount: legCount)])
            let vm = makeViewModel(importService: service)
            let result = await vm.importCrewAccessPDFDataWithResult(
                Data("%PDF leg-count-\(legCount)".utf8),
                sourceFileName: "leg-count-\(legCount).pdf"
            )

            XCTAssertEqual(result, expectedResult)
            XCTAssertEqual(vm.pendingImport != nil, expectedResult == .previewReady)
        }
    }

    func test_incompleteTripDoesNotCreateImportPreview() async {
        for legCount in [0, 1] {
            let service = SequencedDraftImportService(drafts: [makeImportDraft(legCount: legCount)])
            let vm = makeViewModel(importService: service)
            let result = await vm.importCrewAccessPDFDataWithResult(
                Data("%PDF incomplete-\(legCount)".utf8),
                sourceFileName: "incomplete-\(legCount).pdf"
            )

            XCTAssertEqual(result, .incompleteTrip)
            XCTAssertNil(vm.pendingImport)
            XCTAssertFalse(vm.isCrewAccessImportInProgress)
            XCTAssertFalse(
                ImportPreviewPresentationPolicy.browserPreviewIsPresented(
                    pendingImportID: vm.pendingImport?.id,
                    presentsImportPreview: true
                )
            )
        }
    }

    func test_successfulRetryCreatesOnePreviewAndCannotStartDuplicateRetry() async {
        let data = Data("%PDF retry-same-trip".utf8)
        let service = SequencedDraftImportService(drafts: [
            makeImportDraft(legCount: 1),
            makeImportDraft(legCount: 2)
        ])
        let appViewModel = makeViewModel(importService: service)
        let browserViewModel = BrowserViewModel()
        browserViewModel.appViewModel = appViewModel

        let firstResult = await importResult(
            browserViewModel: browserViewModel,
            data: data,
            sourceFileName: "trip.pdf"
        )
        XCTAssertEqual(firstResult, .incompleteTrip)
        XCTAssertNotNil(browserViewModel.incompleteImportFailure)
        XCTAssertTrue(browserViewModel.isImportingCrewAccessTrip)
        XCTAssertNil(appViewModel.pendingImport)

        let retryCompleted = expectation(description: "Retry import completion clears browser processing flags")
        var retryResult: CrewAccessPDFImportResult?
        browserViewModel.requestAutoPrintRetry = {
            browserViewModel.handlePDFData(
                data,
                sourceFileName: "trip-retry.pdf",
                completion: {
                    retryResult = $0
                    retryCompleted.fulfill()
                }
            )
            return true
        }

        XCTAssertTrue(browserViewModel.tryAgainIncompleteImport())
        XCTAssertTrue(browserViewModel.isImportingCrewAccessTrip)
        XCTAssertFalse(
            browserViewModel.tryAgainIncompleteImport(),
            "the same failure decision cannot start a second concurrent retry"
        )

        await fulfillment(of: [retryCompleted], timeout: 2)

        XCTAssertEqual(retryResult, .previewReady)
        XCTAssertEqual(service.callCount, 2)
        XCTAssertEqual(appViewModel.pendingImport?.parsedSchedule?.legs.count, 2)
        XCTAssertTrue(
            ImportPreviewPresentationPolicy.browserPreviewIsPresented(
                pendingImportID: appViewModel.pendingImport?.id,
                presentsImportPreview: true
            )
        )
        XCTAssertFalse(browserViewModel.isPDFImportInProgress)
        XCTAssertFalse(browserViewModel.isAutoPrintRetryInProgress)
    }

    func test_TDHExportInboxAndBrowserShareOneActiveFingerprintIdentity() async throws {
        let suite = "AppViewModelDeviceSyncTests.InboxLedger.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let ledger = ImportFingerprintLedger(defaults: defaults)
        let data = Data("%PDF shared-browser-inbox".utf8)
        let service = FixedImportService(draft: makeImportDraft(legCount: 2))
        let vm = makeViewModel(importService: service, importFingerprintLedger: ledger)

        let browserResult = await vm.importCrewAccessPDFDataWithResult(
            data,
            sourceFileName: "synthetic.pdf",
            source: .crewAccessPDF
        )
        let inboxResult = await vm.importCrewAccessPDFDataWithResult(
            data,
            sourceFileName: nil,
            source: .tdhExportInbox
        )

        XCTAssertEqual(browserResult, .previewReady)
        XCTAssertEqual(inboxResult, .suppressed(.active))
        XCTAssertEqual(vm.pendingImport?.source, .crewAccessPDF)
        XCTAssertEqual(service.draft.parsedSchedule?.legs.count, 2)
    }

    func test_TDHExportInboxReturnsPreviewBusyForDistinctPendingPayload() async throws {
        let service = SequencedDraftImportService(drafts: [
            makeImportDraft(legCount: 2),
            makeImportDraft(legCount: 2)
        ])
        let vm = makeViewModel(importService: service)

        let firstResult = await vm.importCrewAccessPDFDataWithResult(
            Data("%PDF inbox-first".utf8),
            sourceFileName: nil,
            source: .tdhExportInbox
        )
        let secondResult = await vm.importCrewAccessPDFDataWithResult(
            Data("%PDF inbox-second".utf8),
            sourceFileName: nil,
            source: .tdhExportInbox
        )

        XCTAssertEqual(firstResult, .previewReady)
        XCTAssertEqual(secondResult, .previewBusy)
        XCTAssertEqual(vm.pendingImport?.source, .tdhExportInbox)
        XCTAssertEqual(service.callCount, 1)
    }

    func test_TDHExportInboxPreviewRequiresBoundCloudKitContextAndDismissDoesNotPersistCanonicalState() async throws {
        let suite = "AppViewModelDeviceSyncTests.InboxPreview.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let ledger = ImportFingerprintLedger(defaults: defaults)
        let payload = Data("%PDF inbox-preview-only".utf8)
        let service = FixedImportService(draft: makeImportDraft(legCount: 2))
        let vm = makeViewModel(importService: service, importFingerprintLedger: ledger)

        let result = await vm.importCrewAccessPDFDataWithResult(
            payload,
            sourceFileName: nil,
            source: .tdhExportInbox
        )
        XCTAssertEqual(result, .previewReady)
        XCTAssertFalse(ImportPreviewActionPolicy.isPreviewOnly(.tdhExportInbox))
        XCTAssertTrue(
            ImportPreviewActionPolicy.canPresentReplacementConfirmation(
                source: .tdhExportInbox,
                replacementCount: 1
            )
        )

        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: [])
        XCTAssertFalse(confirmed)
        XCTAssertNotNil(vm.pendingImport)
        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)

        await vm.discardPendingImport()
        XCTAssertNil(vm.pendingImport)
        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
        XCTAssertEqual(ledger.suppressionState(for: fingerprint(payload)), .dismissed)
    }

    func test_TDHExportInboxPreviewDismissalDoesNotRequestAnotherRefresh() async {
        let counter = TDHExportInboxRefreshCounter()
        let inboxService = TDHExportInboxCloudKitService(
            isFeatureEnabled: { true },
            now: { Date(timeIntervalSince1970: 0) },
            minimumScanInterval: 60,
            readZone: {
                await counter.increment()
                return .success(())
            },
            readChanges: { _, _, _ in
                .success(
                    TDHExportInboxRecordZonePage(
                        modificationResultsByID: [:],
                        nextCursor: .test(0),
                        moreComing: false
                    )
                )
            },
            readRecords: { _, _ in .success([:]) }
        )
        let service = FixedImportService(draft: makeImportDraft(legCount: 2))
        let vm = makeViewModel(
            importService: service,
            tdhExportInboxCloudKitService: inboxService
        )
        _ = await vm.importCrewAccessPDFDataWithResult(
            Data("%PDF inbox-dismiss-refresh".utf8),
            sourceFileName: nil,
            source: .tdhExportInbox
        )

        await vm.discardPendingImport()
        let refreshCount = await counter.value()
        XCTAssertEqual(refreshCount, 0)
    }

    func test_ReconcileWithoutVerifiedDomicileDoesNotUseDefault() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let payload = try XCTUnwrap(makeImportDraft(legCount: 2).jsonPayload)
        try JSONEncoder().encode(payload).write(
            to: directory.appendingPathComponent("candidate.json"),
            options: .atomic
        )
        let vm = makeViewModel(
            importService: FixedImportService(draft: makeImportDraft(legCount: 2)),
            crewAccessImportsDirectory: directory
        )

        await vm.reconcileCrewAccessSchedulesWithImportFiles()

        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("candidate.json").path
        ))
    }

    func test_InboxCleanupPendingAttemptsOnceAndBlocksScan() async throws {
        let accountDigest = String(repeating: "a", count: 64)
        let entry = TDHExportInboxCleanupEntry(
            recordName: "tdh_pdf_test",
            zoneName: TDHExportInboxCloudKitContract.zoneName,
            accountIdentityDigest: accountDigest
        )
        let store = InboxCleanupMemoryStore(entries: [entry])
        let deleteClient = InboxDeleteSpy(
            digest: accountDigest,
            outcomes: [.retryable(code: "networkUnavailable", retryAfter: 12)]
        )
        let scanCounter = TDHExportInboxRefreshCounter()
        let inboxService = TDHExportInboxCloudKitService(
            isFeatureEnabled: { true },
            now: { Date(timeIntervalSince1970: 0) },
            minimumScanInterval: 0,
            readZone: {
                await scanCounter.increment()
                return .success(())
            },
            readChanges: { _, _, _ in
                .success(TDHExportInboxRecordZonePage(
                    modificationResultsByID: [:],
                    nextCursor: .test(0),
                    moreComing: false
                ))
            },
            readRecords: { _, _ in .success([:]) }
        )
        let vm = makeViewModel(
            importService: FixedImportService(draft: makeImportDraft(legCount: 2)),
            tdhExportInboxCloudKitService: inboxService,
            tdhExportInboxCleanupStore: store,
            tdhExportInboxDeleteClient: deleteClient
        )

        let outcome = await vm.refreshTDHExportInbox(trigger: .debugManual)

        XCTAssertEqual(outcome, .cleanupPending)
        let deleteCalls = await deleteClient.callCount()
        let scanCalls = await scanCounter.value()
        let retainedEntries = await store.entries()
        XCTAssertEqual(deleteCalls, 1)
        XCTAssertEqual(scanCalls, 0)
        XCTAssertEqual(retainedEntries, [entry])
    }

    func test_InboxConfirmJournalsThenDeletesExactRecordWithoutPublicUpload() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pdf = Data("%PDF-1.7\nsynthetic inbox commit\n%%EOF".utf8)
        let recordID = CKRecord.ID(
            recordName: TDHExportInboxValidator.recordName(for: pdf),
            zoneID: TDHExportInboxCloudKitContract.zoneID
        )
        let snapshot = TDHExportInboxRecordSnapshot(
            recordID: recordID,
            recordType: TDHExportInboxCloudKitContract.recordType,
            creationDate: Date(timeIntervalSince1970: 1),
            recordChangeTag: "change-tag-1",
            byteCount: .int64(Int64(pdf.count)),
            protocolVersion: .int64(1),
            contentType: .string("application/pdf"),
            payload: .data(pdf)
        )
        let inboxService = TDHExportInboxCloudKitService(
            isFeatureEnabled: { true },
            now: { Date(timeIntervalSince1970: 2) },
            minimumScanInterval: 0,
            readZone: { .success(()) },
            readChanges: { _, _, _ in
                .success(TDHExportInboxRecordZonePage(
                    modificationResultsByID: [recordID: .success(snapshot)],
                    nextCursor: .test(0),
                    moreComing: false
                ))
            },
            readRecords: { _, _ in [recordID: .success(snapshot)].asSuccess }
        )
        let digest = String(repeating: "b", count: 64)
        let store = InboxCleanupMemoryStore()
        let deleteClient = InboxDeleteSpy(digest: digest, outcomes: [.deleted])
        let publicCloud = RecordingCrewAccessImportCloudKitService()
        let vm = makeViewModel(
            importService: FixedImportService(draft: makeImportDraft(legCount: 2)),
            tdhExportInboxCloudKitService: inboxService,
            crewAccessImportsDirectory: directory,
            tdhExportInboxCleanupStore: store,
            tdhExportInboxDeleteClient: deleteClient,
            crewAccessImportCloudKitService: publicCloud
        )
        vm.verifiedIdentity = VerifiedIdentityProfile(
            cloudKitRecordName: "_test",
            name: "Test Pilot",
            gemsID: "5550001",
            domicile: "ANC",
            equipment: "747",
            seat: "CA",
            dateOfHire: "2000-01-01",
            isAdminEligible: false,
            adminPolicyFingerprint: nil,
            verifiedAt: Date()
        )

        let refreshOutcome = await vm.refreshTDHExportInbox(trigger: .debugManual)
        let confirmed = await vm.confirmPendingImport(expectedReplacementIDs: [])
        XCTAssertEqual(refreshOutcome, .previewReady)
        XCTAssertTrue(confirmed)

        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let jsonURL = try XCTUnwrap(files.first { $0.pathExtension == "json" })
        let payload = try JSONDecoder().decode(CrewAccessTripJSON.self, from: Data(contentsOf: jsonURL))
        let remainingEntries = await store.entries()
        XCTAssertEqual(payload.source, PendingImportSource.tdhExportInbox.rawValue)
        XCTAssertTrue(remainingEntries.isEmpty)
        let deleteCalls = await deleteClient.callCount()
        let uploadCalls = await publicCloud.uploadCount()
        let tombstoneCalls = await publicCloud.tombstoneCount()
        XCTAssertEqual(deleteCalls, 1)
        XCTAssertEqual(uploadCalls, 0)
        XCTAssertEqual(tombstoneCalls, 0)
    }

    func test_InboxConfirmationOwnsPreviewBeforeSuspendedAccountLookup() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxConfirmOwnership-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let entered = expectation(description: "confirmation account lookup entered")
        let digest = String(repeating: "a", count: 64)
        let client = SuspendedInboxAccountLookup(digest: digest, onLookup: { entered.fulfill() })
        defer { Task { await client.releaseLookup(returning: digest) } }
        let harness = makeInboxCommitHarness(directory: directory, cleanupStore: InboxCleanupMemoryStore(), deleteClient: client)
        let vm = harness.viewModel
        let outcome = await vm.refreshTDHExportInbox(trigger: .debugManual)
        XCTAssertEqual(outcome, .previewReady)
        let importID = try XCTUnwrap(vm.pendingImport?.id)
        await client.holdNextLookup()
        let confirmation = Task { await vm.confirmPendingImport(expectedImportID: importID, expectedReplacementIDs: []) }
        await fulfillment(of: [entered], timeout: 2)
        XCTAssertEqual(vm.confirmingImportID, importID)
        XCTAssertTrue(vm.isPendingImportConfirmationInProgress)
        XCTAssertFalse(vm.canConfirmPendingImport)
        let duplicate = await vm.confirmPendingImport(expectedImportID: importID, expectedReplacementIDs: [])
        await vm.discardPendingImport(expectedImportID: importID)
        XCTAssertFalse(duplicate)
        XCTAssertEqual(vm.pendingImport?.id, importID)
        XCTAssertEqual(vm.crewAccessImportTransactionStartCount, 0)
        await client.releaseLookup(returning: digest)
        let confirmed = await confirmation.value
        XCTAssertTrue(confirmed)
        XCTAssertNil(vm.pendingImport)
        XCTAssertEqual(vm.crewAccessImportTransactionStartCount, 1)
    }

    func test_staleInboxAccountLookupCannotOverwriteNewPreviewForNilOrMismatchedAccount() async throws {
        for returnedDigest in [nil, String(repeating: "b", count: 64)] as [String?] {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("InboxStaleLookup-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let entered = expectation(description: "stale account lookup entered")
            let client = SuspendedInboxAccountLookup(
                digest: String(repeating: "a", count: 64), onLookup: { entered.fulfill() }
            )
            defer { Task { await client.releaseLookup(returning: returnedDigest) } }
            let store = InboxCleanupMemoryStore()
            let harness = makeInboxCommitHarness(directory: directory, cleanupStore: store, deleteClient: client)
            let vm = harness.viewModel
            let outcome = await vm.refreshTDHExportInbox(trigger: .debugManual)
            XCTAssertEqual(outcome, .previewReady)
            let first = try XCTUnwrap(vm.pendingImport)
            await client.holdNextLookup()
            let confirmation = Task { await vm.confirmPendingImport(expectedImportID: first.id, expectedReplacementIDs: []) }
            await fulfillment(of: [entered], timeout: 2)
            let next = PendingImport(
                id: UUID(), source: first.source, sourceFileName: first.sourceFileName,
                tripId: first.tripId, tripDate: first.tripDate, parsedSchedule: first.parsedSchedule,
                jsonPayload: first.jsonPayload, warnings: first.warnings, errors: first.errors,
                createdAt: first.createdAt, rawExtractStats: first.rawExtractStats
            )
            vm.pendingImport = next
            vm.crewAccessImportMessage = "New preview status"
            await client.releaseLookup(returning: returnedDigest)
            let confirmed = await confirmation.value
            XCTAssertFalse(confirmed)
            XCTAssertEqual(vm.pendingImport?.id, next.id)
            XCTAssertEqual(vm.crewAccessImportMessage, "New preview status")
            XCTAssertNil(vm.confirmingImportID)
            XCTAssertEqual(vm.crewAccessImportTransactionStartCount, 0)
            let entries = await store.entries()
            XCTAssertTrue(entries.isEmpty)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }.isEmpty)
        }
    }

    func test_widgetObserverDefersPublicationUntilInboxJournalCommitsOrRollsBack() async throws {
        for shouldFail in [false, true] {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("InboxWidgetBoundary-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let entered = expectation(description: "journal insertion entered")
            let published = expectation(description: "committed or rolled-back widget refresh")
            let store = SuspendedInboxJournal(shouldFail: shouldFail, onInsert: { entered.fulfill() })
            defer { Task { await store.release() } }
            let snapshots = InboxWidgetSnapshotSpy(onReload: { published.fulfill() })
            let harness = makeInboxCommitHarness(
                directory: directory, cleanupStore: store,
                deleteClient: InboxDeleteSpy(digest: String(repeating: "a", count: 64), outcomes: [.deleted]),
                flightCountdownCoordinator: FlightCountdownCoordinator(snapshotClient: snapshots)
            )
            let vm = harness.viewModel
            let outcome = await vm.refreshTDHExportInbox(trigger: .debugManual)
            XCTAssertEqual(outcome, .previewReady)
            let confirmation = Task { await vm.confirmPendingImport(expectedReplacementIDs: []) }
            await fulfillment(of: [entered], timeout: 2)
            XCTAssertFalse(vm.crewAccessSchedules.isEmpty, "transaction-local candidate is visible to mounted observers")
            await vm.refreshFlightCountdownPresentation(mode: .reconcile)
            await vm.refreshFlightCountdownPresentation(mode: .reconcile)
            let before = await snapshots.publicationCounts()
            XCTAssertEqual(before.persisted, 0)
            XCTAssertEqual(before.reloaded, 0)

            await store.release()
            let confirmed = await confirmation.value
            XCTAssertEqual(confirmed, !shouldFail)
            await fulfillment(of: [published], timeout: 2)
            let after = await snapshots.publicationCounts()
            XCTAssertEqual(after.persisted, 1)
            XCTAssertEqual(after.reloaded, 1)
            XCTAssertEqual(vm.crewAccessSchedules.isEmpty, shouldFail)
            let publishedSnapshot = await snapshots.lastSnapshot()
            XCTAssertEqual(publishedSnapshot?.trips, vm.homeWidgetScheduleSnapshot()?.trips)
        }
    }

    func test_failedExplicitInboxReimportPreservesDurableDeletionIntent() async throws {
        for failJournal in [false, true] {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("InboxReimportRollback-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let suiteName = "InboxReimportRollback.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let payload = try XCTUnwrap(makeImportDraft(legCount: 2).jsonPayload)
            let key = try AppViewModel.strictScheduledCrewAccessTripKey(payload: payload, domicile: "ANC")
            let deletionTime = Date(timeIntervalSince1970: 100).timeIntervalSince1970
            defaults.set([key: deletionTime], forKey: "deleted_crewaccess_trip_intents_v2")
            let store: any TDHExportInboxCleanupStoring = failJournal ? FailingInboxCleanupStore() : InboxCleanupMemoryStore()
            let verificationFault: (@MainActor @Sendable (URL) throws -> Void)?
            if failJournal { verificationFault = nil }
            else { verificationFault = { url in try FileManager.default.removeItem(at: url) } }
            let harness = makeInboxCommitHarness(
                directory: directory, cleanupStore: store,
                deleteClient: InboxDeleteSpy(digest: String(repeating: "a", count: 64), outcomes: [.deleted]),
                syncStateDefaults: defaults,
                importCommitVerificationFaultInjector: verificationFault
            )
            let outcome = await harness.viewModel.refreshTDHExportInbox(trigger: .debugManual)
            XCTAssertEqual(outcome, .previewReady)
            let confirmed = await harness.viewModel.confirmPendingImport(expectedReplacementIDs: [])
            XCTAssertFalse(confirmed)
            XCTAssertEqual(defaults.dictionary(forKey: "deleted_crewaccess_trip_intents_v2") as? [String: Double], [key: deletionTime])
            XCTAssertTrue((defaults.stringArray(forKey: "crewaccess_reimported_trip_keys_v1") ?? []).isEmpty)
            XCTAssertTrue(harness.viewModel.crewAccessSchedules.isEmpty)
            XCTAssertFalse(harness.viewModel.isCrewAccessImportTransactionActive)
            let entries = try await store.entries()
            XCTAssertTrue(entries.isEmpty)
        }
    }

    func test_InboxPostVerificationCrashRollsBackBeforeJournalWrite() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxPostVerificationCrash-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = InboxCleanupMemoryStore()
        let deleteClient = InboxDeleteSpy(
            digest: String(repeating: "c", count: 64),
            outcomes: [.deleted]
        )
        let harness = makeInboxCommitHarness(
            directory: directory,
            cleanupStore: store,
            deleteClient: deleteClient,
            inboxPostVerificationFaultInjector: { _ in throw InboxCommitInjectedError.crash }
        )

        let refreshOutcome = await harness.viewModel.refreshTDHExportInbox(trigger: .debugManual)
        let confirmed = await harness.viewModel.confirmPendingImport(expectedReplacementIDs: [])

        XCTAssertEqual(refreshOutcome, .previewReady)
        XCTAssertFalse(confirmed)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }.isEmpty)
        let journalEntries = await store.entries()
        let deleteCalls = await deleteClient.callCount()
        XCTAssertTrue(journalEntries.isEmpty)
        XCTAssertEqual(deleteCalls, 0)
    }

    func test_InboxConfirmRejectsSchemaV1ActualOnlyPredecessorBeforeCanonicalWrite() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxLegacyActualLeak-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let predecessor = makeCrewAccessJSON(
            tripId: "ACTUAL1",
            tripInformationDate: "14Sep2026",
            startUtc: "2026-09-14T18:00:00Z",
            endUtc: "2026-09-14T22:00:00Z",
            itemCount: 2,
            schemaVersion: 1,
            hasScheduledTimes: false
        )
        let predecessorURL = directory.appendingPathComponent("legacy-actual-only.json")
        let predecessorData = try JSONEncoder().encode(predecessor)
        try predecessorData.write(to: predecessorURL, options: .atomic)

        let store = InboxCleanupMemoryStore()
        let deleteClient = InboxDeleteSpy(
            digest: String(repeating: "1", count: 64),
            outcomes: [.deleted]
        )
        let harness = makeInboxCommitHarness(
            directory: directory,
            cleanupStore: store,
            deleteClient: deleteClient,
            draft: makeActualOnlyImportDraft()
        )

        let refreshOutcome = await harness.viewModel.refreshTDHExportInbox(trigger: .debugManual)
        let confirmed = await harness.viewModel.confirmPendingImport(expectedReplacementIDs: [])
        XCTAssertEqual(refreshOutcome, .previewReady)
        XCTAssertFalse(confirmed)

        let jsonFiles = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }
        XCTAssertEqual(jsonFiles, [predecessorURL])
        XCTAssertEqual(try Data(contentsOf: predecessorURL), predecessorData)
        let journalEntries = await store.entries()
        let deleteCalls = await deleteClient.callCount()
        XCTAssertTrue(journalEntries.isEmpty)
        XCTAssertEqual(deleteCalls, 0)
    }

    func test_InboxConfirmRejectsActualOnlyIdentityBeforeFirstWrite() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxActualOnly-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = InboxCleanupMemoryStore()
        let deleteClient = InboxDeleteSpy(
            digest: String(repeating: "2", count: 64),
            outcomes: [.deleted]
        )
        let harness = makeInboxCommitHarness(
            directory: directory,
            cleanupStore: store,
            deleteClient: deleteClient,
            draft: makeActualOnlyImportDraft(tripID: "ACTUAL2")
        )

        let refreshOutcome = await harness.viewModel.refreshTDHExportInbox(trigger: .debugManual)
        let confirmed = await harness.viewModel.confirmPendingImport(expectedReplacementIDs: [])
        XCTAssertEqual(refreshOutcome, .previewReady)
        XCTAssertFalse(confirmed)
        let jsonFiles = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }) ?? []
        XCTAssertTrue(jsonFiles.isEmpty)
        let journalEntries = await store.entries()
        let deleteCalls = await deleteClient.callCount()
        XCTAssertTrue(journalEntries.isEmpty)
        XCTAssertEqual(deleteCalls, 0)
    }

    func test_PublicRecordIdentityUsesScheduledBidPeriodAndLegacyOutboxOnlyWhenPreexisting() throws {
        let payload = makeCrewAccessJSON(
            tripId: "40303",
            tripInformationDate: "2026-06-01",
            startUtc: "2026-09-14T18:00:00Z",
            endUtc: "2026-09-14T22:00:00Z",
            schemaVersion: 2
        )
        let record = CrewAccessImportCloudKitRecord(
            fileName: "cross-bp.json",
            jsonData: try JSONEncoder().encode(payload),
            tripInformationDate: payload.tripInformationDate,
            firstDepartureUTC: payload.items.first?.startUtc,
            updatedAt: Date(),
            deletedAt: nil
        )
        let strict = try AppViewModel.strictScheduledCrewAccessTripKey(
            payload: payload,
            domicile: "ANC"
        )
        let possibleLegacyKeys = Set((1...13).map { String(format: "26%02d:40303", $0) })
            .subtracting([strict])
        let legacy = try XCTUnwrap(AppViewModel.crewAccessDeletionIntentKey(
            fromCloudKitRecord: record,
            domicile: "ANC",
            existingIntentKeys: possibleLegacyKeys
        ))
        XCTAssertNotEqual(strict, legacy, "test data must cross a Bid Period boundary")
        XCTAssertEqual(
            AppViewModel.crewAccessTripKey(fromCloudKitRecord: record, domicile: "ANC"),
            strict
        )
        XCTAssertEqual(
            AppViewModel.crewAccessDeletionIntentKey(
                fromCloudKitRecord: record,
                domicile: "ANC",
                existingIntentKeys: [strict]
            ),
            strict
        )
        XCTAssertEqual(
            AppViewModel.crewAccessDeletionIntentKey(
                fromCloudKitRecord: record,
                domicile: "ANC",
                existingIntentKeys: [legacy]
            ),
            legacy,
            "already-persisted legacy entries remain flushable"
        )
        XCTAssertNil(AppViewModel.crewAccessDeletionIntentKey(
            fromCloudKitRecord: record,
            domicile: "ANC",
            existingIntentKeys: []
        ))
    }

    func test_NewDeletionOutboxEntryUsesStrictScheduledIdentity() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StrictDeleteOutbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "AppViewModelDeviceSyncTests.StrictDelete.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let payload = makeCrewAccessJSON(
            tripId: "STRICT1",
            tripInformationDate: "01Jun2026",
            startUtc: "2026-09-14T18:00:00Z",
            endUtc: "2026-09-14T22:00:00Z",
            schemaVersion: 2
        )
        try JSONEncoder().encode(payload).write(
            to: directory.appendingPathComponent("legacy-name.json"),
            options: .atomic
        )
        let vm = makeViewModel(
            importService: NoopImportService(),
            crewAccessImportsDirectory: directory,
            crewAccessImportCloudKitService: FailingCrewAccessImportCloudKitService(),
            syncStateDefaults: defaults
        )
        setVerifiedIdentity(on: vm)
        vm.crewAccessSchedules = [makeSchedule(
            id: "CA26-09-STRICT1",
            pairing: "STRICT1",
            depUTC: "2026-09-14T18:00:00Z",
            arrUTC: "2026-09-14T22:00:00Z",
            legCount: 2
        )]
        let expected = try AppViewModel.strictScheduledCrewAccessTripKey(
            payload: payload,
            domicile: "ANC"
        )

        await vm.deleteCrewAccessTrips(ids: Set(vm.crewAccessSchedules.map(\.id)))

        let stored = try XCTUnwrap(
            defaults.dictionary(forKey: "deleted_crewaccess_trip_intents_v2")
        )
        XCTAssertEqual(Set(stored.keys), [expected])
    }

    func test_UnverifiedDomicilePreventsDestructiveDeleteAndOutboxEnqueue() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnverifiedDelete-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "AppViewModelDeviceSyncTests.UnverifiedDelete.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let payload = makeCrewAccessJSON(
            tripId: "NODOMICILE",
            tripInformationDate: "01Jun2026",
            startUtc: "2026-09-14T18:00:00Z",
            endUtc: "2026-09-14T22:00:00Z",
            schemaVersion: 2
        )
        let fileURL = directory.appendingPathComponent("unverified.json")
        try JSONEncoder().encode(payload).write(to: fileURL, options: .atomic)
        let vm = makeViewModel(
            importService: NoopImportService(),
            crewAccessImportsDirectory: directory,
            crewAccessImportCloudKitService: FailingCrewAccessImportCloudKitService(),
            syncStateDefaults: defaults
        )
        vm.crewAccessSchedules = [makeSchedule(
            id: "CA26-09-NODOMICILE",
            pairing: "NODOMICILE",
            depUTC: "2026-09-14T18:00:00Z",
            arrUTC: "2026-09-14T22:00:00Z"
        )]

        await vm.deleteCrewAccessTrips(ids: Set(vm.crewAccessSchedules.map(\.id)))

        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertEqual(vm.crewAccessSchedules.count, 1)
        XCTAssertTrue(
            (defaults.dictionary(forKey: "deleted_crewaccess_trip_intents_v2") ?? [:]).isEmpty
        )
    }

    func test_InboxVerificationFailureLeavesDurableSideEffectsUntouched() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxRollbackSideEffects-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let oldPayload = makeCrewAccessJSON(
            tripId: "OLD001",
            tripInformationDate: "01Jun2026",
            startUtc: "2026-06-01T08:00:00Z",
            endUtc: "2026-06-01T10:00:00Z"
        )
        let oldURL = directory.appendingPathComponent("old-retention-candidate.json")
        let oldData = try JSONEncoder().encode(oldPayload)
        try oldData.write(to: oldURL, options: .atomic)

        let suite = "AppViewModelDeviceSyncTests.SideEffects.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["2605:OLD001": Date().timeIntervalSince1970], forKey: "deleted_crewaccess_trip_intents_v2")
        defaults.set(["already-confirmed"], forKey: "crewaccess_confirmed_import_fingerprints_v1")
        let defaultsBefore = defaults.dictionaryRepresentation()
        let ledger = ImportFingerprintLedger(defaults: defaults)
        let cache = CountingCacheService()
        let notifications = RecordingNotificationService()
        let store = InboxCleanupMemoryStore()
        let deleteClient = InboxDeleteSpy(
            digest: String(repeating: "3", count: 64),
            outcomes: [.deleted]
        )
        let harness = makeInboxCommitHarness(
            directory: directory,
            cleanupStore: store,
            deleteClient: deleteClient,
            ledger: ledger,
            syncStateDefaults: defaults,
            cacheService: cache,
            notificationService: notifications,
            importCommitVerificationFaultInjector: { _ in throw InboxCommitInjectedError.crash }
        )

        let refreshOutcome = await harness.viewModel.refreshTDHExportInbox(trigger: .debugManual)
        let confirmed = await harness.viewModel.confirmPendingImport(expectedReplacementIDs: [])
        XCTAssertEqual(refreshOutcome, .previewReady)
        XCTAssertFalse(confirmed)

        XCTAssertEqual(try Data(contentsOf: oldURL), oldData)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" },
            [oldURL]
        )
        XCTAssertTrue(NSDictionary(dictionary: defaults.dictionaryRepresentation()).isEqual(to: defaultsBefore))
        XCTAssertEqual(cache.saveCount, 0)
        let notificationRequests = await notifications.requests
        let journalEntries = await store.entries()
        let deleteCalls = await deleteClient.callCount()
        XCTAssertTrue(notificationRequests.isEmpty)
        XCTAssertTrue(journalEntries.isEmpty)
        XCTAssertEqual(deleteCalls, 0)
        XCTAssertNil(ledger.suppressionState(for: fingerprint(harness.pdf)))
    }

    func test_InboxPostVerificationFaultCanRepreviewAndConvergeToOneCanonicalFile() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxCrashRetry-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fault = OneShotInboxCommitFault()
        let store = InboxCleanupMemoryStore()
        let deleteClient = InboxDeleteSpy(
            digest: String(repeating: "4", count: 64),
            outcomes: [.deleted]
        )
        let harness = makeInboxCommitHarness(
            directory: directory,
            cleanupStore: store,
            deleteClient: deleteClient,
            inboxPostVerificationFaultInjector: { _ in try fault.throwOnce() }
        )

        let firstRefresh = await harness.viewModel.refreshTDHExportInbox(trigger: .debugManual)
        let firstConfirm = await harness.viewModel.confirmPendingImport(expectedReplacementIDs: [])
        let firstJournal = await store.entries()
        let firstDeleteCalls = await deleteClient.callCount()
        XCTAssertEqual(firstRefresh, .previewReady)
        XCTAssertFalse(firstConfirm)
        XCTAssertTrue(firstJournal.isEmpty)
        XCTAssertEqual(firstDeleteCalls, 0)

        let secondRefresh = await harness.viewModel.refreshTDHExportInbox(trigger: .debugManual)
        let secondConfirm = await harness.viewModel.confirmPendingImport(expectedReplacementIDs: [])
        XCTAssertEqual(secondRefresh, .previewReady)
        XCTAssertTrue(secondConfirm)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }.count,
            1
        )
        let finalJournal = await store.entries()
        let finalDeleteCalls = await deleteClient.callCount()
        XCTAssertTrue(finalJournal.isEmpty)
        XCTAssertEqual(finalDeleteCalls, 1)
    }

    func test_InboxCleanupZoneGoneIsSingleFlightAndLogsOnlyShortAccountTag() async throws {
        let digest = String(repeating: "abcdef0123456789", count: 4)
        let entry = TDHExportInboxCleanupEntry(
            recordName: "tdh_pdf_overlap",
            zoneName: TDHExportInboxCloudKitContract.zoneName,
            accountIdentityDigest: digest
        )
        let store = InboxCleanupMemoryStore(entries: [entry])
        let deleteClient = BlockingInboxDeleteSpy(
            digest: digest,
            outcome: .zoneGone(code: "zoneNotFound")
        )
        let diagnosticDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxDiagnostics-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: diagnosticDirectory) }
        let diagnostics = SyncDiagnosticsLog(directory: diagnosticDirectory)
        let vm = makeViewModel(
            importService: FixedImportService(draft: makeImportDraft(legCount: 2)),
            tdhExportInboxCleanupStore: store,
            tdhExportInboxDeleteClient: deleteClient,
            diagnostics: diagnostics
        )

        let first = Task { await vm.retryTDHExportInboxCleanup() }
        await deleteClient.waitUntilStarted()
        let second = Task { await vm.retryTDHExportInboxCleanup() }
        await Task.yield()
        await deleteClient.release()

        let firstResult = await first.value
        let secondResult = await second.value
        let deleteCalls = await deleteClient.callCount()
        let journalEntries = await store.entries()
        XCTAssertTrue(firstResult)
        XCTAssertTrue(secondResult)
        XCTAssertEqual(deleteCalls, 1)
        XCTAssertTrue(journalEntries.isEmpty)
        let diagnostic = try XCTUnwrap(
            diagnostics.entries.last { $0.code == SyncDiagnosticCode.inboxZoneMissingOrReset.rawValue }
        )
        XCTAssertEqual(diagnostic.fields["reason"], "zoneNotFound")
        XCTAssertEqual(diagnostic.fields["accountTag"], String(digest.prefix(8)))
        XCTAssertFalse(diagnostics.exportText().contains(digest))
    }

    func test_TwoDevicesConfirmCachedPrivateInboxPayloadAndSecondDeleteIsAlreadyGone() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxTwoDevice-\(UUID().uuidString)", isDirectory: true)
        let directoryA = root.appendingPathComponent("A", isDirectory: true)
        let directoryB = root.appendingPathComponent("B", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let deleteClient = SharedInboxDeleteClient(digest: String(repeating: "5", count: 64))
        let storeA = InboxCleanupMemoryStore()
        let storeB = InboxCleanupMemoryStore()
        let deviceA = makeInboxCommitHarness(
            directory: directoryA,
            cleanupStore: storeA,
            deleteClient: deleteClient
        )
        let deviceB = makeInboxCommitHarness(
            directory: directoryB,
            cleanupStore: storeB,
            deleteClient: deleteClient
        )

        let previewA = await deviceA.viewModel.refreshTDHExportInbox(trigger: .debugManual)
        let previewB = await deviceB.viewModel.refreshTDHExportInbox(trigger: .debugManual)
        XCTAssertEqual(previewA, .previewReady)
        XCTAssertEqual(previewB, .previewReady)

        let confirmedA = await deviceA.viewModel.confirmPendingImport(expectedReplacementIDs: [])
        let confirmedB = await deviceB.viewModel.confirmPendingImport(expectedReplacementIDs: [])
        let deleteOutcomes = await deleteClient.outcomes()
        XCTAssertTrue(confirmedA)
        XCTAssertTrue(confirmedB)
        XCTAssertEqual(deleteOutcomes, [.deleted, .alreadyGone])
        for directory in [directoryA, directoryB] {
            let jsonFiles = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            ).filter { $0.pathExtension == "json" }
            XCTAssertEqual(jsonFiles.count, 1)
        }
        let entriesA = await storeA.entries()
        let entriesB = await storeB.entries()
        XCTAssertTrue(entriesA.isEmpty)
        XCTAssertTrue(entriesB.isEmpty)
    }

    func test_InboxJournalWriteFailureRollsBackCanonicalImport() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxJournalFailure-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FailingInboxCleanupStore()
        let deleteClient = InboxDeleteSpy(
            digest: String(repeating: "d", count: 64),
            outcomes: [.deleted]
        )
        let harness = makeInboxCommitHarness(
            directory: directory,
            cleanupStore: store,
            deleteClient: deleteClient
        )

        let refreshOutcome = await harness.viewModel.refreshTDHExportInbox(trigger: .debugManual)
        let confirmed = await harness.viewModel.confirmPendingImport(expectedReplacementIDs: [])

        XCTAssertEqual(refreshOutcome, .previewReady)
        XCTAssertFalse(confirmed)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }.isEmpty)
        XCTAssertTrue(harness.viewModel.crewAccessSchedules.isEmpty)
        let deleteCalls = await deleteClient.callCount()
        XCTAssertEqual(deleteCalls, 0)
    }

    func test_InboxSuspendedJournalFailureReplaysDeferredSyncExactlyOnce() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxJournalReplay-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journalEntered = expectation(description: "Cleanup journal insertion entered")
        let replayEntered = expectation(description: "Deferred fetch entered after rollback")
        let replayCompleted = expectation(description: "Deferred fetch completed")
        let store = SuspendedFailingInboxCleanupStore(onInsert: { journalEntered.fulfill() })
        let fileService = SuspendedReplayImportService(
            onFetch: { replayEntered.fulfill() },
            onFetchCompleted: { replayCompleted.fulfill() }
        )
        defer {
            Task {
                await store.failInsertion()
                await fileService.completeFetch()
            }
        }
        let deleteClient = InboxDeleteSpy(
            digest: String(repeating: "d", count: 64),
            outcomes: [.deleted]
        )
        let harness = makeInboxCommitHarness(
            directory: directory,
            cleanupStore: store,
            deleteClient: deleteClient,
            crewAccessImportCloudKitService: fileService
        )
        let vm = harness.viewModel
        let preview = await vm.refreshTDHExportInbox(trigger: .debugManual)
        XCTAssertEqual(preview, .previewReady)
        let confirmation = Task { await vm.confirmPendingImport(expectedReplacementIDs: []) }
        await fulfillment(of: [journalEntered], timeout: 2)
        XCTAssertTrue(vm.isCrewAccessImportTransactionActive)
        await vm.syncCrewAccessDeviceData(reason: "suspended journal failure")
        await vm.syncCrewAccessDeviceData(reason: "suspended journal failure")
        let fetchesBeforeFailure = await fileService.fetchCount()
        XCTAssertEqual(fetchesBeforeFailure, 0)

        await store.failInsertion()
        let confirmed = await confirmation.value
        XCTAssertFalse(confirmed)
        await fulfillment(of: [replayEntered], timeout: 2)
        XCTAssertFalse(vm.isCrewAccessImportTransactionActive)
        XCTAssertNil(vm.pendingImport)
        XCTAssertTrue(vm.crewAccessSchedules.isEmpty)
        XCTAssertTrue(vm.schedules.isEmpty)
        let filesAfterRollback = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }
        XCTAssertTrue(filesAfterRollback.isEmpty)
        let journalEntries = await store.entries()
        let deleteCalls = await deleteClient.callCount()
        XCTAssertTrue(journalEntries.isEmpty)
        XCTAssertEqual(deleteCalls, 0)

        await fileService.completeFetch()
        await fulfillment(of: [replayCompleted], timeout: 2)
        let replayCount = await fileService.fetchCount()
        XCTAssertEqual(replayCount, 1, "Replay must not require a new explicit sync request")
    }

    func test_InboxJournalIsDurableBeforeDeleteAndDeleteFailureKeepsConsumedLedger() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxDeleteFailure-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suiteName = "AppViewModelDeviceSyncTests.InboxDeleteFailure.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let ledger = ImportFingerprintLedger(defaults: defaults)
        let events = InboxCleanupEventRecorder()
        let store = InboxCleanupMemoryStore(events: events)
        let deleteClient = InboxDeleteSpy(
            digest: String(repeating: "e", count: 64),
            outcomes: [.retryable(code: "networkUnavailable", retryAfter: 9)],
            events: events
        )
        let harness = makeInboxCommitHarness(
            directory: directory,
            cleanupStore: store,
            deleteClient: deleteClient,
            ledger: ledger
        )

        let refreshOutcome = await harness.viewModel.refreshTDHExportInbox(trigger: .debugManual)
        let confirmed = await harness.viewModel.confirmPendingImport(expectedReplacementIDs: [])

        XCTAssertEqual(refreshOutcome, .previewReady)
        XCTAssertTrue(confirmed)
        XCTAssertEqual(events.values(), ["journal", "delete"])
        let journalEntries = await store.entries()
        let deleteCalls = await deleteClient.callCount()
        XCTAssertEqual(journalEntries.count, 1)
        XCTAssertEqual(ledger.suppressionState(for: fingerprint(harness.pdf)), .consumed)
        XCTAssertEqual(deleteCalls, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }.count, 1)
    }

    func test_distinctPDFIsParkedFIFOWhilePreviewIsActive() async throws {
        let schedule = makeSchedule(
            id: "CA26-06-Q00001",
            pairing: "Q00001",
            depUTC: "2026-06-02T08:00:00Z",
            arrUTC: "2026-06-02T10:00:00Z",
            legCount: 2
        )
        let json = makeCrewAccessJSON(
            tripId: "Q00001",
            tripInformationDate: "02Jun2026",
            startUtc: "2026-06-02T08:00:00Z",
            endUtc: "2026-06-02T10:00:00Z",
            itemCount: 2
        )
        let suite = "AppViewModelDeviceSyncTests.Queue.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let vm = makeImportViewModel(
            schedule: schedule,
            json: json,
            sourceFileName: "Q00001.pdf",
            syncStateDefaults: defaults,
            externalOpenCoordinator: ExternalOpenImportCoordinator(dedupTTL: 30),
            importFingerprintLedger: ImportFingerprintLedger(defaults: defaults)
        )

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DistinctImportQueue-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstURL = directory.appendingPathComponent("first.pdf")
        let secondURL = directory.appendingPathComponent("second.pdf")
        try Data("%PDF-1.7 first".utf8).write(to: firstURL)
        try Data("%PDF-1.7 second".utf8).write(to: secondURL)

        vm.queueExternalOpenURL(firstURL)
        await waitUntil { vm.pendingImport != nil }
        let firstPreviewID = try XCTUnwrap(vm.pendingImport?.id)

        vm.queueExternalOpenURL(secondURL)
        await waitUntil { vm.hasQueuedImport }
        XCTAssertTrue(vm.hasQueuedImport)
        XCTAssertEqual(vm.pendingImport?.id, firstPreviewID)

        await vm.discardPendingImport()
        await waitUntil {
            guard let id = vm.pendingImport?.id else { return false }
            return id != firstPreviewID
        }

        XCTAssertNotNil(vm.pendingImport)
        XCTAssertNotEqual(vm.pendingImport?.id, firstPreviewID)
        await vm.discardPendingImport()
    }

    // MARK: - Helpers

    private func waitForImportTransactionIdle(_ viewModel: AppViewModel) async {
        let idle = expectation(description: "prior import publication finished")
        let subscription = viewModel.$crewAccessImportTransactionDepth
            .filter { $0 == 0 }.prefix(1).sink { _ in idle.fulfill() }
        defer { subscription.cancel() }
        await fulfillment(of: [idle], timeout: 10)
    }

    private func waitUntil(
        timeout: TimeInterval = 1,
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !(await condition()) {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    private func clearCrewAccessOutboxState() {
        for key in crewAccessOutboxStateKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func makeViewModel(
        deviceService: DeviceScheduleCloudKitServicing,
        importCloudKitService: CrewAccessImportCloudKitServicing = NoopCrewAccessImportCloudKitService()
    ) -> AppViewModel {
        return AppViewModel(
            syncService: NoopSyncService(),
            authService: NoopAuthService(),
            cacheService: InMemoryCacheService(),
            notificationService: NoopNotificationService(),
            crewAccessImportService: NoopImportService(),
            friendScheduleCloudKitService: NoopFriendCloudKitService(),
            gemsVerificationCloudKitService: NoopGEMSVerificationService(),
            deviceScheduleCloudKitService: deviceService,
            crewAccessImportCloudKitService: importCloudKitService,
            keychainService: EmptyKeychainService()
        )
    }

    private func makeViewModel(
        deviceService: DeviceScheduleCloudKitServicing,
        crewAccessImportsDirectory: URL
    ) -> AppViewModel {
        AppViewModel(
            syncService: NoopSyncService(),
            authService: NoopAuthService(),
            cacheService: InMemoryCacheService(),
            notificationService: NoopNotificationService(),
            crewAccessImportService: NoopImportService(),
            friendScheduleCloudKitService: NoopFriendCloudKitService(),
            gemsVerificationCloudKitService: NoopGEMSVerificationService(),
            deviceScheduleCloudKitService: deviceService,
            crewAccessImportCloudKitService: NoopCrewAccessImportCloudKitService(),
            keychainService: EmptyKeychainService(),
            crewAccessImportsDirectory: crewAccessImportsDirectory
        )
    }

    private func makeViewModel(
        importService: CrewAccessPDFImportServiceProtocol,
        importFingerprintLedger: ImportFingerprintLedger? = nil,
        tdhExportInboxCloudKitService: TDHExportInboxCloudKitService? = nil,
        crewAccessImportsDirectory: URL? = nil,
        tdhExportInboxCleanupStore: (any TDHExportInboxCleanupStoring)? = nil,
        tdhExportInboxDeleteClient: (any TDHExportInboxDeleting)? = nil,
        crewAccessImportCloudKitService: CrewAccessImportCloudKitServicing? = nil,
        friendScheduleCloudKitService: FriendScheduleCloudKitServicing = NoopFriendCloudKitService(),
        deviceScheduleCloudKitService: DeviceScheduleCloudKitServicing = FakeDeviceScheduleCloudKitService(),
        syncStateDefaults: UserDefaults? = nil,
        cacheService: ScheduleCacheServiceProtocol = InMemoryCacheService(),
        notificationService: NextReportNotificationServiceProtocol = NoopNotificationService(),
        importCommitVerificationFaultInjector: (@MainActor @Sendable (URL) throws -> Void)? = nil,
        inboxPostVerificationFaultInjector: (@MainActor @Sendable (URL) throws -> Void)? = nil,
        diagnostics: SyncDiagnosticsLog? = nil,
        flightCountdownCoordinator: FlightCountdownCoordinator = FlightCountdownCoordinator()
    ) -> AppViewModel {
        let disabledInboxService = TDHExportInboxCloudKitService(
            isFeatureEnabled: { false },
            now: { Date(timeIntervalSince1970: 0) },
            minimumScanInterval: 60,
            readZone: { .success(()) },
            readChanges: { _, _, _ in
                .success(
                    TDHExportInboxRecordZonePage(
                        modificationResultsByID: [:],
                        nextCursor: .test(0),
                        moreComing: false
                    )
                )
            },
            readRecords: { _, _ in .success([:]) }
        )
        return AppViewModel(
            syncService: NoopSyncService(),
            authService: NoopAuthService(),
            cacheService: cacheService,
            notificationService: notificationService,
            crewAccessImportService: importService,
            friendScheduleCloudKitService: friendScheduleCloudKitService,
            gemsVerificationCloudKitService: NoopGEMSVerificationService(),
            deviceScheduleCloudKitService: deviceScheduleCloudKitService,
            crewAccessImportCloudKitService: crewAccessImportCloudKitService
                ?? NoopCrewAccessImportCloudKitService(),
            tdhExportInboxCloudKitService: tdhExportInboxCloudKitService ?? disabledInboxService,
            tdhExportInboxCleanupStore: tdhExportInboxCleanupStore,
            tdhExportInboxDeleteClient: tdhExportInboxDeleteClient,
            keychainService: EmptyKeychainService(),
            syncStateDefaults: syncStateDefaults ?? UserDefaults(
                suiteName: "AppViewModelDeviceSyncTests.Incomplete.\(UUID().uuidString)"
            )!,
            externalOpenCoordinator: ExternalOpenImportCoordinator(dedupTTL: 30),
            importFingerprintLedger: importFingerprintLedger,
            importCommitVerificationFaultInjector: importCommitVerificationFaultInjector,
            inboxPostVerificationFaultInjector: inboxPostVerificationFaultInjector,
            flightCountdownCoordinator: flightCountdownCoordinator,
            crewAccessImportsDirectory: crewAccessImportsDirectory,
            diagnostics: diagnostics
        )
    }

    private func makeInboxCommitHarness(
        directory: URL,
        cleanupStore: any TDHExportInboxCleanupStoring,
        deleteClient: any TDHExportInboxDeleting,
        draft: CrewAccessImportDraft? = nil,
        ledger: ImportFingerprintLedger? = nil,
        syncStateDefaults: UserDefaults? = nil,
        cacheService: ScheduleCacheServiceProtocol = InMemoryCacheService(),
        notificationService: NextReportNotificationServiceProtocol = NoopNotificationService(),
        importCommitVerificationFaultInjector: (@MainActor @Sendable (URL) throws -> Void)? = nil,
        inboxPostVerificationFaultInjector: (@MainActor @Sendable (URL) throws -> Void)? = nil,
        diagnostics: SyncDiagnosticsLog? = nil,
        crewAccessImportCloudKitService: CrewAccessImportCloudKitServicing? = nil,
        flightCountdownCoordinator: FlightCountdownCoordinator = FlightCountdownCoordinator()
    ) -> InboxCommitHarness {
        let pdf = Data("%PDF-1.7\nsynthetic inbox durability\n%%EOF".utf8)
        let recordID = CKRecord.ID(
            recordName: TDHExportInboxValidator.recordName(for: pdf),
            zoneID: TDHExportInboxCloudKitContract.zoneID
        )
        let snapshot = TDHExportInboxRecordSnapshot(
            recordID: recordID,
            recordType: TDHExportInboxCloudKitContract.recordType,
            creationDate: Date(timeIntervalSince1970: 1),
            recordChangeTag: "durability-change-tag",
            byteCount: .int64(Int64(pdf.count)),
            protocolVersion: .int64(1),
            contentType: .string("application/pdf"),
            payload: .data(pdf)
        )
        let inboxService = TDHExportInboxCloudKitService(
            isFeatureEnabled: { true },
            now: { Date(timeIntervalSince1970: 2) },
            minimumScanInterval: 0,
            readZone: { .success(()) },
            readChanges: { _, _, _ in
                .success(TDHExportInboxRecordZonePage(
                    modificationResultsByID: [recordID: .success(snapshot)],
                    nextCursor: .test(0),
                    moreComing: false
                ))
            },
            readRecords: { _, _ in [recordID: .success(snapshot)].asSuccess }
        )
        let viewModel = makeViewModel(
            importService: FixedImportService(draft: draft ?? makeImportDraft(legCount: 2)),
            importFingerprintLedger: ledger,
            tdhExportInboxCloudKitService: inboxService,
            crewAccessImportsDirectory: directory,
            tdhExportInboxCleanupStore: cleanupStore,
            tdhExportInboxDeleteClient: deleteClient,
            crewAccessImportCloudKitService: crewAccessImportCloudKitService,
            syncStateDefaults: syncStateDefaults,
            cacheService: cacheService,
            notificationService: notificationService,
            importCommitVerificationFaultInjector: importCommitVerificationFaultInjector,
            inboxPostVerificationFaultInjector: inboxPostVerificationFaultInjector,
            diagnostics: diagnostics,
            flightCountdownCoordinator: flightCountdownCoordinator
        )
        setVerifiedIdentity(on: viewModel)
        return InboxCommitHarness(viewModel: viewModel, pdf: pdf)
    }

    private func importResult(
        browserViewModel: BrowserViewModel,
        data: Data,
        sourceFileName: String
    ) async -> CrewAccessPDFImportResult {
        await withCheckedContinuation { continuation in
            browserViewModel.handlePDFData(
                data,
                sourceFileName: sourceFileName,
                completion: { continuation.resume(returning: $0) }
            )
        }
    }

    private func makeImportDraft(legCount: Int) -> CrewAccessImportDraft {
        let legs = (0..<legCount).map { index in
            TripLeg(
                id: UUID(),
                payPeriod: "CA26-06-RETRY1",
                pairing: "RETRY1",
                leg: index + 1,
                flight: "10\(index)",
                depAirport: index.isMultiple(of: 2) ? "ANC" : "SDF",
                depLocal: "2026-06-02 00:00",
                arrAirport: index.isMultiple(of: 2) ? "SDF" : "ANC",
                arrLocal: "2026-06-02 02:00",
                depUTC: "2026-06-02T08:00:00Z",
                arrUTC: "2026-06-02T10:00:00Z",
                status: "SCH",
                block: "2:00"
            )
        }
        let items = legs.map { leg in
            CrewAccessTripItemJSON(
                sequence: leg.leg,
                depAirport: leg.depAirport,
                arrAirport: leg.arrAirport,
                deadhead: false,
                flight: leg.flight,
                startUtc: leg.depUTC ?? "",
                endUtc: leg.arrUTC ?? "",
                startLocalDisplay: leg.depLocal,
                endLocalDisplay: leg.arrLocal,
                originTz: "America/Anchorage",
                destinationTz: "America/Kentucky/Louisville",
                timeDerivation: "test",
                aircraft: "747",
                block: leg.block,
                stdUtc: leg.depUTC,
                staUtc: leg.arrUTC,
                atdUtc: nil,
                ataUtc: nil,
                tailNumber: nil
            )
        }
        let schedule = legCount == 0 ? nil : PayPeriodSchedule(
            id: "CA26-06-RETRY1",
            label: "CA26-06-RETRY1",
            tripCount: 1,
            legCount: legs.count,
            openTimeCount: 0,
            updatedAt: Date(),
            legs: legs,
            openTimeTrips: []
        )
        let json = legCount == 0 ? nil : CrewAccessTripJSON(
            schemaVersion: 2,
            source: "crewaccess-pdf",
            sourceVersion: "test",
            mappingVersion: "test",
            generatedAt: "2026-06-02T00:00:00Z",
            tripId: "RETRY1",
            tripInformationDate: "02Jun2026",
            creditTime: nil,
            tripDays: nil,
            tafb: nil,
            dutyTotals: [],
            hotelDetails: [],
            crew: [],
            items: items
        )
        return CrewAccessImportDraft(
            sourceFileName: "trip.pdf",
            tripId: "RETRY1",
            tripDate: "02Jun2026",
            parsedSchedule: schedule,
            jsonPayload: json,
            warnings: [],
            errors: [],
            rawExtractStats: RawExtractStats(pageCount: 1, characterCount: 500, lineCount: 20)
        )
    }

    private func makeActualOnlyImportDraft(
        tripID: String = "ACTUAL1",
        tripInformationDate: String = "14Sep2026",
        departure: String = "2026-09-14T18:00:00Z",
        arrival: String = "2026-09-14T22:00:00Z"
    ) -> CrewAccessImportDraft {
        CrewAccessImportDraft(
            sourceFileName: "\(tripID).pdf",
            tripId: tripID,
            tripDate: tripInformationDate,
            parsedSchedule: makeSchedule(
                id: "CA26-09-\(tripID)",
                pairing: tripID,
                depUTC: departure,
                arrUTC: arrival,
                legCount: 2
            ),
            jsonPayload: makeCrewAccessJSON(
                tripId: tripID,
                tripInformationDate: tripInformationDate,
                startUtc: departure,
                endUtc: arrival,
                itemCount: 2,
                schemaVersion: 2,
                hasScheduledTimes: false,
                atdUtc: departure,
                ataUtc: arrival
            ),
            warnings: [],
            errors: [],
            rawExtractStats: RawExtractStats(pageCount: 1, characterCount: 1, lineCount: 1)
        )
    }

    private func makeImportViewModel(
        schedule: PayPeriodSchedule,
        json: CrewAccessTripJSON,
        sourceFileName: String,
        syncStateDefaults: UserDefaults? = nil,
        externalOpenCoordinator: ExternalOpenImportCoordinator = .shared,
        importFingerprintLedger: ImportFingerprintLedger? = nil,
        replacementDerivedStateInvalidator: @escaping @Sendable () async throws -> Void = {}
    ) -> AppViewModel {
        let importService = FixedImportService(draft: CrewAccessImportDraft(
            sourceFileName: sourceFileName,
            tripId: json.tripId,
            tripDate: json.tripInformationDate,
            parsedSchedule: schedule,
            jsonPayload: json,
            warnings: [],
            errors: [],
            rawExtractStats: RawExtractStats(pageCount: 1, characterCount: 1, lineCount: 1)
        ))
        let resolvedSyncStateDefaults = syncStateDefaults ?? UserDefaults(
            suiteName: "AppViewModelDeviceSyncTests.Import.\(UUID().uuidString)"
        )!
        return AppViewModel(
            syncService: NoopSyncService(),
            authService: NoopAuthService(),
            cacheService: InMemoryCacheService(),
            notificationService: NoopNotificationService(),
            crewAccessImportService: importService,
            friendScheduleCloudKitService: NoopFriendCloudKitService(),
            gemsVerificationCloudKitService: NoopGEMSVerificationService(),
            deviceScheduleCloudKitService: FakeDeviceScheduleCloudKitService(),
            crewAccessImportCloudKitService: NoopCrewAccessImportCloudKitService(),
            keychainService: EmptyKeychainService(),
            syncStateDefaults: resolvedSyncStateDefaults,
            externalOpenCoordinator: externalOpenCoordinator,
            importFingerprintLedger: importFingerprintLedger,
            replacementDerivedStateInvalidator: replacementDerivedStateInvalidator
        )
    }

    private func makeSequentialImportContext(
        _ draftsByData: [Data: CrewAccessImportDraft]
    ) throws -> SequentialImportContext {
        let suiteName = "AppViewModelDeviceSyncTests.Sequential.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let ledger = ImportFingerprintLedger(defaults: defaults)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SequentialCrewAccessImports-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let viewModel = AppViewModel(
            syncService: NoopSyncService(),
            authService: NoopAuthService(),
            cacheService: InMemoryCacheService(),
            notificationService: NoopNotificationService(),
            crewAccessImportService: RoutedImportService(draftsByData: draftsByData),
            friendScheduleCloudKitService: NoopFriendCloudKitService(),
            gemsVerificationCloudKitService: NoopGEMSVerificationService(),
            deviceScheduleCloudKitService: FakeDeviceScheduleCloudKitService(),
            crewAccessImportCloudKitService: NoopCrewAccessImportCloudKitService(),
            keychainService: EmptyKeychainService(),
            syncStateDefaults: defaults,
            externalOpenCoordinator: ExternalOpenImportCoordinator(dedupTTL: 30),
            importFingerprintLedger: ledger,
            replacementDerivedStateInvalidator: {},
            crewAccessImportsDirectory: directory
        )
        setVerifiedIdentity(on: viewModel)
        return SequentialImportContext(
            viewModel: viewModel,
            ledger: ledger,
            defaults: defaults,
            defaultsSuiteName: suiteName,
            importsDirectory: directory
        )
    }

    private func cleanupSequentialImportContext(_ context: SequentialImportContext) {
        try? FileManager.default.removeItem(at: context.importsDirectory)
        context.defaults.removePersistentDomain(forName: context.defaultsSuiteName)
    }

    private func makeSequentialDraft(
        tripID: String,
        tripInformationDate: String,
        startUTC: String,
        endUTC: String
    ) -> CrewAccessImportDraft {
        let schedule = makeSchedule(
            id: "CA26-06-\(tripID)",
            pairing: tripID,
            depUTC: startUTC,
            arrUTC: endUTC,
            legCount: 2
        )
        let json = makeCrewAccessJSON(
            tripId: tripID,
            tripInformationDate: tripInformationDate,
            startUtc: startUTC,
            endUtc: endUTC,
            itemCount: 2
        )
        return CrewAccessImportDraft(
            sourceFileName: "\(tripID).pdf",
            tripId: tripID,
            tripDate: tripInformationDate,
            parsedSchedule: schedule,
            jsonPayload: json,
            warnings: [],
            errors: [],
            rawExtractStats: RawExtractStats(pageCount: 1, characterCount: 1, lineCount: 1)
        )
    }

    private func fingerprint(_ data: Data) -> String {
        "sha256:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private struct SequentialImportContext {
        let viewModel: AppViewModel
        let ledger: ImportFingerprintLedger
        let defaults: UserDefaults
        let defaultsSuiteName: String
        let importsDirectory: URL
    }

    private struct InboxCommitHarness {
        let viewModel: AppViewModel
        let pdf: Data
    }

    private func setVerifiedIdentity(on vm: AppViewModel, gemsID: String = "7793942") {
        let recordName = "_cloudkit_record_\(gemsID)"
        let identity = VerifiedIdentityProfile(
            cloudKitRecordName: recordName,
            name: "Test Pilot",
            gemsID: gemsID,
            domicile: "ANC",
            equipment: "737",
            seat: "CA",
            dateOfHire: "2000-01-01",
            isAdminEligible: false,
            adminPolicyFingerprint: nil,
            verifiedAt: Date()
        )
        vm.verifiedIdentity = identity
        vm.currentCloudKitRecordName = recordName
    }

    private func makeSchedule(id: String) -> PayPeriodSchedule {
        makeSchedule(
            id: id,
            pairing: id,
            depUTC: "2026-03-22T06:00:00Z",
            arrUTC: "2026-03-22T10:00:00Z"
        )
    }

    private func makeSchedule(
        id: String,
        pairing: String,
        depUTC: String,
        arrUTC: String,
        legCount: Int = 1
    ) -> PayPeriodSchedule {
        let legs = (0..<legCount).map { index in
            TripLeg(
                id: UUID(),
                payPeriod: "PP26-01",
                pairing: pairing,
                leg: index + 1,
                flight: "\(100 + index)",
                depAirport: index.isMultiple(of: 2) ? "ANC" : "SDF",
                depLocal: "2026-03-21T22:00:00",
                arrAirport: index.isMultiple(of: 2) ? "SDF" : "ANC",
                arrLocal: "2026-03-22T06:00:00",
                depUTC: depUTC,
                arrUTC: arrUTC,
                status: "SCH",
                block: "4:00",
                layoverStation: nil,
                layoverHotelName: nil,
                layoverDuration: nil,
                stdUTC: depUTC,
                staUTC: arrUTC,
                atdUTC: nil,
                ataUTC: nil
            )
        }
        return PayPeriodSchedule(
            id: id,
            label: id,
            tripCount: 1,
            legCount: legs.count,
            openTimeCount: 0,
            updatedAt: Date(),
            legs: legs,
            openTimeTrips: []
        )
    }

    private func makeCrewAccessJSON(
        tripId: String,
        tripInformationDate: String,
        startUtc: String,
        endUtc: String,
        itemCount: Int = 1,
        schemaVersion: Int = 1,
        hasScheduledTimes: Bool = true,
        atdUtc: String? = nil,
        ataUtc: String? = nil
    ) -> CrewAccessTripJSON {
        CrewAccessTripJSON(
            schemaVersion: schemaVersion,
            source: "crewaccess-pdf",
            sourceVersion: "test",
            mappingVersion: "test",
            generatedAt: "2026-05-22T00:00:00Z",
            tripId: tripId,
            tripInformationDate: tripInformationDate,
            creditTime: nil,
            tripDays: nil,
            tafb: nil,
            dutyTotals: [],
            hotelDetails: [],
            crew: [],
            items: (0..<itemCount).map { index in
                CrewAccessTripItemJSON(
                    sequence: index + 1,
                    depAirport: index.isMultiple(of: 2) ? "ANC" : "SDF",
                    arrAirport: index.isMultiple(of: 2) ? "SDF" : "ANC",
                    deadhead: false,
                    flight: "\(100 + index)",
                    startUtc: startUtc,
                    endUtc: endUtc,
                    startLocalDisplay: "2026-06-01 00:00",
                    endLocalDisplay: "2026-06-01 02:00",
                    originTz: "America/Anchorage",
                    destinationTz: "America/Kentucky/Louisville",
                    timeDerivation: "test",
                    aircraft: "747",
                    block: "2:00",
                    stdUtc: hasScheduledTimes ? startUtc : nil,
                    staUtc: hasScheduledTimes ? endUtc : nil,
                    atdUtc: atdUtc,
                    ataUtc: ataUtc,
                    tailNumber: nil
                )
            }
        )
    }

    private func writeCrewAccessJSON(_ payload: CrewAccessTripJSON, fileName: String? = nil) throws {
        let dir = try crewAccessImportDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName ?? "2026-06-01_\(payload.tripId).json")
        let data = try JSONEncoder().encode(payload)
        try data.write(to: url, options: .atomic)
    }

    private func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func crewAccessImportDirectory() throws -> URL {
        let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        return documents.appendingPathComponent("CrewAccessImports", isDirectory: true)
    }

    private func crewAccessImportJSONFiles() -> [URL] {
        guard let dir = try? crewAccessImportDirectory(),
              let urls = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        return urls.filter { $0.pathExtension.lowercased() == "json" }
    }

    private func crewAccessImportJSONFilesContainTripID(
        _ tripID: String,
        tripInformationDate: String? = nil
    ) -> Bool {
        crewAccessImportJSONFiles().contains { url in
            guard let data = try? Data(contentsOf: url),
                  let payload = try? JSONDecoder().decode(CrewAccessTripJSON.self, from: data)
            else {
                return false
            }
            let tripMatches = payload.tripId.caseInsensitiveCompare(tripID) == .orderedSame
            let dateMatches = tripInformationDate.map { payload.tripInformationDate == $0 } ?? true
            return tripMatches && dateMatches
        }
    }

    private func removeCrewAccessImportDirectory() throws {
        let dir = try crewAccessImportDirectory()
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    // MARK: - Legacy 12h notification migration

    /// The 12h reminder toggle was removed from Settings, but the scheduler kept reading
    /// `notification_12h_enabled`. Because the key was cleared only from `SettingsTabView.onAppear`,
    /// a user who upgraded with 12h enabled and never opened Settings kept receiving T-12h
    /// reminders with no in-app way to stop them.
    ///
    /// Settings is deliberately never involved in any of these tests — that is the whole point.
    func test_legacy12hPreferenceIsMigratedAtStartupWithoutOpeningSettings() {
        let defaults = makeNotificationDefaults()

        // 1. A user upgrading with the legacy reminder enabled, 48h on and 24h off.
        defaults.set(true, forKey: notification12hKey)
        defaults.set(true, forKey: notification48hKey)
        defaults.set(false, forKey: notification24hKey)

        // 2. Model-layer startup. 3. Settings is never opened.
        let vm = makeMinimalViewModel(syncStateDefaults: defaults)

        // 4. Resolved preferences never report the legacy threshold as enabled.
        let prefs = vm.notificationPreferences
        XCTAssertFalse(prefs.notify12h, "legacy 12h must never resolve as enabled")

        // 5. 48h and 24h keep their prior values.
        XCTAssertTrue(prefs.notify48h, "48h preference must be preserved")
        XCTAssertFalse(prefs.notify24h, "24h preference must be preserved")
        XCTAssertTrue(prefs.anyEnabled, "48h alone still means reminders are enabled")

        // 6. The legacy key is gone from storage.
        XCTAssertNil(
            defaults.object(forKey: notification12hKey),
            "startup migration must clear the legacy key"
        )
    }

    /// Even if the legacy key survives or reappears — a restored backup, or an older build still
    /// writing it — the resolver must not turn it back into a scheduled reminder.
    func test_legacy12hKeyReappearingAfterMigrationStillResolvesDisabled() {
        let defaults = makeNotificationDefaults()

        let vm = makeMinimalViewModel(syncStateDefaults: defaults)
        defaults.set(true, forKey: notification12hKey)

        XCTAssertFalse(
            vm.notificationPreferences.notify12h,
            "the resolver must ignore the legacy key, not merely have cleared it once"
        )
    }

    func test_notificationPreferencesUseProductDefaultsWhenKeysAreAbsent() {
        let defaults = makeNotificationDefaults()

        let prefs = makeMinimalViewModel(syncStateDefaults: defaults).notificationPreferences

        XCTAssertFalse(prefs.notify48h)
        XCTAssertTrue(prefs.notify24h)
        XCTAssertFalse(prefs.notify12h)
        XCTAssertTrue(prefs.anyEnabled)
    }

    func test_notificationPreferencesPreserveExplicitStoredFalseValues() {
        let defaults = makeNotificationDefaults()
        defaults.set(false, forKey: notification48hKey)
        defaults.set(false, forKey: notification24hKey)

        let prefs = makeMinimalViewModel(syncStateDefaults: defaults).notificationPreferences

        XCTAssertFalse(prefs.notify48h)
        XCTAssertFalse(prefs.notify24h)
        XCTAssertFalse(prefs.anyEnabled)
    }

    func test_notificationPreferencesPreserveExplicitStoredTrueValues() {
        let defaults = makeNotificationDefaults()
        defaults.set(true, forKey: notification48hKey)
        defaults.set(true, forKey: notification24hKey)

        let prefs = makeMinimalViewModel(syncStateDefaults: defaults).notificationPreferences

        XCTAssertTrue(prefs.notify48h)
        XCTAssertTrue(prefs.notify24h)
        XCTAssertFalse(prefs.notify12h)
        XCTAssertTrue(prefs.anyEnabled)
    }

    func test_authorizedRescheduleUsesProductDefaultsWhenKeysAreAbsent() async {
        let defaults = makeNotificationDefaults()
        let notifications = RecordingNotificationService()
        let vm = makeMinimalViewModel(
            notificationService: notifications,
            syncStateDefaults: defaults
        )

        await vm.updateNotificationPreferencesFromSettings(triggeredByEnablingToggle: false)

        let requests = await notifications.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.notify48h, false)
        XCTAssertEqual(requests.first?.notify24h, true)
        XCTAssertEqual(requests.first?.notify12h, false)
    }

#if DEBUG
    func test_notificationDiagnosticSeamCapturesSchedulingOriginWithoutChangingThresholds() async {
        let defaults = makeNotificationDefaults()
        defaults.set(true, forKey: notification48hKey)
        defaults.set(false, forKey: notification24hKey)
        let notifications = RecordingNotificationService()
        let vm = makeMinimalViewModel(
            notificationService: notifications,
            syncStateDefaults: defaults
        )

        await vm.updateNotificationPreferencesFromSettings(triggeredByEnablingToggle: false)

        let requests = await notifications.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.notify48h, true)
        XCTAssertEqual(requests.first?.notify24h, false)
        XCTAssertEqual(requests.first?.notify12h, false)
        XCTAssertEqual(
            requests.first?.diagnosticOrigin,
            "updateNotificationPreferencesFromSettings(triggeredByEnablingToggle:)"
        )
    }
#endif

    /// 7. An actual reschedule driven by the legacy preference must not request a T-12h threshold.
    func test_rescheduleFromLegacy12hPreferenceRequestsNoTwelveHourThreshold() async {
        let defaults = makeNotificationDefaults()

        defaults.set(true, forKey: notification12hKey)
        defaults.set(true, forKey: notification48hKey)
        defaults.set(false, forKey: notification24hKey)

        let notifications = RecordingNotificationService()
        let vm = makeMinimalViewModel(
            notificationService: notifications,
            syncStateDefaults: defaults
        )

        await vm.updateNotificationPreferencesFromSettings(triggeredByEnablingToggle: false)

        let requests = await notifications.requests
        XCTAssertFalse(requests.isEmpty, "precondition: a reschedule should have been attempted")
        for request in requests {
            XCTAssertFalse(request.notify12h, "no reschedule may request a T-12h reminder")
        }
        XCTAssertTrue(requests.contains { $0.notify48h }, "48h must still be scheduled")
    }

    /// With only the legacy preference set, nothing is enabled any more, so the reschedule must
    /// clear reminders rather than keep the subsystem armed on a preference with no UI.
    func test_legacy12hAloneNoLongerCountsAsAnyNotificationEnabled() async {
        let defaults = makeNotificationDefaults()

        defaults.set(true, forKey: notification12hKey)
        defaults.set(false, forKey: notification48hKey)
        defaults.set(false, forKey: notification24hKey)

        let notifications = RecordingNotificationService()
        let vm = makeMinimalViewModel(
            notificationService: notifications,
            syncStateDefaults: defaults
        )

        XCTAssertFalse(vm.notificationPreferences.anyEnabled)

        await vm.updateNotificationPreferencesFromSettings(triggeredByEnablingToggle: false)

        let requests = await notifications.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.notify48h, false)
        XCTAssertEqual(requests.first?.notify24h, false)
        XCTAssertEqual(requests.first?.notify12h, false)
    }

    private var notification12hKey: String { "notification_12h_enabled" }
    private var notification48hKey: String { "notification_48h_enabled" }
    private var notification24hKey: String { "notification_24h_enabled" }

    private func makeNotificationDefaults() -> UserDefaults {
        let suiteName = "AppViewModelDeviceSyncTests.notifications.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    // MARK: - Leg-history preservation through schedule-wide transforms (INV-012)

    /// Both of these transforms rebuild *every* leg of *every* schedule they touch, not just the
    /// legs they actually change. They used to do it with a hand-written memberwise `TripLeg(...)`
    /// that stopped at `ataUTC`, so each run silently erased Original Scheduled, all four
    /// observation timestamps, the aircraft type and the manually entered registration.
    ///
    /// `backfillMissingUTCInCachedSchedulesIfNeeded()` runs on every launch and persists its result
    /// to the cache, so the loss was durable and repeated.
    func test_scheduleWideTransformsPreserveLegHistoryAndRegistration() throws {
        let vm = makeMinimalViewModel()
        let schedule = PayPeriodSchedule(
            id: "CA26-08-A70393R",
            label: "CA26-08-A70393R",
            tripCount: 1,
            legCount: 1,
            openTimeCount: 0,
            updatedAt: Date(),
            legs: [Self.legWithFullHistory()],
            openTimeTrips: []
        )

        let backfilled = vm.backfillMissingUTC(in: [schedule]).schedules
        try Self.assertHistoryPreserved(in: backfilled, context: "backfillMissingUTC")

        let refreshed = vm.refreshScheduleTimezones([schedule])
        try Self.assertHistoryPreserved(in: refreshed, context: "refreshScheduleTimezones")
    }

    /// The backfill must not invent a Scheduled time. `depUTC` resolves Actual first, so the old
    /// `stdUTC: leg.stdUTC ?? depUTC` turned an Actual departure into a fabricated Scheduled one
    /// for legs whose schedule was never observed (a post-flight-only first import).
    func test_backfillDoesNotSynthesizeScheduledTimesFromActuals() throws {
        let vm = makeMinimalViewModel()
        var actualOnly = Self.legWithFullHistory()
        actualOnly.stdUTC = nil
        actualOnly.staUTC = nil
        actualOnly.originalSTDUTC = nil
        actualOnly.originalSTAUTC = nil
        actualOnly.scheduledDepartureObservedAtUTC = nil
        actualOnly.scheduledArrivalObservedAtUTC = nil

        let schedule = PayPeriodSchedule(
            id: "CA26-08-A70393R",
            label: "CA26-08-A70393R",
            tripCount: 1,
            legCount: 1,
            openTimeCount: 0,
            updatedAt: Date(),
            legs: [actualOnly],
            openTimeTrips: []
        )

        let result = vm.backfillMissingUTC(in: [schedule]).schedules
        let leg = try XCTUnwrap(result.first?.legs.first)

        XCTAssertNil(leg.stdUTC, "an unobserved Scheduled departure must stay unknown")
        XCTAssertNil(leg.staUTC, "an unobserved Scheduled arrival must stay unknown")
        XCTAssertNil(leg.originalSTDUTC)
        XCTAssertEqual(leg.atdUTC, "2026-08-05T23:45:00Z", "actuals are untouched")
        XCTAssertEqual(leg.aircraftRegistration, "N605UP")
    }

    private func makeMinimalViewModel(
        notificationService: NextReportNotificationServiceProtocol = NoopNotificationService(),
        syncStateDefaults: UserDefaults = .standard
    ) -> AppViewModel {
        AppViewModel(
            syncService: NoopSyncService(),
            authService: NoopAuthService(),
            cacheService: InMemoryCacheService(),
            notificationService: notificationService,
            crewAccessImportService: NoopImportService(),
            friendScheduleCloudKitService: NoopFriendCloudKitService(),
            gemsVerificationCloudKitService: NoopGEMSVerificationService(),
            deviceScheduleCloudKitService: FakeDeviceScheduleCloudKitService(),
            crewAccessImportCloudKitService: NoopCrewAccessImportCloudKitService(),
            keychainService: EmptyKeychainService(),
            syncStateDefaults: syncStateDefaults
        )
    }

    private static func assertHistoryPreserved(
        in schedules: [PayPeriodSchedule],
        context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let leg = try XCTUnwrap(schedules.first?.legs.first, file: file, line: line)
        XCTAssertEqual(leg.originalSTDUTC, "2026-08-05T23:20:00Z", "\(context): originalSTDUTC", file: file, line: line)
        XCTAssertEqual(leg.originalSTAUTC, "2026-08-06T04:30:00Z", "\(context): originalSTAUTC", file: file, line: line)
        XCTAssertEqual(leg.stdUTC, "2026-08-05T23:34:00Z", "\(context): stdUTC", file: file, line: line)
        XCTAssertEqual(leg.staUTC, "2026-08-06T04:36:00Z", "\(context): staUTC", file: file, line: line)
        XCTAssertEqual(leg.atdUTC, "2026-08-05T23:45:00Z", "\(context): atdUTC", file: file, line: line)
        XCTAssertEqual(leg.ataUTC, "2026-08-06T04:43:00Z", "\(context): ataUTC", file: file, line: line)
        XCTAssertEqual(
            leg.scheduledDepartureObservedAtUTC, "2026-08-05T18:42:00Z",
            "\(context): scheduled departure observation", file: file, line: line
        )
        XCTAssertEqual(
            leg.scheduledArrivalObservedAtUTC, "2026-08-05T18:42:00Z",
            "\(context): scheduled arrival observation", file: file, line: line
        )
        XCTAssertEqual(
            leg.actualDepartureObservedAtUTC, "2026-08-09T02:15:00Z",
            "\(context): actual departure observation", file: file, line: line
        )
        XCTAssertEqual(
            leg.actualArrivalObservedAtUTC, "2026-08-09T02:15:00Z",
            "\(context): actual arrival observation", file: file, line: line
        )
        XCTAssertEqual(leg.aircraftType, "B748", "\(context): aircraft type", file: file, line: line)
        XCTAssertEqual(
            leg.aircraftRegistration, "N605UP",
            "\(context): manual registration", file: file, line: line
        )
        XCTAssertEqual(leg.layoverHotelName, "Original Hotel", "\(context): hotel", file: file, line: line)
    }

    private static func legWithFullHistory() -> TripLeg {
        TripLeg(
            id: UUID(uuidString: "11111111-2222-3333-4444-555555555555") ?? UUID(),
            payPeriod: "CA26-08-A70393R",
            pairing: "A70393R",
            leg: 1,
            flight: "5X059",
            depAirport: "ANC",
            depLocal: "2026-08-05 15:45",
            arrAirport: "ONT",
            arrLocal: "2026-08-05 21:43",
            depUTC: "2026-08-05T23:45:00Z",
            arrUTC: "2026-08-06T04:43:00Z",
            status: "-",
            block: "04:58",
            layoverStation: "ONT",
            layoverHotelName: "Original Hotel",
            layoverDuration: "18:00",
            stdUTC: "2026-08-05T23:34:00Z",
            staUTC: "2026-08-06T04:36:00Z",
            atdUTC: "2026-08-05T23:45:00Z",
            ataUTC: "2026-08-06T04:43:00Z",
            originalSTDUTC: "2026-08-05T23:20:00Z",
            originalSTAUTC: "2026-08-06T04:30:00Z",
            scheduledDepartureObservedAtUTC: "2026-08-05T18:42:00Z",
            scheduledArrivalObservedAtUTC: "2026-08-05T18:42:00Z",
            actualDepartureObservedAtUTC: "2026-08-09T02:15:00Z",
            actualArrivalObservedAtUTC: "2026-08-09T02:15:00Z",
            aircraftType: "B748",
            aircraftRegistration: "N605UP"
        )
    }
}

// MARK: - Fake DeviceScheduleCloudKitService

private actor FakeDeviceScheduleCloudKitService: DeviceScheduleCloudKitServicing {
    private(set) var uploadCallCount = 0
    private(set) var fetchCallCount = 0
    private(set) var lastUploadedSchedules: [PayPeriodSchedule]?
    private var snapshot: DeviceScheduleSnapshot?
    private var shouldFailFetch = false

    func setSnapshot(_ s: DeviceScheduleSnapshot) { snapshot = s }
    func setShouldFailFetch(_ value: Bool) { shouldFailFetch = value }

    func uploadDeviceSchedule(
        gemsID: String,
        cloudKitRecordName: String,
        schedules: [PayPeriodSchedule],
        deviceID: String,
        source: DeviceScheduleSyncSource
    ) async throws {
        uploadCallCount += 1
        lastUploadedSchedules = schedules
    }

    func fetchDeviceSchedule(gemsID: String) async throws -> DeviceScheduleSnapshot? {
        fetchCallCount += 1
        if shouldFailFetch {
            throw TestSyncFailure.expected
        }
        return snapshot
    }
}

private enum TestSyncFailure: Error {
    case expected
}

// MARK: - Noop service stubs

private struct NoopSyncService: TripBoardSyncServiceProtocol {
    func sync(cookies: [HTTPCookie]) async throws -> [PayPeriodSchedule] { [] }
}

private struct NoopAuthService: TripBoardAuthServiceProtocol {
    func loadPersistedCookies() -> [HTTPCookie] { [] }
    func persistCookies(_ cookies: [HTTPCookie]) throws {}
    func clearPersistedCookies() throws {}
    func isAuthenticated(url: URL?, cookies: [HTTPCookie]) -> Bool { false }
    @MainActor func currentWebKitCookies() async -> [HTTPCookie] { [] }
    @MainActor func clearWebKitCookies() async {}
}

private final class InMemoryCacheService: ScheduleCacheServiceProtocol {
    private var stored: ScheduleCacheSnapshotV2?
    func load() -> ScheduleCacheSnapshotV2? { stored }
    func save(_ snapshot: ScheduleCacheSnapshotV2) throws { stored = snapshot }
    func clear() { stored = nil }
}

private final class CountingCacheService: ScheduleCacheServiceProtocol {
    private(set) var saveCount = 0
    private var stored: ScheduleCacheSnapshotV2?

    func load() -> ScheduleCacheSnapshotV2? { stored }
    func save(_ snapshot: ScheduleCacheSnapshotV2) throws {
        saveCount += 1
        stored = snapshot
    }
    func clear() { stored = nil }
}

private struct NoopNotificationService: NextReportNotificationServiceProtocol {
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

/// Authorized notification service that records every reschedule request, so a test can assert on
/// the thresholds the view model actually asked for.
private actor RecordingNotificationService: NextReportNotificationServiceProtocol {
    struct Request: Sendable {
        let notify48h: Bool
        let notify24h: Bool
        let notify12h: Bool
        let diagnosticOrigin: String?
    }

    private(set) var requests: [Request] = []

    func authorizationStatus() async -> UNAuthorizationStatus { .authorized }
    func requestAuthorization() async throws -> Bool { true }
    func invalidateNextReportNotifications() async {}

    func reschedule(
        schedules: [PayPeriodSchedule],
        notify48h: Bool,
        notify24h: Bool,
        notify12h: Bool
    ) async -> NotificationRescheduleResult {
        requests.append(Request(
            notify48h: notify48h,
            notify24h: notify24h,
            notify12h: notify12h,
            diagnosticOrigin: nil
        ))
        return NotificationRescheduleResult(requested: 0, scheduled: 0, failed: 0)
    }
}

#if DEBUG
extension RecordingNotificationService: NextReportNotificationDiagnosticScheduling {
    func invalidateNextReportNotifications(diagnosticOrigin: String) async {}

    func reschedule(
        schedules: [PayPeriodSchedule],
        notify48h: Bool,
        notify24h: Bool,
        notify12h: Bool,
        diagnosticOrigin: String
    ) async -> NotificationRescheduleResult {
        requests.append(Request(
            notify48h: notify48h,
            notify24h: notify24h,
            notify12h: notify12h,
            diagnosticOrigin: diagnosticOrigin
        ))
        return NotificationRescheduleResult(requested: 0, scheduled: 0, failed: 0)
    }
}
#endif

private struct NoopImportService: CrewAccessPDFImportServiceProtocol {
    func analyzeTrip(pdfData: Data, sourceFileName: String?) -> CrewAccessImportDraft {
        CrewAccessImportDraft(
            sourceFileName: nil,
            tripId: "",
            tripDate: "",
            parsedSchedule: nil,
            jsonPayload: nil,
            warnings: [],
            errors: [],
            rawExtractStats: RawExtractStats(pageCount: 0, characterCount: 0, lineCount: 0)
        )
    }
}

private actor TDHExportInboxRefreshCounter {
    private var count = 0

    func increment() {
        count += 1
    }

    func value() -> Int {
        count
    }
}

private actor InboxCleanupMemoryStore: TDHExportInboxCleanupStoring {
    private var values: [TDHExportInboxCleanupEntry]
    private let events: InboxCleanupEventRecorder?

    init(
        entries: [TDHExportInboxCleanupEntry] = [],
        events: InboxCleanupEventRecorder? = nil
    ) {
        values = entries
        self.events = events
    }

    func entries() -> [TDHExportInboxCleanupEntry] { values }
    func insert(_ entry: TDHExportInboxCleanupEntry) {
        events?.append("journal")
        if !values.contains(entry) { values.append(entry) }
    }
    func remove(_ entry: TDHExportInboxCleanupEntry) { values.removeAll { $0 == entry } }
}

private enum InboxCommitInjectedError: Error {
    case crash
    case journalWrite
}

private actor FailingInboxCleanupStore: TDHExportInboxCleanupStoring {
    func entries() -> [TDHExportInboxCleanupEntry] { [] }
    func insert(_ entry: TDHExportInboxCleanupEntry) throws {
        throw InboxCommitInjectedError.journalWrite
    }
    func remove(_ entry: TDHExportInboxCleanupEntry) {}
}

private actor SuspendedFailingInboxCleanupStore: TDHExportInboxCleanupStoring {
    private let onInsert: @Sendable () -> Void
    private var insertion: CheckedContinuation<Void, Never>?
    private var failureRequested = false

    init(onInsert: @escaping @Sendable () -> Void) {
        self.onInsert = onInsert
    }

    func entries() -> [TDHExportInboxCleanupEntry] { [] }
    func insert(_ entry: TDHExportInboxCleanupEntry) async throws {
        await withCheckedContinuation { continuation in
            if failureRequested {
                continuation.resume()
            } else {
                insertion = continuation
            }
            onInsert()
        }
        throw InboxCommitInjectedError.journalWrite
    }
    func remove(_ entry: TDHExportInboxCleanupEntry) {}
    func failInsertion() {
        failureRequested = true
        insertion?.resume()
        insertion = nil
    }
}

private actor SuspendedReplayImportService: CrewAccessImportCloudKitServicing {
    private let onFetch: @Sendable () -> Void
    private let onFetchCompleted: @Sendable () -> Void
    private var fetches = 0
    private var fetch: CheckedContinuation<Void, Never>?
    private var fetchReleased = false

    init(
        onFetch: @escaping @Sendable () -> Void,
        onFetchCompleted: @escaping @Sendable () -> Void
    ) {
        self.onFetch = onFetch
        self.onFetchCompleted = onFetchCompleted
    }

    func uploadImportFile(
        gemsID: String, fileName: String, jsonData: Data,
        tripInformationDate: String?, firstDepartureUTC: String?
    ) {}
    func tombstoneImportFile(gemsID: String, fileName: String) {}
    func fetchImportFiles(gemsID: String) async -> [CrewAccessImportCloudKitRecord] {
        fetches += 1
        await withCheckedContinuation { continuation in
            if fetchReleased {
                continuation.resume()
            } else {
                fetch = continuation
            }
            onFetch()
        }
        onFetchCompleted()
        return []
    }
    func fetchCount() -> Int { fetches }
    func completeFetch() {
        fetchReleased = true
        fetch?.resume()
        fetch = nil
    }
}

private final class InboxCleanupEventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    func append(_ value: String) {
        lock.lock()
        recorded.append(value)
        lock.unlock()
    }

    func values() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}

private final class OneShotInboxCommitFault: @unchecked Sendable {
    private let lock = NSLock()
    private var armed = true

    func throwOnce() throws {
        lock.lock()
        defer { lock.unlock() }
        if armed {
            armed = false
            throw InboxCommitInjectedError.crash
        }
    }
}

private actor InboxDeleteSpy: TDHExportInboxDeleting {
    private let digest: String?
    private var outcomes: [TDHExportInboxDeleteOutcome]
    private var calls = 0
    private let events: InboxCleanupEventRecorder?

    init(
        digest: String?,
        outcomes: [TDHExportInboxDeleteOutcome],
        events: InboxCleanupEventRecorder? = nil
    ) {
        self.digest = digest
        self.outcomes = outcomes
        self.events = events
    }

    func currentAccountIdentityDigest() -> String? { digest }

    func delete(_ entry: TDHExportInboxCleanupEntry) -> TDHExportInboxDeleteOutcome {
        calls += 1
        events?.append("delete")
        return outcomes.isEmpty ? .failed(code: "missing_outcome") : outcomes.removeFirst()
    }

    func callCount() -> Int { calls }
}

private actor BlockingInboxDeleteSpy: TDHExportInboxDeleting {
    private let digest: String?
    private let outcome: TDHExportInboxDeleteOutcome
    private var calls = 0
    private var started = false
    private var released = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    init(digest: String?, outcome: TDHExportInboxDeleteOutcome) {
        self.digest = digest
        self.outcome = outcome
    }

    func currentAccountIdentityDigest() -> String? { digest }

    func delete(_ entry: TDHExportInboxCleanupEntry) async -> TDHExportInboxDeleteOutcome {
        calls += 1
        started = true
        let waiters = startWaiters
        startWaiters.removeAll()
        waiters.forEach { $0.resume() }
        if !released {
            await withCheckedContinuation { continuation in
                releaseWaiters.append(continuation)
            }
        }
        return outcome
    }

    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { continuation in
            startWaiters.append(continuation)
        }
    }

    func release() {
        released = true
        let waiters = releaseWaiters
        releaseWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    func callCount() -> Int { calls }
}

private actor SharedInboxDeleteClient: TDHExportInboxDeleting {
    private let digest: String
    private var deleted = false
    private var recordedOutcomes: [TDHExportInboxDeleteOutcome] = []

    init(digest: String) {
        self.digest = digest
    }

    func currentAccountIdentityDigest() -> String? { digest }

    func delete(_ entry: TDHExportInboxCleanupEntry) -> TDHExportInboxDeleteOutcome {
        let outcome: TDHExportInboxDeleteOutcome = deleted ? .alreadyGone : .deleted
        deleted = true
        recordedOutcomes.append(outcome)
        return outcome
    }

    func outcomes() -> [TDHExportInboxDeleteOutcome] { recordedOutcomes }
}

private extension Dictionary where Key == CKRecord.ID, Value == TDHExportInboxSnapshotResult {
    var asSuccess: Result<Self, TDHExportInboxCloudKitFailure> { .success(self) }
}

private actor RecordingCrewAccessImportCloudKitService: CrewAccessImportCloudKitServicing {
    private var uploads = 0
    private var tombstones = 0

    func uploadImportFile(
        gemsID: String,
        fileName: String,
        jsonData: Data,
        tripInformationDate: String?,
        firstDepartureUTC: String?
    ) { uploads += 1 }

    func fetchImportFiles(gemsID: String) -> [CrewAccessImportCloudKitRecord] { [] }
    func tombstoneImportFile(gemsID: String, fileName: String) { tombstones += 1 }
    func uploadCount() -> Int { uploads }
    func tombstoneCount() -> Int { tombstones }
}

private struct FixedImportService: CrewAccessPDFImportServiceProtocol {
    let draft: CrewAccessImportDraft

    func analyzeTrip(pdfData: Data, sourceFileName: String?) -> CrewAccessImportDraft {
        draft
    }
}

private struct RoutedImportService: CrewAccessPDFImportServiceProtocol {
    let draftsByData: [Data: CrewAccessImportDraft]

    func analyzeTrip(pdfData: Data, sourceFileName: String?) -> CrewAccessImportDraft {
        guard let draft = draftsByData[pdfData] else {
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
                    remediation: "Add the payload to the routed test fixture."
                )],
                rawExtractStats: RawExtractStats(pageCount: 0, characterCount: 0, lineCount: 0)
            )
        }
        return draft
    }
}

private final class SequencedDraftImportService: CrewAccessPDFImportServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private let drafts: [CrewAccessImportDraft]
    private var nextIndex = 0

    init(drafts: [CrewAccessImportDraft]) {
        precondition(!drafts.isEmpty)
        self.drafts = drafts
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return nextIndex
    }

    func analyzeTrip(pdfData: Data, sourceFileName: String?) -> CrewAccessImportDraft {
        lock.lock()
        defer { lock.unlock() }
        let index = min(nextIndex, drafts.count - 1)
        nextIndex += 1
        return drafts[index]
    }
}

private struct NoopFriendCloudKitService: FriendScheduleCloudKitServicing {
    func uploadSchedule(gemsID: String, cloudKitRecordName: String, schedules: [PayPeriodSchedule]) async throws {}
    func uploadScheduleSnapshot(gemsID: String, ownerDisplayName: String, crewAccessTrips: [CrewAccessTripJSON]) async throws {}
    func requestFriend(myGEMSID: String, friendGEMSID: String, friendResetAt: Date?) async throws -> FriendScheduleCloudKitLink {
        FriendScheduleCloudKitLink(friendGEMSID: friendGEMSID, isAccepted: false, linkedAt: nil, requestedAt: nil)
    }
    func cancelFriendRequest(myGEMSID: String, friendGEMSID: String) async throws {}
    func deleteSharedScheduleData(gemsID: String) async throws {}
    func deleteFriendSharingData(gemsID: String) async throws {}
    func refreshConnections(myGEMSID: String, connections: [FriendConnection], friendResetAt: Date?) async throws -> FriendConnectionRefreshResult { FriendConnectionRefreshResult(connections: connections) }
}

private actor RecordingFriendCloudKitService: FriendScheduleCloudKitServicing {
    private var sharedUploads = 0
    private var webUploads = 0

    func uploadSchedule(
        gemsID: String,
        cloudKitRecordName: String,
        schedules: [PayPeriodSchedule]
    ) async throws {
        sharedUploads += 1
    }

    func uploadScheduleSnapshot(
        gemsID: String,
        ownerDisplayName: String,
        crewAccessTrips: [CrewAccessTripJSON]
    ) async throws {
        webUploads += 1
    }

    func requestFriend(
        myGEMSID: String,
        friendGEMSID: String,
        friendResetAt: Date?
    ) async throws -> FriendScheduleCloudKitLink {
        FriendScheduleCloudKitLink(
            friendGEMSID: friendGEMSID,
            isAccepted: false,
            linkedAt: nil,
            requestedAt: nil
        )
    }

    func cancelFriendRequest(myGEMSID: String, friendGEMSID: String) async throws {}
    func deleteSharedScheduleData(gemsID: String) async throws {}
    func deleteFriendSharingData(gemsID: String) async throws {}
    func refreshConnections(
        myGEMSID: String,
        connections: [FriendConnection],
        friendResetAt: Date?
    ) async throws -> FriendConnectionRefreshResult {
        FriendConnectionRefreshResult(connections: connections)
    }

    func counts() -> (shared: Int, web: Int) {
        (sharedUploads, webUploads)
    }
}

private struct NoopGEMSVerificationService: GEMSVerificationCloudKitServicing {
    func uploadVerificationRecords(
        _ records: [GEMSVerificationImportRecord],
        progress: (@MainActor @Sendable (Int, Int) -> Void)?
    ) async throws -> Int { 0 }
    func verify(gemsID: String, dateOfBirth: String) async throws -> GEMSVerificationResult? { nil }
    func recordVerifiedUser(gemsID: String) async throws {}
    func fetchVerifiedUsers() async throws -> [VerifiedAppUser] { [] }
}

private struct NoopCrewAccessImportCloudKitService: CrewAccessImportCloudKitServicing {
    func uploadImportFile(
        gemsID: String,
        fileName: String,
        jsonData: Data,
        tripInformationDate: String?,
        firstDepartureUTC: String?
    ) async throws {}

    func fetchImportFiles(gemsID: String) async throws -> [CrewAccessImportCloudKitRecord] { [] }

    func tombstoneImportFile(gemsID: String, fileName: String) async throws {}
}

private struct FailingCrewAccessImportCloudKitService: CrewAccessImportCloudKitServicing {
    func uploadImportFile(
        gemsID: String,
        fileName: String,
        jsonData: Data,
        tripInformationDate: String?,
        firstDepartureUTC: String?
    ) async throws {}

    func fetchImportFiles(gemsID: String) async throws -> [CrewAccessImportCloudKitRecord] {
        throw TestSyncFailure.expected
    }

    func tombstoneImportFile(gemsID: String, fileName: String) async throws {}
}

private final class EmptyKeychainService: KeychainServiceProtocol {
    func save(data: Data, account: String) throws {}
    func load(account: String) throws -> Data? { nil }
    func delete(account: String) throws {}
}

private actor CapturingCrewAccessImportCloudKitService: CrewAccessImportCloudKitServicing {
    private(set) var uploadedFileNames: [String] = []

    func uploadImportFile(
        gemsID: String,
        fileName: String,
        jsonData: Data,
        tripInformationDate: String?,
        firstDepartureUTC: String?
    ) async throws {
        uploadedFileNames.append(fileName)
    }

    func fetchImportFiles(gemsID: String) async throws -> [CrewAccessImportCloudKitRecord] {
        []
    }

    func tombstoneImportFile(gemsID: String, fileName: String) async throws {}
}

private actor StatefulCrewAccessImportCloudKitService: CrewAccessImportCloudKitServicing {
    private var records: [CrewAccessImportCloudKitRecord]
    private(set) var uploadedFileNames: [String] = []
    private(set) var tombstonedFileNames: [String] = []

    init(records: [CrewAccessImportCloudKitRecord]) {
        self.records = records
    }

    func uploadImportFile(
        gemsID: String,
        fileName: String,
        jsonData: Data,
        tripInformationDate: String?,
        firstDepartureUTC: String?
    ) async throws {
        uploadedFileNames.append(fileName)
    }

    func fetchImportFiles(gemsID: String) async throws -> [CrewAccessImportCloudKitRecord] {
        records
    }

    func tombstoneImportFile(gemsID: String, fileName: String) async throws {
        tombstonedFileNames.append(fileName)
    }
}

private actor SuspendedInboxAccountLookup: TDHExportInboxDeleting {
    private let digest: String
    private let onLookup: @Sendable () -> Void
    private var isHeld = false
    private var wasReleased = false
    private var releasedDigest: String?
    private var continuation: CheckedContinuation<String?, Never>?

    init(digest: String, onLookup: @escaping @Sendable () -> Void) {
        self.digest = digest
        self.onLookup = onLookup
    }

    func holdNextLookup() { isHeld = true }

    func currentAccountIdentityDigest() async -> String? {
        guard isHeld else { return digest }
        isHeld = false
        onLookup()
        if wasReleased { return releasedDigest }
        return await withCheckedContinuation { continuation = $0 }
    }

    func releaseLookup(returning value: String?) {
        wasReleased = true
        releasedDigest = value
        continuation?.resume(returning: value)
        continuation = nil
    }

    func delete(_ entry: TDHExportInboxCleanupEntry) async -> TDHExportInboxDeleteOutcome { .deleted }
}

private actor SuspendedInboxJournal: TDHExportInboxCleanupStoring {
    private let shouldFail: Bool
    private let onInsert: @Sendable () -> Void
    private var values: [TDHExportInboxCleanupEntry] = []
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?

    init(shouldFail: Bool, onInsert: @escaping @Sendable () -> Void) {
        self.shouldFail = shouldFail
        self.onInsert = onInsert
    }

    func entries() -> [TDHExportInboxCleanupEntry] { values }
    func insert(_ entry: TDHExportInboxCleanupEntry) async throws {
        await withCheckedContinuation { continuation in
            if released { continuation.resume() } else { self.continuation = continuation }
            onInsert()
        }
        if shouldFail { throw InboxCommitInjectedError.journalWrite }
        values.append(entry)
    }
    func remove(_ entry: TDHExportInboxCleanupEntry) { values.removeAll { $0 == entry } }
    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

private actor InboxWidgetSnapshotSpy: FlightCountdownSnapshotClient {
    private let onReload: @Sendable () -> Void
    private var snapshots: [HomeWidgetScheduleSnapshot?] = []
    private var reloads = 0

    init(onReload: @escaping @Sendable () -> Void) { self.onReload = onReload }
    func persist(_ snapshot: FlightCountdownSnapshot?) async {}
    func persistHomeWidgetSchedule(_ snapshot: HomeWidgetScheduleSnapshot?) async { snapshots.append(snapshot) }
    func reloadWidgets() async { reloads += 1; onReload() }
    func publicationCounts() -> (persisted: Int, reloaded: Int) { (snapshots.count, reloads) }
    func lastSnapshot() -> HomeWidgetScheduleSnapshot? { snapshots.last ?? nil }
}
