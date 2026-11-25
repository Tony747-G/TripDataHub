import CloudKit
import Foundation

enum TDHExportInboxRefreshTrigger: String, Equatable, Sendable {
    case launch
    case foreground
    case debugManual
    case previewDismissed

    var bypassesThrottle: Bool {
        switch self {
        case .debugManual, .previewDismissed:
            true
        case .launch, .foreground:
            false
        }
    }
}

enum TDHExportInboxZoneMissingReason: String, Equatable, Sendable {
    case zoneNotFound
    case userDeletedZone
}

enum TDHExportInboxTransientFailureCode: String, Equatable, Sendable {
    case networkUnavailable
    case networkFailure
    case requestRateLimited
    case serviceUnavailable
    case zoneBusy
}

struct TDHExportInboxTransientFailure: Equatable, Sendable {
    let code: TDHExportInboxTransientFailureCode
    let retryAfterSeconds: TimeInterval?
}

struct TDHExportInboxIneligibleCounts: Equatable, Sendable {
    var malformed = 0
    var unsupportedFuture = 0
    var exceedsReaderLimit = 0

    var total: Int {
        malformed + unsupportedFuture + exceedsReaderLimit
    }
}

struct TDHExportInboxScanSummary: Equatable, Sendable {
    let recordCount: Int
    let eligibleCount: Int
    let ineligibleCounts: TDHExportInboxIneligibleCounts

    static let empty = TDHExportInboxScanSummary(
        recordCount: 0,
        eligibleCount: 0,
        ineligibleCounts: TDHExportInboxIneligibleCounts()
    )
}

enum TDHExportInboxValidationFailureCategory: String, Equatable, Sendable {
    case malformed
    case unsupportedFuture
    case exceedsReaderLimit
    case transferIntegrityFailure
}

enum TDHExportInboxRefreshOutcome: Equatable, Sendable {
    case disabled
    case throttled
    case coalesced
    case accountUnavailable
    case zoneMissingOrReset(TDHExportInboxZoneMissingReason)
    case scanInvalidated
    case transientFailure(TDHExportInboxTransientFailure)
    case scanFailure(code: String)
    case noRecords
    case noEligibleRecords(TDHExportInboxIneligibleCounts)
    case previewBusy
    case payloadFetchFailure(code: String)
    case validationFailure(TDHExportInboxValidationFailureCategory)
    case ledgerSuppressed(ImportFingerprintLedgerState)
    case parserIncomplete
    case parserRejected
    case previewReady
    case cleanupPending
}

enum TDHExportInboxCloudKitFailureKind: Equatable, Sendable {
    case accountUnavailable
    case zoneNotFound
    case userDeletedZone
    case changeTokenExpired
    case transient(TDHExportInboxTransientFailure)
    case other(code: String)
}

struct TDHExportInboxCloudKitFailure: Error, Equatable, Sendable {
    let kind: TDHExportInboxCloudKitFailureKind

    init(_ error: Error) {
        guard let cloudKitError = error as? CKError else {
            kind = .other(code: "non_cloudkit")
            return
        }

        let retryAfterSeconds: TimeInterval? = {
            if let value = cloudKitError.userInfo[CKErrorRetryAfterKey] as? NSNumber {
                return value.doubleValue
            }
            return cloudKitError.userInfo[CKErrorRetryAfterKey] as? TimeInterval
        }()

        switch cloudKitError.code {
        case .notAuthenticated, .accountTemporarilyUnavailable:
            kind = .accountUnavailable
        case .zoneNotFound:
            kind = .zoneNotFound
        case .userDeletedZone:
            kind = .userDeletedZone
        case .changeTokenExpired:
            kind = .changeTokenExpired
        case .networkUnavailable:
            kind = .transient(
                TDHExportInboxTransientFailure(
                    code: .networkUnavailable,
                    retryAfterSeconds: retryAfterSeconds
                )
            )
        case .networkFailure:
            kind = .transient(
                TDHExportInboxTransientFailure(
                    code: .networkFailure,
                    retryAfterSeconds: retryAfterSeconds
                )
            )
        case .requestRateLimited:
            kind = .transient(
                TDHExportInboxTransientFailure(
                    code: .requestRateLimited,
                    retryAfterSeconds: retryAfterSeconds
                )
            )
        case .serviceUnavailable:
            kind = .transient(
                TDHExportInboxTransientFailure(
                    code: .serviceUnavailable,
                    retryAfterSeconds: retryAfterSeconds
                )
            )
        case .zoneBusy:
            kind = .transient(
                TDHExportInboxTransientFailure(
                    code: .zoneBusy,
                    retryAfterSeconds: retryAfterSeconds
                )
            )
        default:
            kind = .other(code: "ck_\(cloudKitError.code.rawValue)")
        }
    }

