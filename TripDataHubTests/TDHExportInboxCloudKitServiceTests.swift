import CloudKit
import XCTest
@testable import TripDataHub

private actor TDHExportInboxReadHarness {
    var zoneResults: [Result<Void, TDHExportInboxCloudKitFailure>] = []
    var changeResults: [Result<TDHExportInboxRecordZonePage, TDHExportInboxCloudKitFailure>] = []
    var recordsByID: [CKRecord.ID: TDHExportInboxSnapshotResult] = [:]

    private(set) var zoneReadCount = 0
    private(set) var receivedCursorIndexes: [Int?] = []
    private(set) var discoveryDesiredKeys: [[CKRecord.FieldKey]] = []
    private(set) var payloadDesiredKeys: [[CKRecord.FieldKey]] = []
    private(set) var fetchedRecordIDs: [[CKRecord.ID]] = []
    private var blockedZoneReadCount = 0
    private var blockedZoneReadContinuations: [CheckedContinuation<Void, Never>] = []
    private var zoneReadCountWaiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func enqueueZoneResult(_ result: Result<Void, TDHExportInboxCloudKitFailure>) {
        zoneResults.append(result)
    }

    func enqueueChangeResult(
        _ result: Result<TDHExportInboxRecordZonePage, TDHExportInboxCloudKitFailure>
    ) {
        changeResults.append(result)
    }

    func setRecordResults(_ values: [CKRecord.ID: TDHExportInboxSnapshotResult]) {
        recordsByID = values
    }

    func observations() -> (
        zoneReadCount: Int,
        receivedCursorIndexes: [Int?],
        discoveryDesiredKeys: [[CKRecord.FieldKey]],
        payloadDesiredKeys: [[CKRecord.FieldKey]],
        fetchedRecordIDs: [[CKRecord.ID]]
    ) {
        (
            zoneReadCount,
            receivedCursorIndexes,
            discoveryDesiredKeys,
            payloadDesiredKeys,
            fetchedRecordIDs
        )
    }

    func blockNextZoneReads(_ count: Int) {
        blockedZoneReadCount += count
    }

    func waitUntilZoneReadCount(_ target: Int) async {
        guard zoneReadCount < target else { return }
        await withCheckedContinuation { continuation in
            zoneReadCountWaiters.append((target, continuation))
        }
    }

    func releaseOneZoneRead() {
        guard !blockedZoneReadContinuations.isEmpty else { return }
        blockedZoneReadContinuations.removeFirst().resume()
    }

    func readZone() async -> Result<Void, TDHExportInboxCloudKitFailure> {
        zoneReadCount += 1
        let readyWaiters = zoneReadCountWaiters.filter { zoneReadCount >= $0.target }
        zoneReadCountWaiters.removeAll { zoneReadCount >= $0.target }
        readyWaiters.forEach { $0.continuation.resume() }
        if blockedZoneReadCount > 0 {
            blockedZoneReadCount -= 1
            await withCheckedContinuation { continuation in
                blockedZoneReadContinuations.append(continuation)
            }
        }
        return zoneResults.isEmpty ? .success(()) : zoneResults.removeFirst()
    }

    func readChanges(
        cursor: TDHExportInboxScanCursor?,
        desiredKeys: [CKRecord.FieldKey],
        resultsLimit: Int
    ) -> Result<TDHExportInboxRecordZonePage, TDHExportInboxCloudKitFailure> {
        switch cursor {
        case .none:
            receivedCursorIndexes.append(nil)
        case .test(let index):
            receivedCursorIndexes.append(index)
        case .cloudKit:
            receivedCursorIndexes.append(-1)
        }
        discoveryDesiredKeys.append(desiredKeys)
        if changeResults.isEmpty {
            return .success(
                TDHExportInboxRecordZonePage(
                    modificationResultsByID: [:],
                    nextCursor: .test(0),
                    moreComing: false
                )
            )
        }
        return changeResults.removeFirst()
    }

    func readRecords(
        recordIDs: [CKRecord.ID],
        desiredKeys: [CKRecord.FieldKey]
    ) -> Result<[CKRecord.ID: TDHExportInboxSnapshotResult], TDHExportInboxCloudKitFailure> {
        fetchedRecordIDs.append(recordIDs)
        payloadDesiredKeys.append(desiredKeys)
        return .success(recordsByID.filter { recordIDs.contains($0.key) })
    }
}

