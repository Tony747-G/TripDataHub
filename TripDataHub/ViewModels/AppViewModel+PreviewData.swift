#if DEBUG
import Foundation
import CloudKit
import UserNotifications
import SwiftUI

enum HomeWidgetDebugAcceptanceScenario: String, CaseIterable {
    case preTrip = "pre-trip"
    case activeFirst = "active-first"
    case beforeFirstSTD = "before-first-std"
    case atFirstSTD = "at-first-std"
    case afterFirstSTD = "after-first-std"
    case finalLeg = "final-leg"
    case beforeRelease = "before-release"
    case atRelease = "at-release"

    func effectiveNowUTC(anchorUTC: Date) -> Date {
        let firstArrivalUTC = anchorUTC.addingTimeInterval((13 * 60 + 25) * 60)
        let finalDepartureUTC = firstArrivalUTC.addingTimeInterval((38 * 60 + 25) * 60)
        let finalArrivalUTC = finalDepartureUTC.addingTimeInterval(12 * 60 * 60)
        let releaseUTC = finalArrivalUTC.addingTimeInterval(HomeWidgetDomain.postFinalArrivalInterval)

        switch self {
        case .preTrip:
            return anchorUTC.addingTimeInterval(-8 * 60 * 60)
        case .activeFirst:
            return anchorUTC.addingTimeInterval(-30 * 60)
        case .beforeFirstSTD:
            return anchorUTC.addingTimeInterval(-1)
        case .atFirstSTD:
            return anchorUTC
        case .afterFirstSTD:
            return anchorUTC.addingTimeInterval(1)
        case .finalLeg:
            return finalDepartureUTC.addingTimeInterval(60)
        case .beforeRelease:
            return releaseUTC.addingTimeInterval(-1)
        case .atRelease:
            return releaseUTC
        }
    }
}

struct HomeWidgetDebugAcceptanceFixture {
    let schedules: [PayPeriodSchedule]
    let effectiveNowUTC: Date
}

extension AppViewModel {
    // Seven characters matches the longest current operational format observed in imported Trips
    // (for example, A70193R) without forcing Widget layout around an artificial DEBUG identifier.
    static let debugFlightCountdownFixtureID = "A79999R"
    static let debugFlightCountdownFirstLegID = UUID(uuidString: "D3B60001-0000-4000-8000-000000000001")!
    static let debugFlightCountdownSecondLegID = UUID(uuidString: "D3B60002-0000-4000-8000-000000000002")!
    static let debugHomeWidgetFinalLegID = UUID(uuidString: "D3B60005-0000-4000-8000-000000000005")!
    static let debugHomeWidgetNextTripFirstLegID = UUID(uuidString: "D3B60003-0000-4000-8000-000000000003")!
    static let debugHomeWidgetNextTripSecondLegID = UUID(uuidString: "D3B60004-0000-4000-8000-000000000004")!

    static func debugHomeWidgetAcceptanceAnchor(nowUTC: Date) -> Date {
        debugFixtureDate("2026-09-01T09:05:00Z")
    }

    static func debugHomeWidgetAcceptanceFixture(
        scenario: HomeWidgetDebugAcceptanceScenario,
        anchorUTC: Date
    ) -> HomeWidgetDebugAcceptanceFixture {
        let firstDepartureUTC = anchorUTC
        let firstArrivalUTC = firstDepartureUTC.addingTimeInterval((13 * 60 + 25) * 60)
        let secondDepartureUTC = firstArrivalUTC.addingTimeInterval((38 * 60 + 25) * 60)
        let secondArrivalUTC = secondDepartureUTC.addingTimeInterval(12 * 60 * 60)
        let positioningDepartureUTC = firstDepartureUTC.addingTimeInterval(-6 * 60 * 60)
        let positioningArrivalUTC = firstDepartureUTC.addingTimeInterval(-2 * 60 * 60)
        let releaseUTC = secondArrivalUTC.addingTimeInterval(HomeWidgetDomain.postFinalArrivalInterval)
        let nextReportUTC = releaseUTC.addingTimeInterval(2 * 60 * 60)
        let nextDepartureUTC = nextReportUTC.addingTimeInterval(90 * 60)
        let nextArrivalUTC = nextDepartureUTC.addingTimeInterval(6 * 60 * 60)
        let nextReturnDepartureUTC = nextArrivalUTC.addingTimeInterval(4 * 60 * 60)
        let nextReturnArrivalUTC = nextReturnDepartureUTC.addingTimeInterval(6 * 60 * 60)

        let currentPairing = debugFlightCountdownFixtureID
        let nextPairing = "12165"
        let legs = [
            debugHomeWidgetLeg(
                id: debugFlightCountdownFirstLegID,
                payPeriod: "DEBUG-CURRENT",
                pairing: currentPairing,
                leg: 1,
                flight: "107",
                departureAirport: "ANC",
                arrivalAirport: "SDF",
                departureUTC: positioningDepartureUTC,
                arrivalUTC: positioningArrivalUTC,
                block: "4:00"
            ),
            debugHomeWidgetLeg(
                id: debugFlightCountdownSecondLegID,
                payPeriod: "DEBUG-CURRENT",
                pairing: currentPairing,
                leg: 2,
                flight: "108",
                departureAirport: "SDF",
                arrivalAirport: "NRT",
                departureUTC: firstDepartureUTC,
                arrivalUTC: firstArrivalUTC,
                block: "13:25"
            ),
            debugHomeWidgetLeg(
                id: debugHomeWidgetFinalLegID,
                payPeriod: "DEBUG-CURRENT",
                pairing: currentPairing,
                leg: 3,
                flight: "109",
                departureAirport: "NRT",
                arrivalAirport: "ANC",
                departureUTC: secondDepartureUTC,
                arrivalUTC: secondArrivalUTC,
                block: "12:00"
            ),
            debugHomeWidgetLeg(
                id: debugHomeWidgetNextTripFirstLegID,
                payPeriod: "DEBUG-NEXT",
                pairing: nextPairing,
                leg: 1,
                flight: "903",
                departureAirport: "ANC",
                arrivalAirport: "SDF",
                departureUTC: nextDepartureUTC,
                arrivalUTC: nextArrivalUTC,
                block: "6:00"
            ),
            debugHomeWidgetLeg(
                id: debugHomeWidgetNextTripSecondLegID,
                payPeriod: "DEBUG-NEXT",
                pairing: nextPairing,
                leg: 2,
                flight: "904",
                departureAirport: "SDF",
                arrivalAirport: "ANC",
                departureUTC: nextReturnDepartureUTC,
                arrivalUTC: nextReturnArrivalUTC,
                block: "6:00"
            )
        ]
        let schedules = [
            PayPeriodSchedule(
                id: "DEBUG-HOME-WIDGET-PASS-2",
                label: "DEBUG Home Widget Pass 2",
                tripCount: 2,
                legCount: legs.count,
                openTimeCount: 0,
                updatedAt: anchorUTC,
                legs: legs,
                openTimeTrips: []
            )
        ]
        return HomeWidgetDebugAcceptanceFixture(
            schedules: schedules,
            effectiveNowUTC: scenario.effectiveNowUTC(anchorUTC: anchorUTC)
        )
    }