    init(kind: TDHExportInboxCloudKitFailureKind) {
        self.kind = kind
    }
}

enum TDHExportInboxScanCursor {
    case cloudKit(CKServerChangeToken)
    case test(Int)
}

enum TDHExportInboxSnapshotResult {
    case success(TDHExportInboxRecordSnapshot)
    case failure(TDHExportInboxCloudKitFailure)
}

struct TDHExportInboxRecordZonePage {
    let modificationResultsByID: [CKRecord.ID: TDHExportInboxSnapshotResult]
    let nextCursor: TDHExportInboxScanCursor
    let moreComing: Bool
}

private struct TDHExportInboxMetadataScan {
    let recordCount: Int
    let eligibleCandidates: [TDHExportInboxMetadataCandidate]
    let ineligibleCounts: TDHExportInboxIneligibleCounts
}

private enum TDHExportInboxMetadataScanResult {
    case success(TDHExportInboxMetadataScan)
    case failure(TDHExportInboxRefreshOutcome)
}

actor TDHExportInboxCloudKitService {
    static let minimumAutomaticScanInterval: TimeInterval = 60
    static let discoveryResultsLimit = 200

    typealias PreviewIsBusy = @MainActor @Sendable () -> Bool
    typealias ImportPayload = @MainActor @Sendable (Data, CKRecord.ID) async -> CrewAccessPDFImportResult

    private let isFeatureEnabled: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private let minimumScanInterval: TimeInterval
    private let readZone: () async -> Result<Void, TDHExportInboxCloudKitFailure>
    private let readChanges: (
        _ cursor: TDHExportInboxScanCursor?,
        _ desiredKeys: [CKRecord.FieldKey],
        _ resultsLimit: Int
    ) async -> Result<TDHExportInboxRecordZonePage, TDHExportInboxCloudKitFailure>
    private let readRecords: (
        _ recordIDs: [CKRecord.ID],
        _ desiredKeys: [CKRecord.FieldKey]
    ) async -> Result<[CKRecord.ID: TDHExportInboxSnapshotResult], TDHExportInboxCloudKitFailure>

    private var isRefreshing = false
    private var rerunRequested = false
    private var metadataCandidates: [TDHExportInboxMetadataCandidate] = []
    private var lastAttemptedRecordName: String?
    private var lastScanTime: Date?
    private(set) var currentOutcome: TDHExportInboxRefreshOutcome?
    private var latestScanSummary = TDHExportInboxScanSummary.empty

    init(
        database: TDHExportInboxCloudKitDatabase,
        isFeatureEnabled: @escaping @Sendable () -> Bool = {
            AppEnvironment.isTDHExportInboxDevelopmentEnabled
        },
        now: @escaping @Sendable () -> Date = { Date() },
        minimumScanInterval: TimeInterval = minimumAutomaticScanInterval
    ) {
        self.isFeatureEnabled = isFeatureEnabled
        self.now = now
        self.minimumScanInterval = minimumScanInterval
        self.readZone = {
            do {
                _ = try await database.recordZone(for: TDHExportInboxCloudKitContract.zoneID)
                return .success(())
            } catch {
                return .failure(TDHExportInboxCloudKitFailure(error))
            }
        }
        self.readChanges = { cursor, desiredKeys, resultsLimit in
            let token: CKServerChangeToken?
            switch cursor {
            case .none:
                token = nil
            case .cloudKit(let value):
                token = value
            case .test:
                return .failure(
                    TDHExportInboxCloudKitFailure(kind: .other(code: "invalid_test_cursor"))
                )
            }

            do {
                let page = try await database.recordZoneChanges(
                    inZoneWith: TDHExportInboxCloudKitContract.zoneID,
                    since: token,
                    desiredKeys: desiredKeys,
                    resultsLimit: resultsLimit
                )
                let snapshots = page.modificationResultsByID.mapValues { result in
                    switch result {
                    case .success(let modification):
                        return TDHExportInboxSnapshotResult.success(
                            TDHExportInboxRecordSnapshot(record: modification.record)
                        )
                    case .failure(let error):
                        return TDHExportInboxSnapshotResult.failure(
                            TDHExportInboxCloudKitFailure(error)
                        )
                    }
                }
                return .success(
                    TDHExportInboxRecordZonePage(
                        modificationResultsByID: snapshots,
                        nextCursor: .cloudKit(page.changeToken),
                        moreComing: page.moreComing
                    )
                )
            } catch {
                return .failure(TDHExportInboxCloudKitFailure(error))
            }
        }
        self.readRecords = { recordIDs, desiredKeys in
            do {
                let results = try await database.records(for: recordIDs, desiredKeys: desiredKeys)
                return .success(
                    results.mapValues { result in
                        switch result {
                        case .success(let record):
                            return TDHExportInboxSnapshotResult.success(
                                TDHExportInboxRecordSnapshot(record: record)
                            )
                        case .failure(let error):
                            return TDHExportInboxSnapshotResult.failure(
                                TDHExportInboxCloudKitFailure(error)
                            )
                        }
                    }
                )
            } catch {
                return .failure(TDHExportInboxCloudKitFailure(error))
            }
        }
    }

    init(
        isFeatureEnabled: @escaping @Sendable () -> Bool,
        now: @escaping @Sendable () -> Date,
        minimumScanInterval: TimeInterval,
        readZone: @escaping () async -> Result<Void, TDHExportInboxCloudKitFailure>,
        readChanges: @escaping (
            TDHExportInboxScanCursor?,
            [CKRecord.FieldKey],
            Int
        ) async -> Result<TDHExportInboxRecordZonePage, TDHExportInboxCloudKitFailure>,
        readRecords: @escaping (
            [CKRecord.ID],
            [CKRecord.FieldKey]
        ) async -> Result<[CKRecord.ID: TDHExportInboxSnapshotResult], TDHExportInboxCloudKitFailure>
    ) {
        self.isFeatureEnabled = isFeatureEnabled
        self.now = now
        self.minimumScanInterval = minimumScanInterval
        self.readZone = readZone
        self.readChanges = readChanges
        self.readRecords = readRecords
    }

    func refresh(
        trigger: TDHExportInboxRefreshTrigger,
        previewIsBusy: @escaping PreviewIsBusy,
        importPayload: @escaping ImportPayload
    ) async -> TDHExportInboxRefreshOutcome {
        guard isFeatureEnabled() else {
            currentOutcome = .disabled
            return .disabled
        }

        if isRefreshing {
            rerunRequested = true
            return .coalesced
        }

        if !trigger.bypassesThrottle,
           let lastScanTime,
           now().timeIntervalSince(lastScanTime) < minimumScanInterval {
            currentOutcome = .throttled
            return .throttled
        }

        isRefreshing = true
        if rerunRequested {
            // A prior transient failure preserved the pending request. This external trigger now
            // consumes it by actually running a new nil-token scan.
            rerunRequested = false
        }

        var outcome = await performRefresh(
            previewIsBusy: previewIsBusy,
            importPayload: importPayload
        )

        while rerunRequested && allowsImmediateRerun(after: outcome) {
            rerunRequested = false
            outcome = await performRefresh(
                previewIsBusy: previewIsBusy,
                importPayload: importPayload
            )
        }

        isRefreshing = false
        currentOutcome = outcome
        return outcome
    }

    func scanSummary() -> TDHExportInboxScanSummary {
        latestScanSummary
    }

    private func performRefresh(
        previewIsBusy: @escaping PreviewIsBusy,
        importPayload: @escaping ImportPayload
    ) async -> TDHExportInboxRefreshOutcome {
        guard isFeatureEnabled() else {
            return .disabled
        }
        lastScanTime = now()

        switch await readZone() {
        case .success:
            break
        case .failure(let failure):
            return outcome(for: failure, operation: .scan)
        }

        let scan: TDHExportInboxMetadataScan
        switch await scanMetadata() {
        case .success(let value):
            scan = value
        case .failure(let outcome):
            return outcome
        }

        metadataCandidates = scan.eligibleCandidates
        latestScanSummary = TDHExportInboxScanSummary(
            recordCount: scan.recordCount,
            eligibleCount: scan.eligibleCandidates.count,
            ineligibleCounts: scan.ineligibleCounts
        )
        guard scan.recordCount > 0 else {
            return .noRecords
        }
        guard !scan.eligibleCandidates.isEmpty else {
            return .noEligibleRecords(scan.ineligibleCounts)
        }

        if await previewIsBusy() {
            return .previewBusy
        }

        let candidate = selectedCandidate(from: scan.eligibleCandidates)
        lastAttemptedRecordName = candidate.recordID.recordName

        let payloadKeys = [
            TDHExportInboxCloudKitContract.Field.payload,
            TDHExportInboxCloudKitContract.Field.byteCount,
            TDHExportInboxCloudKitContract.Field.protocolVersion,
            TDHExportInboxCloudKitContract.Field.contentType
        ]
        let recordResults: [CKRecord.ID: TDHExportInboxSnapshotResult]
        switch await readRecords([candidate.recordID], payloadKeys) {
        case .success(let values):
            recordResults = values
        case .failure(let failure):
            return outcome(for: failure, operation: .payload)
        }

        guard let recordResult = recordResults[candidate.recordID] else {
            return .payloadFetchFailure(code: "missing_result")
        }
        let snapshot: TDHExportInboxRecordSnapshot
        switch recordResult {
        case .success(let value):
            snapshot = value
        case .failure(let failure):
            return outcome(for: failure, operation: .payload)
        }

        let validatedPayload: TDHExportInboxValidatedPayload
        switch TDHExportInboxValidator.validatePayload(snapshot, expected: candidate) {
        case .valid(let value):
            validatedPayload = value
        case .malformed:
            return .validationFailure(.malformed)
        case .unsupportedFuture:
            return .validationFailure(.unsupportedFuture)
        case .exceedsReaderLimit:
            return .validationFailure(.exceedsReaderLimit)
        case .transferIntegrityFailure:
            return .validationFailure(.transferIntegrityFailure)
        }

        switch await importPayload(validatedPayload.data, candidate.recordID) {
        case .previewReady:
            return .previewReady
        case .incompleteTrip:
            return .parserIncomplete
        case .rejected:
            return .parserRejected
        case .suppressed(let state):
            return .ledgerSuppressed(state)
        case .previewBusy:
            return .previewBusy
        }
    }

    private func scanMetadata() async -> TDHExportInboxMetadataScanResult {
        let desiredKeys = [
            TDHExportInboxCloudKitContract.Field.byteCount,
            TDHExportInboxCloudKitContract.Field.protocolVersion,
            TDHExportInboxCloudKitContract.Field.contentType
        ]
        var cursor: TDHExportInboxScanCursor?
        var recordsByID: [CKRecord.ID: TDHExportInboxRecordSnapshot] = [:]

        while true {
            let page: TDHExportInboxRecordZonePage
            switch await readChanges(cursor, desiredKeys, Self.discoveryResultsLimit) {
            case .success(let value):
                page = value
            case .failure(let failure):
                return .failure(outcome(for: failure, operation: .scan))
            }

            for (recordID, result) in page.modificationResultsByID {
                switch result {
                case .success(let snapshot):
                    recordsByID[recordID] = snapshot
                case .failure(let failure):
                    return .failure(outcome(for: failure, operation: .scan))
                }
            }

            guard page.moreComing else { break }
            // Every refresh starts at nil, but page 2+ must use the opaque token returned by the
            // previous page. That token can expire mid-scan, so changeTokenExpired is reachable
            // even though M2A intentionally persists no CKServerChangeToken.
            cursor = page.nextCursor
        }

        var eligible: [TDHExportInboxMetadataCandidate] = []
        var ineligible = TDHExportInboxIneligibleCounts()
        for snapshot in recordsByID.values {
            switch TDHExportInboxValidator.validateMetadata(snapshot) {
            case .eligible(let candidate):
                eligible.append(candidate)
            case .malformed:
                ineligible.malformed += 1
            case .unsupportedFuture:
                ineligible.unsupportedFuture += 1
            case .exceedsReaderLimit:
                ineligible.exceedsReaderLimit += 1
            }
        }
        eligible.sort {
            if $0.creationDate != $1.creationDate {
                return $0.creationDate < $1.creationDate
            }
            return $0.recordID.recordName < $1.recordID.recordName
        }
        return .success(
            TDHExportInboxMetadataScan(
                recordCount: recordsByID.count,
                eligibleCandidates: eligible,
                ineligibleCounts: ineligible
            )
        )
    }

    private func selectedCandidate(
        from candidates: [TDHExportInboxMetadataCandidate]
    ) -> TDHExportInboxMetadataCandidate {
        guard let lastAttemptedRecordName,
              let index = candidates.firstIndex(where: {
                  $0.recordID.recordName == lastAttemptedRecordName
              }) else {
            return candidates[0]
        }
        let nextIndex = candidates.index(after: index)
        return nextIndex == candidates.endIndex ? candidates[0] : candidates[nextIndex]
    }

    private enum FailureOperation {
        case scan
        case payload
    }

    private func outcome(
        for failure: TDHExportInboxCloudKitFailure,
        operation: FailureOperation
    ) -> TDHExportInboxRefreshOutcome {
        switch failure.kind {
        case .accountUnavailable:
            return .accountUnavailable
        case .zoneNotFound:
            return .zoneMissingOrReset(.zoneNotFound)
        case .userDeletedZone:
            return .zoneMissingOrReset(.userDeletedZone)
        case .changeTokenExpired:
            return .scanInvalidated
        case .transient(let value):
            return .transientFailure(value)
        case .other(let code):
            switch operation {
            case .scan:
                return .scanFailure(code: code)
            case .payload:
                return .payloadFetchFailure(code: code)
            }
        }
    }

    private func allowsImmediateRerun(after outcome: TDHExportInboxRefreshOutcome) -> Bool {
        switch outcome {
        case .accountUnavailable,
             .zoneMissingOrReset,
             .scanInvalidated,
             .transientFailure,
             .scanFailure,
             .payloadFetchFailure:
            false
        case .disabled,
             .throttled,
             .coalesced,
             .noRecords,
             .noEligibleRecords,
             .previewBusy,
             .validationFailure,
             .ledgerSuppressed,
             .parserIncomplete,
             .parserRejected,
             .previewReady,
             .cleanupPending:
            true
        }
    }
}