@MainActor
final class TDHExportInboxCloudKitServiceTests: XCTestCase {
    func testFeatureGateStopsBeforeAnyCloudKitRead() async {
        let harness = TDHExportInboxReadHarness()
        let service = makeService(harness: harness, enabled: false)

        let outcome = await refresh(service)
        let observations = await harness.observations()

        XCTAssertEqual(outcome, .disabled)
        XCTAssertEqual(observations.zoneReadCount, 0)
    }

    func testPaginationStartsWithNilAndUsesReturnedCursorWithoutPayloadDiscovery() async {
        let harness = TDHExportInboxReadHarness()
        let payload = validPDF("page-two")
        let metadata = snapshot(payload: payload, creationDate: 20, includesPayload: false)
        await harness.enqueueChangeResult(
            .success(
                TDHExportInboxRecordZonePage(
                    modificationResultsByID: [:],
                    nextCursor: .test(7),
                    moreComing: true
                )
            )
        )
        await harness.enqueueChangeResult(
            .success(
                TDHExportInboxRecordZonePage(
                    modificationResultsByID: [metadata.recordID: .success(metadata)],
                    nextCursor: .test(8),
                    moreComing: false
                )
            )
        )
        await harness.setRecordResults([
            metadata.recordID: .success(snapshot(payload: payload, creationDate: 20))
        ])
        let service = makeService(harness: harness)

        let outcome = await refresh(service)
        let observations = await harness.observations()

        XCTAssertEqual(outcome, .previewReady)
        XCTAssertEqual(observations.receivedCursorIndexes, [nil, 7])
        let discoveryKeys = observations.discoveryDesiredKeys
        XCTAssertEqual(discoveryKeys.count, 2)
        for keys in discoveryKeys {
            XCTAssertEqual(
                Set(keys),
                Set([
                    TDHExportInboxCloudKitContract.Field.byteCount,
                    TDHExportInboxCloudKitContract.Field.protocolVersion,
                    TDHExportInboxCloudKitContract.Field.contentType
                ])
            )
            XCTAssertFalse(keys.contains(TDHExportInboxCloudKitContract.Field.payload))
        }
        let payloadKeys = try! XCTUnwrap(observations.payloadDesiredKeys.first)
        XCTAssertEqual(
            Set(payloadKeys),
            Set([
                TDHExportInboxCloudKitContract.Field.payload,
                TDHExportInboxCloudKitContract.Field.byteCount,
                TDHExportInboxCloudKitContract.Field.protocolVersion,
                TDHExportInboxCloudKitContract.Field.contentType
            ])
        )
    }

    func testUnsupportedFutureOldestDoesNotBlockValidCandidate() async {
        await assertIneligibleOldestDoesNotBlockValidCandidate(
            changedField: { snapshot in
                snapshot.replacingProtocolVersion(.int64(2))
            }
        )
    }

    func testOversizedOldestDoesNotBlockValidCandidate() async {
        await assertIneligibleOldestDoesNotBlockValidCandidate(
            changedField: { snapshot in
                snapshot.replacingByteCount(.int64(TDHExportInboxValidator.maxReaderBytes + 1))
            }
        )
    }

    func testMalformedOldestDoesNotBlockValidCandidate() async {
        await assertIneligibleOldestDoesNotBlockValidCandidate(
            changedField: { snapshot in
                snapshot.replacingContentType(.string("text/plain"))
            }
        )
    }

    func testIneligibleCategoryCountsAreReported() async {
        let harness = TDHExportInboxReadHarness()
        let payloads = [validPDF("bad"), validPDF("future"), validPDF("large")]
        let malformed = snapshot(payload: payloads[0], creationDate: 1, includesPayload: false)
            .replacingContentType(.string("text/plain"))
        let future = snapshot(payload: payloads[1], creationDate: 2, includesPayload: false)
            .replacingProtocolVersion(.int64(2))
        let large = snapshot(payload: payloads[2], creationDate: 3, includesPayload: false)
            .replacingByteCount(.int64(TDHExportInboxValidator.maxReaderBytes + 1))
        await harness.enqueueChangeResult(.success(page([malformed, future, large])))
        let service = makeService(harness: harness)

        let outcome = await refresh(service)

        XCTAssertEqual(
            outcome,
            .noEligibleRecords(
                TDHExportInboxIneligibleCounts(
                    malformed: 1,
                    unsupportedFuture: 1,
                    exceedsReaderLimit: 1
                )
            )
        )
    }