    static func debugFlightCountdownCanonicalSchedules() -> [PayPeriodSchedule] {
        debugFlightCountdownSchedules(
            firstDepartureUTC: debugFixtureDate("2026-08-16T23:40:00Z"),
            firstArrivalUTC: debugFixtureDate("2026-08-17T08:00:00Z"),
            secondDepartureUTC: debugFixtureDate("2026-08-18T09:00:00Z"),
            secondArrivalUTC: debugFixtureDate("2026-08-18T18:00:00Z")
        )
    }

    static func debugFlightCountdownInteractiveSchedules(
        nowUTC: Date
    ) -> [PayPeriodSchedule] {
        // Home Screen Widget validation only. T-9h is inside its T-12h...T-6h window.
        let firstDepartureUTC = nowUTC.addingTimeInterval(9 * 60 * 60)
        let firstArrivalUTC = firstDepartureUTC.addingTimeInterval((8 * 60 + 20) * 60)
        let secondDepartureUTC = nowUTC.addingTimeInterval((2 * 24 + 9) * 60 * 60)
        let secondArrivalUTC = secondDepartureUTC.addingTimeInterval(9 * 60 * 60)
        return debugFlightCountdownSchedules(
            firstDepartureUTC: firstDepartureUTC,
            firstArrivalUTC: firstArrivalUTC,
            secondDepartureUTC: secondDepartureUTC,
            secondArrivalUTC: secondArrivalUTC
        )
    }

    static func debugFlightCountdownSchedules(
        firstDepartureUTC: Date,
        firstArrivalUTC: Date,
        secondDepartureUTC: Date,
        secondArrivalUTC: Date,
        firstFlight: String = "D901",
        firstStatus: String = "-"
    ) -> [PayPeriodSchedule] {
        let payPeriod = "DEBUG-PP"
        let pairing = debugFlightCountdownFixtureID
        let firstDeparture = debugFixtureUTCString(firstDepartureUTC)
        let firstArrival = debugFixtureUTCString(firstArrivalUTC)
        let secondDeparture = debugFixtureUTCString(secondDepartureUTC)
        let secondArrival = debugFixtureUTCString(secondArrivalUTC)
        let legs = [
            TripLeg(
                id: debugFlightCountdownFirstLegID,
                payPeriod: payPeriod,
                pairing: pairing,
                leg: 1,
                flight: firstFlight,
                depAirport: "ANC",
                depLocal: debugFixtureLocalString(firstDepartureUTC),
                arrAirport: "ICN",
                arrLocal: debugFixtureLocalString(firstArrivalUTC),
                depUTC: firstDeparture,
                arrUTC: firstArrival,
                status: firstStatus,
                block: "8:20",
                stdUTC: firstDeparture,
                staUTC: firstArrival
            ),
            TripLeg(
                id: debugFlightCountdownSecondLegID,
                payPeriod: payPeriod,
                pairing: pairing,
                leg: 2,
                flight: "D902",
                depAirport: "ICN",
                depLocal: debugFixtureLocalString(secondDepartureUTC),
                arrAirport: "ANC",
                arrLocal: debugFixtureLocalString(secondArrivalUTC),
                depUTC: secondDeparture,
                arrUTC: secondArrival,
                status: "-",
                block: "9:00",
                stdUTC: secondDeparture,
                staUTC: secondArrival
            )
        ]
        return [
            PayPeriodSchedule(
                id: debugFlightCountdownFixtureID,
                label: debugFlightCountdownFixtureID,
                tripCount: 1,
                legCount: legs.count,
                openTimeCount: 0,
                updatedAt: firstDepartureUTC,
                legs: legs,
                openTimeTrips: []
            )
        ]
    }

