import Foundation
import TripDataHubParser

typealias CrewAccessPDFImportServiceProtocol = TripDataHubParser.CrewAccessPDFImportServiceProtocol
typealias CrewAccessImportDraft = TripDataHubParser.CrewAccessImportDraft
typealias CrewAccessTripLegCountValidator = TripDataHubParser.CrewAccessTripLegCountValidator
typealias RawExtractStats = TripDataHubParser.RawExtractStats
typealias ImportErrorCode = TripDataHubParser.ImportErrorCode
typealias ImportErrorItem = TripDataHubParser.ImportErrorItem
typealias ImportWarningCode = TripDataHubParser.ImportWarningCode
typealias ImportWarning = TripDataHubParser.ImportWarning
typealias CrewAccessTripJSON = TripDataHubParser.CrewAccessTripJSON
typealias CrewAccessTripItemJSON = TripDataHubParser.CrewAccessTripItemJSON
typealias CrewAccessActualTimeResolutionError = TripDataHubParser.CrewAccessActualTimeResolutionError
typealias CrewAccessActualTimeResolver = TripDataHubParser.CrewAccessActualTimeResolver
typealias CrewAccessCrewJSON = TripDataHubParser.CrewAccessCrewJSON
typealias CrewAccessPDFImportService = TripDataHubParser.CrewAccessPDFImportService

extension CrewAccessPDFImportService {
    convenience init() {
        self.init(tzResolver: IATATimeZoneResolver.shared)
    }
}

enum CrewAccessPDFImportResult: Equatable {
    case previewReady
    case incompleteTrip
    case rejected
    case suppressed(ImportFingerprintLedgerState)
    case previewBusy
}

struct PendingImport: Identifiable {
    let id: UUID
    let source: PendingImportSource
    let sourceFileName: String?
    let tripId: String
    let tripDate: String
    let parsedSchedule: PayPeriodSchedule?
    let jsonPayload: CrewAccessTripJSON?
    let warnings: [ImportWarning]
    let errors: [ImportErrorItem]
    let createdAt: Date
    let rawExtractStats: RawExtractStats

    var canConfirm: Bool {
        errors.isEmpty && parsedSchedule != nil && jsonPayload != nil
    }
}

enum PendingImportSource: String {
    case crewAccessPDF = "crewaccess-pdf"
    case tdhExportInbox = "tdh-export-inbox"
}

extension CrewAccessTripJSON {
    func replacingSource(with source: String) -> CrewAccessTripJSON {
        CrewAccessTripJSON(
            schemaVersion: schemaVersion,
            source: source,
            sourceVersion: sourceVersion,
            mappingVersion: mappingVersion,
            generatedAt: generatedAt,
            pdfCreatedUtc: pdfCreatedUtc,
            tripId: tripId,
            tripInformationDate: tripInformationDate,
            creditTime: creditTime,
            tripDays: tripDays,
            tafb: tafb,
            dutyTotals: dutyTotals,
            hotelDetails: hotelDetails,
            crew: crew,
            items: items
        )
    }
}