    func testZoneMissingStopsWithoutScanning() async {
        let harness = TDHExportInboxReadHarness()
        await harness.enqueueZoneResult(
            .failure(TDHExportInboxCloudKitFailure(kind: .zoneNotFound))
        )
        let service = makeService(harness: harness)

        let outcome = await refresh(service)
        let observations = await harness.observations()

        XCTAssertEqual(outcome, .zoneMissingOrReset(.zoneNotFound))
        XCTAssertTrue(observations.receivedCursorIndexes.isEmpty)
    }

    func testChangeTokenExpiredOnLaterPageReturnsScanInvalidated() async {
        let harness = TDHExportInboxReadHarness()
        await harness.enqueueChangeResult(
            .success(
                TDHExportInboxRecordZonePage(
                    modificationResultsByID: [:],
                    nextCursor: .test(1),
                    moreComing: true
                )
            )
        )
        await harness.enqueueChangeResult(
            .failure(TDHExportInboxCloudKitFailure(kind: .changeTokenExpired))
        )
        let service = makeService(harness: harness)

        let outcome = await refresh(service)
        let observations = await harness.observations()

        XCTAssertEqual(outcome, .scanInvalidated)
        XCTAssertEqual(observations.receivedCursorIndexes, [nil, 1])
    }

    func testPerRecordDiscoveryFailureFailsClosed() async {
        let harness = TDHExportInboxReadHarness()
        let recordID = CKRecord.ID(
            recordName: "synthetic",
            zoneID: TDHExportInboxCloudKitContract.zoneID
        )
        await harness.enqueueChangeResult(
            .success(
                TDHExportInboxRecordZonePage(
                    modificationResultsByID: [
                        recordID: .failure(
                            TDHExportInboxCloudKitFailure(kind: .other(code: "record_failure"))
                        )
                    ],
                    nextCursor: .test(0),
                    moreComing: false
                )
            )
        )
        let service = makeService(harness: harness)

        let outcome = await refresh(service)
        XCTAssertEqual(outcome, .scanFailure(code: "record_failure"))
    }

    func testAllRequiredTransientFailuresPreserveRetryAfterMetadata() async {
        let cases: [(TDHExportInboxTransientFailureCode, TimeInterval)] = [
            (.networkUnavailable, 1),
            (.networkFailure, 2),
            (.requestRateLimited, 3),
            (.serviceUnavailable, 4),
            (.zoneBusy, 5)
        ]

        for (code, retryAfter) in cases {
            let harness = TDHExportInboxReadHarness()
            await harness.enqueueZoneResult(
                .failure(
                    TDHExportInboxCloudKitFailure(
                        kind: .transient(
                            TDHExportInboxTransientFailure(
                                code: code,
                                retryAfterSeconds: retryAfter
                            )
                        )
                    )
                )
            )
            let service = makeService(harness: harness)
            let outcome = await refresh(service)
            let observations = await harness.observations()

            XCTAssertEqual(
                outcome,
                .transientFailure(
                    TDHExportInboxTransientFailure(
                        code: code,
                        retryAfterSeconds: retryAfter
                    )
                )
            )
            XCTAssertEqual(observations.zoneReadCount, 1, "No automatic retry for \(code)")
        }
    }

    func testCKErrorRetryAfterIsNormalizedWithoutLocalizedDescription() {
        let error = NSError(
            domain: CKErrorDomain,
            code: CKError.Code.requestRateLimited.rawValue,
            userInfo: [CKErrorRetryAfterKey: NSNumber(value: 9.5)]
        )

        XCTAssertEqual(
            TDHExportInboxCloudKitFailure(CKError(_nsError: error)),
            TDHExportInboxCloudKitFailure(
                kind: .transient(
                    TDHExportInboxTransientFailure(
                        code: .requestRateLimited,
                        retryAfterSeconds: 9.5
                    )
                )
            )
        )
    }

    func testSimultaneousTriggersCollapseToOnePendingRerun() async {
        let harness = TDHExportInboxReadHarness()
        await harness.blockNextZoneReads(1)
        let service = makeService(harness: harness)

        let first = Task { await refresh(service) }
        await harness.waitUntilZoneReadCount(1)
        async let second = refresh(service)
        async let third = refresh(service)

        let overlappingOutcomes = await [second, third]
        XCTAssertEqual(overlappingOutcomes, [.coalesced, .coalesced])
        await harness.releaseOneZoneRead()
        let firstOutcome = await first.value
        XCTAssertEqual(firstOutcome, .noRecords)
        let observations = await harness.observations()
        XCTAssertEqual(observations.zoneReadCount, 2, "Many overlapping triggers produce one rerun")
    }