    private static func debugFixtureDate(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    private static func debugFixtureUTCString(_ value: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: value)
    }

    private static func debugFixtureLocalString(_ value: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: value)
    }

    private static func debugHomeWidgetLeg(
        id: UUID,
        payPeriod: String,
        pairing: String,
        leg: Int,
        flight: String,
        departureAirport: String,
        arrivalAirport: String,
        departureUTC: Date,
        arrivalUTC: Date,
        block: String
    ) -> TripLeg {
        let departure = debugFixtureUTCString(departureUTC)
        let arrival = debugFixtureUTCString(arrivalUTC)
        return TripLeg(
            id: id,
            payPeriod: payPeriod,
            pairing: pairing,
            leg: leg,
            flight: flight,
            depAirport: departureAirport,
            depLocal: debugFixtureLocalString(departureUTC),
            arrAirport: arrivalAirport,
            arrLocal: debugFixtureLocalString(arrivalUTC),
            depUTC: departure,
            arrUTC: arrival,
            status: "-",
            block: block,
            stdUTC: departure,
            staUTC: arrival
        )
    }

    static var previewSchedules: [PayPeriodSchedule] {
        let legs2602 = [
            TripLeg(
                payPeriod: "PP26-02",
                pairing: "51311",
                leg: 1,
                flight: "110",
                depAirport: "ANC",
                depLocal: "2026-01-25 06:15",
                arrAirport: "NRT",
                arrLocal: "2026-01-26 07:55",
                status: "DH",
                block: "7:40"
            )
        ]
        let open2602 = [
            OpenTimeTrip(
                payPeriod: "PP26-02",
                pairing: "A70330R",
                startLocal: "2026-02-17 22:23",
                endLocal: "2026-02-24 22:23",
                route: "ANC SDF DWC SZX",
                credit: "44:48",
                requestType: "PC",
                status: "-"
            )
        ]
        let legs2603 = [
            TripLeg(
                payPeriod: "PP26-03",
                pairing: "A70878",
                leg: 3,
                flight: "184",
                depAirport: "NRT",
                depLocal: "2026-03-08 20:20",
                arrAirport: "HNL",
                arrLocal: "2026-03-08 08:10",
                status: "CML",
                block: "6:50"
            )
        ]
        let open2603 = [
            OpenTimeTrip(
                payPeriod: "PP26-03",
                pairing: "A70788",
                startLocal: "2026-02-23 22:01",
                endLocal: "2026-03-03 22:23",
                route: "ANC SDF DWC CGN HKG",
                credit: "51:18",
                requestType: "PO",
                status: "-"
            )
        ]

        return [
            PayPeriodSchedule(
                id: "PP26-02",
                label: "PP26-02",
                tripCount: 2,
                legCount: 4,
                openTimeCount: 7,
                updatedAt: Date(),
                legs: legs2602,
                openTimeTrips: open2602
            ),
            PayPeriodSchedule(
                id: "PP26-03",
                label: "PP26-03",
                tripCount: 2,
                legCount: 9,
                openTimeCount: 60,
                updatedAt: Date(),
                legs: legs2603,
                openTimeTrips: open2603
            )
        ]
    }

    func applyDebugLaunchOverridesIfNeeded() {
        let arguments = ProcessInfo.processInfo.arguments

        if BrowserImportUITestFixture.usesLocalServices {
            crewAccessSchedules = []
            bidproSchedules = []
            schedules = []
        }

        if let markerIndex = arguments.firstIndex(of: "UITEST_HOME_WIDGET_SCENARIO"),
           arguments.indices.contains(markerIndex + 1),
           let scenario = HomeWidgetDebugAcceptanceScenario(rawValue: arguments[markerIndex + 1]) {
            Task { [weak self] in
                await self?.startDebugHomeWidgetAcceptanceFixture(scenario: scenario)
            }
        }

        if arguments.contains("UITEST_TIMELINE_SEED") {
            isOpenTimeDemoMode = false
            let seededCrewSchedules = Self.uiTestTimelineSchedules
            crewAccessSchedules = seededCrewSchedules
            bidproSchedules = []
            schedules = seededCrewSchedules
            lastSyncAt = Date(timeIntervalSince1970: 1_767_494_400) // 2026-01-06T00:00:00Z
            lastImportSummaryMessage = nil
            errorMessage = nil
        }

        if arguments.contains("UITEST_LOGGED_OUT_VERIFIED") {
            isOpenTimeDemoMode = false
            let recordName = currentCloudKitRecordName ?? "UITEST-LOCAL-IDENTITY"
            currentCloudKitRecordName = recordName
            verifiedIdentity = VerifiedIdentityProfile(
                cloudKitRecordName: recordName,
                name: "UI Test Pilot",
                gemsID: "UT1001",
                domicile: "ANC",
                equipment: "747",
                seat: "FO",
                dateOfHire: "01/01/2020",
                isAdminEligible: false,
                adminPolicyFingerprint: nil,
                verifiedAt: Date(timeIntervalSince1970: 1_767_494_400)
            )
            authStatus = .loggedOut
            clearSessionCookiesForUITest()  // Ensure syncTapped() shows login sheet immediately
            errorMessage = nil
            isShowingLoginSheet = false
            didLastFetchFail = false
        }

        if NativeLayoutUITestFixture.isEnabled {
            let seeded = NativeLayoutUITestFixture.payloads.compactMap {
                Self.buildCrewAccessSchedule(from: $0, modifiedAt: NativeLayoutUITestFixture.referenceDate, domicile: "ANC")
            }
            crewAccessSchedules = seeded
            bidproSchedules = []
            schedules = seeded
            lastSyncAt = NativeLayoutUITestFixture.referenceDate
            UserDefaults.standard.set(NativeLayoutUITestFixture.isDark ? AppearanceMode.dark.rawValue : AppearanceMode.light.rawValue, forKey: "appearance_mode")
            if NativeLayoutUITestFixture.screen == "preview", let payload = NativeLayoutUITestFixture.payloads.first,
               let schedule = seeded.first {
                pendingImport = PendingImport(
                    id: UUID(), source: .crewAccessPDF, sourceFileName: "Synthetic-visual-QA.pdf",
                    tripId: payload.tripId, tripDate: payload.tripInformationDate,
                    parsedSchedule: schedule, jsonPayload: payload, warnings: [], errors: [],
                    createdAt: NativeLayoutUITestFixture.referenceDate,
                    rawExtractStats: RawExtractStats(pageCount: 1, characterCount: 100, lineCount: 10)
                )
            }
        }

        if arguments.contains("UITEST_OPENTIME_DEMO") {
            isOpenTimeDemoMode = true
        }
    }

    private static var uiTestTimelineSchedules: [PayPeriodSchedule] {
        // Keep this fixture ahead of the wall clock: the Next Report strip only renders before a
        // future report time. A fixed historical schedule silently turned this UI test into a
        // permanent failure once June 2026 passed.
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let start = utcCalendar.date(byAdding: .day, value: 2, to: Date()) ?? Date().addingTimeInterval(2 * 86_400)
        let outboundArrival = start.addingTimeInterval(6 * 3_600)
        let returnDeparture = start.addingTimeInterval(24 * 3_600)
        let returnArrival = start.addingTimeInterval(32 * 3_600)

        let utcFormatter = ISO8601DateFormatter()
        utcFormatter.formatOptions = [.withInternetDateTime]
        utcFormatter.timeZone = TimeZone(secondsFromGMT: 0)

        let localFormatter = DateFormatter()
        localFormatter.calendar = utcCalendar
        localFormatter.locale = Locale(identifier: "en_US_POSIX")
        localFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        localFormatter.dateFormat = "yyyy-MM-dd HH:mm"

        let firstLegs = [
            TripLeg(
                payPeriod: "CA26-01-A70001",
                pairing: "A70001",
                leg: 1,
                flight: "063",
                depAirport: "ANC",
                depLocal: localFormatter.string(from: start),
                arrAirport: "SDF",
                arrLocal: localFormatter.string(from: outboundArrival),
                depUTC: utcFormatter.string(from: start),
                arrUTC: utcFormatter.string(from: outboundArrival),
                status: "-",
                block: "6:15"
            ),
            TripLeg(
                payPeriod: "CA26-01-A70001",
                pairing: "A70001",
                leg: 2,
                flight: "108",
                depAirport: "SDF",
                depLocal: localFormatter.string(from: returnDeparture),
                arrAirport: "ANC",
                arrLocal: localFormatter.string(from: returnArrival),
                depUTC: utcFormatter.string(from: returnDeparture),
                arrUTC: utcFormatter.string(from: returnArrival),
                status: "-",
                block: "8:00"
            )
        ]

        return [
            PayPeriodSchedule(
                id: "CA26-01-A70001",
                label: "CA26-01-A70001",
                tripCount: 1,
                legCount: firstLegs.count,
                openTimeCount: 0,
                updatedAt: Date(timeIntervalSince1970: 1_767_494_400),
                legs: firstLegs,
                openTimeTrips: []
            )
        ]
    }
}

/// Account-free local content for the consecutive-import WKWebView regression.
/// Only the explicit DEBUG launch argument supplies it; normal navigation stays URL-driven.
enum BrowserImportUITestFixture {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("UITEST_LOCAL_BROWSER_IMPORT") }
    static var usesLocalServices: Bool { isEnabled || NativeLayoutUITestFixture.isEnabled }
    static let sessionID = UUID().uuidString
    static var importsDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("LocalBrowserImport-" + sessionID, isDirectory: true)
    }

    @MainActor
    static func makeViewModel() -> AppViewModel {
        let directory = importsDirectory.deletingLastPathComponent().appendingPathComponent("LocalUITest-" + sessionID, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "TDH.LocalUITest." + sessionID)!
        let manualEventStore = ManualEventStore(defaults: defaults, directory: directory)
        if NativeLayoutUITestFixture.editableDraftsEnabled,
           let snapshot = try? NativeLayoutUITestFixture.editableEvents() {
            try? manualEventStore.save(snapshot)
        }
        let database = LocalUITestCloudDatabase()
        let inbox = TDHExportInboxCloudKitService(
            isFeatureEnabled: { false }, now: { Date() }, minimumScanInterval: 60,
            readZone: { .success(()) },
            readChanges: { _, _, _ in .success(TDHExportInboxRecordZonePage(modificationResultsByID: [:], nextCursor: .test(0), moreComing: false)) },
            readRecords: { _, _ in .success([:]) }
        )
        if NativeLayoutUITestFixture.isEnabled {
            try? FileManager.default.createDirectory(at: importsDirectory, withIntermediateDirectories: true)
            for payload in NativeLayoutUITestFixture.payloads {
                let url = importsDirectory.appendingPathComponent(payload.tripInformationDate + "_" + payload.tripId + ".json")
                try? JSONEncoder().encode(payload).write(to: url, options: .atomic)
            }
        }
        return AppViewModel(
            syncService: LocalUITestSyncService(), authService: LocalUITestAuthService(),
            cacheService: ScheduleCacheService(defaults: defaults, directory: directory),
            notificationService: LocalUITestNotificationService(),
            friendScheduleCloudKitService: FriendScheduleCloudKitService(databaseProvider: { database }),
            gemsVerificationCloudKitService: GEMSVerificationCloudKitService(databaseProvider: { database }),
            deviceScheduleCloudKitService: DeviceScheduleCloudKitService(databaseProvider: { database }),
            manualEventCloudKitService: ManualEventCloudKitService(databaseProvider: { database }),
            crewAccessImportCloudKitService: CrewAccessImportCloudKitService(databaseProvider: { database }),
            tdhExportInboxCloudKitService: inbox,
            tdhExportInboxCleanupStore: TDHExportInboxCleanupStore(fileURL: directory.appendingPathComponent("cleanup.json")),
            tdhExportInboxDeleteClient: LocalUITestInboxDeleteClient(),
            profileCloudKitService: ProfileCloudKitService(databaseProvider: { database }),
            keychainService: LocalUITestKeychain(),
            manualEventStore: manualEventStore,
            syncStateDefaults: defaults,
            flightCountdownCoordinator: FlightCountdownCoordinator(snapshotClient: LocalUITestWidgetClient()),
            crewAccessImportsDirectory: importsDirectory,
            retentionReferenceDate: { Date(timeIntervalSince1970: 1_781_395_200) }
        )
    }

    private static var popupControl: String {
        guard ProcessInfo.processInfo.arguments.contains("UITEST_LAYOUT_POPUP") else { return "" }
        return #"""
        <button onclick="openLayoutPopup()">Open layout popup</button>
        <p id="focusCounter">Page focus events: 0</p>
        <script>var focusEvents=0;window.addEventListener('focus',e=>{if(e.target!==window)return;focusEvents++;
        document.getElementById('focusCounter').textContent='Page focus events: '+focusEvents;});
        function openLayoutPopup(){const w=window.open('about:blank','TDHLayoutPopup');
        w.document.open();w.document.write('<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><style>html{color-scheme:light dark}body{font:18px -apple-system;margin:0;padding:12px;box-sizing:border-box;border:2px solid #2784da}button{font:inherit;min-height:44px}</style><body><h1>Layout report popup</h1><p id="initial"></p><p id="size"></p><button onclick="window.close()">Close report</button></body>');w.document.close();
        w.document.getElementById('initial').textContent='Initial popup viewport: '+w.innerWidth+' × '+w.innerHeight;
        function paint(){if(w.document.getElementById('size'))w.document.getElementById('size').textContent='Popup viewport: '+w.innerWidth+' × '+w.innerHeight;}
        w.addEventListener('resize',paint);paint();}</script>
        """#
    }

    private static var distinctTripControls: String {
        guard ProcessInfo.processInfo.arguments.contains("UITEST_BROWSER_DISTINCT_TRIPS") else { return "" }
        return """
        <p><button onclick="makePDF(0)">Import Trip A</button>
        <button onclick="makePDF(1)">Import Trip B</button>
        <button onclick="makePDF(2)">Import Trip C</button></p>
        <p id="scrollCounter">Scroll clicks: 0</p>
        <div style="height:1200px">Synthetic scroll content</div>
        <button onclick="scrollClicks++;document.getElementById('scrollCounter').textContent='Scroll clicks: '+scrollClicks">Bottom interaction</button>
        <a href="#top">Return to top</a>
        """
    }

    static var html: String? {
        guard usesLocalServices else { return nil }
        return #"""
        <!doctype html><html><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html{color-scheme:light dark}body{font:18px -apple-system;margin:0;padding:12px;box-sizing:border-box;border:2px solid #2784da;min-height:100vh}button{font:inherit;min-height:44px;padding:10px;max-width:100%}h1{font-size:22px}p{overflow-wrap:anywhere}</style>
        <body id="top"><h1>Synthetic CrewAccess Roster</h1>
        <button onclick="clicks++;document.getElementById('counter').textContent='Parent clicks: '+clicks">Parent interaction</button>
        <p id="counter">Parent clicks: 0</p>
        <button onclick="makePDF()">Import synthetic trip</button><p id="run">Imports requested: 0</p>
        <p id="viewport"></p><script>
        var clicks=0,runs=0,scrollClicks=0;
        var pdf="JVBERi0xLjQKJeLjz9MKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFszIDAgUl0gL0NvdW50IDEgPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCA3OTIgNjEyXSAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GMSA0IDAgUiA+PiA+PiAvQ29udGVudHMgNSAwIFIgPj4KZW5kb2JqCjQgMCBvYmoKPDwgL1R5cGUgL0ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNlRm9udCAvQ291cmllciA+PgplbmRvYmoKNSAwIG9iago8PCAvTGVuZ3RoIDIzOTIgPj4Kc3RyZWFtCkJUCi9GMSA4IFRmCjEwIFRMCjM2IDU3MCBUZAooVHJpcERhdGFIdWIgQXBwIFJldmlldyBTYW1wbGUpIFRqClQqCigpIFRqClQqCihUcmlwIEluZm9ybWF0aW9uKSBUagpUKgooRGF0ZTogICAgICAgICAxNEp1bjIwMjYpIFRqClQqCigpIFRqClQqCihUcmlwIElkOiBBMDAwMDEgMTRKdW4yMDI2KSBUagpUKgooRGF5ICAgICAgICAgICAgIEZsaWdodCAgICAgICAgICAgRGVwYXJ0dXJlLUFycml2YWwgICAgICAgICAgICAgICAgICAgICAgICAgICAgU3RhcnQgICAgICAgICAgICAgICBTdGFydFwoTFRcKSAgICAgICAgICAgIEVuZCAgICAgICAgICAgIEVuZFwoTFRcKSAgIEJsb2NrIEEvQyBDbnggUE5SIERIIFJlbWFyaykgVGoKVCoKKCAgICAgICAgICAgICAgICBEdXR5IHN0YXJ0ICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgIDEyOjAwICAgICAgICAgICAgICAgMDQ6MDApIFRqClQqCigxIFN1ICAgICAgICAgICAgMDAxICAgICAgICAgICAgICBBTkMtQ1ZHICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAxMzowMCAgICAgICAgICAgICAgIDA1OjAwICAgICAgICAgICAgICAgIDE5OjAwICAgICAgICAgIDE1OjAwICAgICAwNjowMCAgIDc0NykgVGoKVCoKKCAgICAgICAgICAgICAgICBEdXR5IGVuZCAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgMTk6MzAgICAgICAgICAgMTU6MzApIFRqClQqCihEdXR5IHRvdGFscyAgICAgVGltZTogNzozMCAgICAgICBCbG9jazogNjowMCAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICBSZXN0OiAxNDozMCkgVGoKVCoKKEhvdGVsIGRldGFpbHMgICBTdGF0dXM6IEJPT0tFRCAgIEhvdGVsOiBIb2xpZGF5IElubiAgICAgICAgICAgICAgICAgICAgICAgICAgIEhvdGVsIFRyYW5zcG9ydDopIFRqClQqCiggICAgICAgICAgICAgICAgRHV0eSBzdGFydCAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAwOTowMCAgICAgICAgICAgICAgIDA1OjAwKSBUagpUKgooMiBNbyAgICAgICAgICAgIDAwMiAgICAgICAgICAgICAgQ1ZHLUhORCAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgMTA6MDAgICAgICAgICAgICAgICAwNjowMCAgICAgICAgICAgICAgICAyMjowMCAgICAgICAgICAwNzowMCAgICAgMTI6MDAgICA3NDcpIFRqClQqCiggICAgICAgICAgICAgICAgRHV0eSBlbmQgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgIDIyOjMwICAgICAgICAgIDA3OjMwKSBUagpUKgooRHV0eSB0b3RhbHMgICAgIFRpbWU6IDEzOjMwICAgICAgQmxvY2s6IDEyOjAwICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgUmVzdDogMjQ6MzApIFRqClQqCihIb3RlbCBkZXRhaWxzICAgU3RhdHVzOiBCT09LRUQgICBIb3RlbDogVG9reXUgSGFuZWRhICAgICAgICAgICAgICAgICAgICAgICAgICBIb3RlbCBUcmFuc3BvcnQ6KSBUagpUKgooICAgICAgICAgICAgICAgIER1dHkgc3RhcnQgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgMjM6MDAgICAgICAgICAgICAgICAwODowMCkgVGoKVCoKKDMgV2UgICAgICAgICAgICBESCA1WDAwMyAgICAgICAgIEhORC1BTkMgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgIDAwOjMwICAgICAgICAgICAgICAgMDk6MzAgICAgICAgICAgICAgICAgMDk6MzAgICAgICAgICAgMDE6MzAgICAgIDA5OjAwICAgNzQ3KSBUagpUKgooICAgICAgICAgICAgICAgIER1dHkgZW5kICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAxMDowMCAgICAgICAgICAwMjowMCkgVGoKVCoKKER1dHkgdG90YWxzICAgICBUaW1lOiAxMTowMCAgICAgIEJsb2NrOiA5OjAwICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgIFJlc3Q6KSBUagpUKgooQ3JldyBvbiB0cmlwIC0gXCgwXCkpIFRqClQqCihQb3MgU2VuaW9yaXR5IENyZXcgSUQgICAgTmFtZSkgVGoKVCoKKE5vIGNyZXcgYXNzaWduZWQgZm9yIHRoaXMgc2FtcGxlLiBHRU1TIElEIGFuZCBOYW1lOiBOb25lKSBUagpUKgooQ3JlYXRlZCAxNEp1bjIwMjYgMDA6MDAgXChVVENcKSBieSBUcmlwRGF0YUh1YikgVGoKVCoKKCkgVGoKVCoKKFRoaXMgUERGIGlzIHN5bnRoZXRpYyBzYW1wbGUgZGF0YSBmb3IgQXBwIFN0b3JlIFJldmlldyBvbmx5LikgVGoKVCoKRVQKZW5kc3RyZWFtCmVuZG9iagp4cmVmCjAgNgowMDAwMDAwMDAwIDY1NTM1IGYgCjAwMDAwMDAwMTUgMDAwMDAgbiAKMDAwMDAwMDA2NCAwMDAwMCBuIAowMDAwMDAwMTIxIDAwMDAwIG4gCjAwMDAwMDAyNDcgMDAwMDAgbiAKMDAwMDAwMDMxNSAwMDAwMCBuIAp0cmFpbGVyCjw8IC9TaXplIDYgL1Jvb3QgMSAwIFIgPj4Kc3RhcnR4cmVmCjI3NTkKJSVFT0YK";
        function showViewport(){document.getElementById('viewport').textContent='Viewport: '+window.innerWidth+' × '+window.innerHeight;}
        window.addEventListener('resize',showViewport);showViewport();
        function makePDF(tripIndex=0){runs++;document.getElementById('run').textContent='Imports requested: '+runs;
        const raw=atob(pdf).replaceAll('A00001',['A00001','B00002','C00003'][tripIndex])
          .replaceAll('14Jun2026',['14Jun2026','21Jun2026','28Jun2026'][tripIndex]);
        const bytes=Uint8Array.from(raw,c=>c.charCodeAt(0));
        const blob=new Blob([bytes,'\n% tdh-local-import-\#(sessionID)-'+runs],{type:'application/pdf'});
        window.reportWindow=window.open(URL.createObjectURL(blob),'TDHReport');}
        </script>\#(popupControl)\#(distinctTripControls)</body></html>
        """#
    }
}

/// These injected boundaries never construct a CKDatabase, contact a provider, or use normal cache files.
private struct LocalUITestCloudDatabase: FriendScheduleCloudKitDatabase, DeviceScheduleCloudKitDatabase,
    CrewAccessImportCloudKitDatabase, GEMSVerificationCloudKitDatabase, ProfileCloudKitDatabase, Sendable {
    func record(for recordID: CKRecord.ID) async throws -> CKRecord { throw CKError(.unknownItem) }
    func save(_ record: CKRecord) async throws -> CKRecord { record }
    func deleteRecord(withID recordID: CKRecord.ID) async throws -> CKRecord.ID { recordID }
    func records(matching query: CKQuery) async throws -> [CKRecord] { [] }
}

private struct LocalUITestKeychain: KeychainServiceProtocol {
    func save(data: Data, account: String) throws {}
    func load(account: String) throws -> Data? { nil }
    func delete(account: String) throws {}
}

private struct LocalUITestSyncService: TripBoardSyncServiceProtocol {
    func sync(cookies: [HTTPCookie]) async throws -> [PayPeriodSchedule] { throw SyncServiceError.notAuthenticated }
}

private struct LocalUITestAuthService: TripBoardAuthServiceProtocol {
    func loadPersistedCookies() -> [HTTPCookie] { [] }
    func persistCookies(_ cookies: [HTTPCookie]) throws {}
    func clearPersistedCookies() throws {}
    func isAuthenticated(url: URL?, cookies: [HTTPCookie]) -> Bool { false }
    @MainActor func currentWebKitCookies() async -> [HTTPCookie] { [] }
    @MainActor func clearWebKitCookies() async {}
}

private struct LocalUITestNotificationService: NextReportNotificationServiceProtocol {
    func authorizationStatus() async -> UNAuthorizationStatus { .denied }
    func requestAuthorization() async throws -> Bool { false }
    func invalidateNextReportNotifications() async {}
    func reschedule(schedules: [PayPeriodSchedule], notify48h: Bool, notify24h: Bool, notify12h: Bool) async -> NotificationRescheduleResult {
        NotificationRescheduleResult(requested: 0, scheduled: 0, failed: 0)
    }
}

private struct LocalUITestWidgetClient: FlightCountdownSnapshotClient {
    func persist(_ snapshot: FlightCountdownSnapshot?) async {}
    func persistHomeWidgetSchedule(_ snapshot: HomeWidgetScheduleSnapshot?) async {}
    func reloadWidgets() async {}
}

private struct LocalUITestInboxDeleteClient: TDHExportInboxDeleting {
    func currentAccountIdentityDigest() async -> String? { nil }
    func delete(_ entry: TDHExportInboxCleanupEntry) async -> TDHExportInboxDeleteOutcome { .accountMismatch }
}

/// Fixed, synthetic source data shared by both sides of the native-layout comparison.
enum NativeLayoutUITestFixture {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("UITEST_NATIVE_LAYOUT_QA") }
    static var hidesCompanyCalendarEvents: Bool {
        isEnabled && ProcessInfo.processInfo.arguments.contains("UITEST_APP_STORE_SCREENSHOTS")
    }
    static var editableDraftsEnabled: Bool { isEnabled && ProcessInfo.processInfo.arguments.contains("UITEST_LAYOUT_EDITABLE_DRAFTS") }
    static var isDark: Bool { ProcessInfo.processInfo.arguments.contains("UITEST_LAYOUT_DARK") }
    static var screen: String {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix("UITEST_LAYOUT_SCREEN_") }
            .map { String($0.dropFirst("UITEST_LAYOUT_SCREEN_".count)).lowercased() } ?? "roster"
    }
    static let referenceDate = ISO8601DateFormatter().date(from: "2026-11-25T12:00:00Z")!

    static func editableEvents() throws -> ManualEventStoreSnapshot {
        let start = ISO8601DateFormatter().date(from: "2026-11-26T15:00:00Z")!
        return try ManualEventStoreSnapshot(
            operationalEvents: [ManualOperationalEvent(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                code: .reserveA, crewBase: .anc, startUTC: start, endUTC: start.addingTimeInterval(6 * 3_600),
                createdAt: referenceDate
            )],
            personalEvents: [ManualPersonalEvent(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
                code: .other, startUTC: start.addingTimeInterval(8 * 3_600), endUTC: start.addingTimeInterval(9 * 3_600),
                createdAt: referenceDate
            )]
        )
    }

    static var payloads: [CrewAccessTripJSON] {
        [trip(id: "VQA101", start: "2026-11-27T14:00:00Z", legCount: 2),
         trip(id: "VQA900", start: "2026-11-28T14:00:00Z", legCount: 12),
         trip(id: "VQA606", start: "2026-10-20T14:00:00Z", legCount: 4)]
    }

    private static func trip(id: String, start: String, legCount: Int) -> CrewAccessTripJSON {
        let formatter = ISO8601DateFormatter()
        let first = formatter.date(from: start)!
        let items = (0..<legCount).map { index in
            let departure = first.addingTimeInterval(Double(index) * 12 * 3_600)
            let arrival = departure.addingTimeInterval(6 * 3_600)
            let origin = index.isMultiple(of: 2) ? "ANC" : "SDF"
            let destination = index.isMultiple(of: 2) ? "SDF" : "ANC"
            return CrewAccessTripItemJSON(
                sequence: index + 1, depAirport: origin, arrAirport: destination,
                deadhead: index == 2, flight: String(100 + index),
                startUtc: formatter.string(from: departure), endUtc: formatter.string(from: arrival),
                startLocalDisplay: localText(departure, airport: origin),
                endLocalDisplay: localText(arrival, airport: destination),
                originTz: zone(for: origin), destinationTz: zone(for: destination),
                timeDerivation: "utc", aircraft: "747", block: "6:00",
                stdUtc: formatter.string(from: departure), staUtc: formatter.string(from: arrival),
                atdUtc: nil, ataUtc: nil, tailNumber: nil
            )
        }
        return CrewAccessTripJSON(
            schemaVersion: 2, source: "crewaccess_print_pdf", sourceVersion: "1", mappingVersion: "1",
            generatedAt: formatter.string(from: referenceDate), tripId: id,
            tripInformationDate: String(start.prefix(10)), creditTime: "18:00", tripDays: String((legCount + 1) / 2),
            tafb: nil, dutyTotals: [], hotelDetails: [], crew: [], items: items
        )
    }

    private static func zone(for airport: String) -> String {
        airport == "ANC" ? "America/Anchorage" : "America/Kentucky/Louisville"
    }

    private static func localText(_ date: Date, airport: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: zone(for: airport))
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

/// Read-only geometry evidence, compiled only in DEBUG and mounted only by the QA launch flag.
struct NativeLayoutMetricsProbe: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        GeometryReader { geometry in
            Color.clear
                .onAppear { record(geometry) }
                .onChange(of: geometry.size) { _, _ in record(geometry) }
                .onChange(of: horizontalSizeClass) { _, _ in record(geometry) }
                .onChange(of: verticalSizeClass) { _, _ in record(geometry) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func record(_ geometry: GeometryProxy) {
        let data: [String: Any] = [
            "screen": NativeLayoutUITestFixture.screen,
            "pendingImportID": viewModel.pendingImport?.id.uuidString ?? "",
            "scheduleIDs": viewModel.crewAccessSchedules.map(\.id),
            "width": geometry.size.width, "height": geometry.size.height,
            "safeArea": ["top": geometry.safeAreaInsets.top, "bottom": geometry.safeAreaInsets.bottom,
                         "leading": geometry.safeAreaInsets.leading, "trailing": geometry.safeAreaInsets.trailing],
            "horizontalSizeClass": horizontalSizeClass.map { $0 == .regular ? "regular" : "compact" } ?? "unspecified",
            "verticalSizeClass": verticalSizeClass.map { $0 == .regular ? "regular" : "compact" } ?? "unspecified"
        ]
        if let encoded = try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys, .prettyPrinted]) {
            try? encoded.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("native-layout-metrics.json"), options: .atomic)
            let appearance = NativeLayoutUITestFixture.isDark ? "dark" : "light"
            let name = "native-layout-" + appearance + "-" + NativeLayoutUITestFixture.screen + "-metrics.json"
            try? encoded.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(name), options: .atomic)
        }
    }
}

struct NativeCalendarQAMetadata: ViewModifier {
    let value: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if NativeLayoutUITestFixture.isEnabled {
            content.accessibilityValue(value)
                .onChange(of: value, initial: true) { _, updated in
                    try? Data(updated.utf8).write(
                        to: FileManager.default.temporaryDirectory.appendingPathComponent("native-calendar-state.json"),
                        options: .atomic
                    )
                }
        } else {
            content
        }
    }
}
#endif