    func testTriggerDuringRerunCanRequestOneLaterRerun() async {
        let harness = TDHExportInboxReadHarness()
        await harness.blockNextZoneReads(2)
        let service = makeService(harness: harness)

        let first = Task { await refresh(service) }
        await harness.waitUntilZoneReadCount(1)
        let firstOverlap = await refresh(service)
        XCTAssertEqual(firstOverlap, .coalesced)
        await harness.releaseOneZoneRead()

        await harness.waitUntilZoneReadCount(2)
        let rerunOverlap = await refresh(service)
        XCTAssertEqual(rerunOverlap, .coalesced)
        await harness.releaseOneZoneRead()

        let firstOutcome = await first.value
        XCTAssertEqual(firstOutcome, .noRecords)
        let observations = await harness.observations()
        XCTAssertEqual(observations.zoneReadCount, 3)
    }

    func testTransientFailurePreservesPendingRerunUntilLaterExternalTrigger() async {
        let harness = TDHExportInboxReadHarness()
        await harness.blockNextZoneReads(1)
        await harness.enqueueZoneResult(
            .failure(
                TDHExportInboxCloudKitFailure(
                    kind: .transient(
                        TDHExportInboxTransientFailure(
                            code: .networkFailure,
                            retryAfterSeconds: 4
                        )
                    )
                )
            )
        )
        let service = makeService(harness: harness)

        let first = Task { await refresh(service) }
        await harness.waitUntilZoneReadCount(1)
        let overlapOutcome = await refresh(service)
        XCTAssertEqual(overlapOutcome, .coalesced)
        await harness.releaseOneZoneRead()
        let firstOutcome = await first.value
        XCTAssertEqual(
            firstOutcome,
            .transientFailure(
                TDHExportInboxTransientFailure(
                    code: .networkFailure,
                    retryAfterSeconds: 4
                )
            )
        )
        var observations = await harness.observations()
        XCTAssertEqual(observations.zoneReadCount, 1, "Transient result must not tight-loop")

        let retryOutcome = await refresh(service)
        XCTAssertEqual(retryOutcome, .noRecords)
        observations = await harness.observations()
        XCTAssertEqual(observations.zoneReadCount, 2, "Later explicit trigger consumes preserved rerun")
    }

    func testReadOnlyProtocolSourceContainsNoMutationSurface() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: projectRoot.appendingPathComponent(
                "TripDataHub/Services/TDHExportInboxCloudKitDatabase.swift"
            ),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("func recordZone(for"))
        XCTAssertTrue(source.contains("func recordZoneChanges("))
        XCTAssertTrue(source.contains("func records("))
        XCTAssertFalse(source.contains("func save"))
        XCTAssertFalse(source.contains("func delete"))
        XCTAssertFalse(source.contains("func modify"))
        XCTAssertFalse(source.contains("CKDatabaseOperation"))
        XCTAssertFalse(source.contains("CKFetchRecordZoneChangesOperation"))
    }

    func testM2ASourcesContainNoPublicDatabaseProductionOrMutationPath() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourcePaths = [
            "TripDataHub/Services/TDHExportInboxCloudKitDatabase.swift",
            "TripDataHub/Services/TDHExportInboxCloudKitService.swift",
            "TripDataHub/Services/TDHExportInboxValidator.swift"
        ]

        for path in sourcePaths {
            let source = try String(
                contentsOf: projectRoot.appendingPathComponent(path),
                encoding: .utf8
            )
            XCTAssertFalse(source.contains("publicCloudDatabase"), path)
            XCTAssertFalse(source.contains("save("), path)
            XCTAssertFalse(source.contains("delete("), path)
            XCTAssertFalse(source.contains("CKModify"), path)
            XCTAssertFalse(source.contains("Production"), path)
        }
    }

    private func assertIneligibleOldestDoesNotBlockValidCandidate(
        changedField: (TDHExportInboxRecordSnapshot) -> TDHExportInboxRecordSnapshot
    ) async {
        let harness = TDHExportInboxReadHarness()
        let oldPayload = validPDF("old-ineligible")
        let validPayload = validPDF("new-valid")
        let oldest = changedField(
            snapshot(payload: oldPayload, creationDate: 1, includesPayload: false)
        )
        let validMetadata = snapshot(
            payload: validPayload,
            creationDate: 2,
            includesPayload: false
        )
        await harness.enqueueChangeResult(.success(page([oldest, validMetadata])))
        await harness.setRecordResults([
            validMetadata.recordID: .success(
                snapshot(payload: validPayload, creationDate: 2)
            )
        ])
        let service = makeService(harness: harness)
        let outcome = await refresh(service)
        let observations = await harness.observations()

        XCTAssertEqual(outcome, .previewReady)
        XCTAssertEqual(observations.fetchedRecordIDs, [[validMetadata.recordID]])
    }

    private func refresh(
        _ service: TDHExportInboxCloudKitService,
        previewBusy: Bool = false,
        importResult: CrewAccessPDFImportResult = .previewReady
    ) async -> TDHExportInboxRefreshOutcome {
        await service.refresh(
            trigger: .debugManual,
            previewIsBusy: { previewBusy },
            importPayload: { _, _ in importResult }
        )
    }

    private func makeService(
        harness: TDHExportInboxReadHarness,
        enabled: Bool = true
    ) -> TDHExportInboxCloudKitService {
        TDHExportInboxCloudKitService(
            isFeatureEnabled: { enabled },
            now: { Date(timeIntervalSince1970: 10_000) },
            minimumScanInterval: 60,
            readZone: { await harness.readZone() },
            readChanges: { cursor, keys, limit in
                await harness.readChanges(
                    cursor: cursor,
                    desiredKeys: keys,
                    resultsLimit: limit
                )
            },
            readRecords: { ids, keys in
                await harness.readRecords(recordIDs: ids, desiredKeys: keys)
            }
        )
    }

    private func page(
        _ snapshots: [TDHExportInboxRecordSnapshot]
    ) -> TDHExportInboxRecordZonePage {
        TDHExportInboxRecordZonePage(
            modificationResultsByID: Dictionary(
                uniqueKeysWithValues: snapshots.map { ($0.recordID, .success($0)) }
            ),
            nextCursor: .test(0),
            moreComing: false
        )
    }

    private func validPDF(_ label: String) -> Data {
        Data("%PDF-1.7\n\(label)\n%%EOF\n".utf8)
    }

    private func snapshot(
        payload: Data,
        creationDate: TimeInterval,
        includesPayload: Bool = true
    ) -> TDHExportInboxRecordSnapshot {
        TDHExportInboxRecordSnapshot(
            recordID: CKRecord.ID(
                recordName: TDHExportInboxValidator.recordName(for: payload),
                zoneID: TDHExportInboxCloudKitContract.zoneID
            ),
            recordType: TDHExportInboxCloudKitContract.recordType,
            creationDate: Date(timeIntervalSince1970: creationDate),
            recordChangeTag: "tag-\(creationDate)",
            byteCount: .int64(Int64(payload.count)),
            protocolVersion: .int64(1),
            contentType: .string("application/pdf"),
            payload: includesPayload ? .data(payload) : .missing
        )
    }
}

private extension TDHExportInboxRecordSnapshot {
    func replacingProtocolVersion(
        _ value: TDHExportInboxRecordField
    ) -> TDHExportInboxRecordSnapshot {
        TDHExportInboxRecordSnapshot(
            recordID: recordID,
            recordType: recordType,
            creationDate: creationDate,
            recordChangeTag: recordChangeTag,
            byteCount: byteCount,
            protocolVersion: value,
            contentType: contentType,
            payload: payload
        )
    }

    func replacingByteCount(
        _ value: TDHExportInboxRecordField
    ) -> TDHExportInboxRecordSnapshot {
        TDHExportInboxRecordSnapshot(
            recordID: recordID,
            recordType: recordType,
            creationDate: creationDate,
            recordChangeTag: recordChangeTag,
            byteCount: value,
            protocolVersion: protocolVersion,
            contentType: contentType,
            payload: payload
        )
    }

    func replacingContentType(
        _ value: TDHExportInboxRecordField
    ) -> TDHExportInboxRecordSnapshot {
        TDHExportInboxRecordSnapshot(
            recordID: recordID,
            recordType: recordType,
            creationDate: creationDate,
            recordChangeTag: recordChangeTag,
            byteCount: byteCount,
            protocolVersion: protocolVersion,
            contentType: value,
            payload: payload
        )
    }
}
