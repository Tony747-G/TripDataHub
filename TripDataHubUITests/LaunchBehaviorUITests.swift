import UIKit
import XCTest

final class LaunchBehaviorUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_timelineLaunchShowsNextReportCountdownBeforeDateHeaderBetweenTrips() {
        let app = XCUIApplication()
        app.launchArguments += ["UITEST_TIMELINE_SEED"]
        app.launch()

        // The launch fixture is deliberately relative to the test clock, so the day ID must not
        // be hard-coded. This finds the first rendered Timeline day header by its stable prefix.
        let dateHeader = app.staticTexts.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "timeline.dayHeader.")
        ).firstMatch
        XCTAssertTrue(dateHeader.waitForExistence(timeout: 10))

        let nextReportCountdown = app.staticTexts.matching(
            identifier: "timeline.nextReportCountdown"
        ).firstMatch
        XCTAssertTrue(nextReportCountdown.waitForExistence(timeout: 5))
        XCTAssertTrue(nextReportCountdown.isHittable)

        let reportPrefix = app.staticTexts.matching(
            NSPredicate(
                format: "identifier == %@ AND label BEGINSWITH %@",
                "timeline.nextReportCountdown",
                "Report in"
            )
        ).firstMatch
        XCTAssertTrue(reportPrefix.waitForExistence(timeout: 5))
        XCTAssertLessThan(nextReportCountdown.frame.minY, dateHeader.frame.minY)
    }

    func test_settingsLoggedOutStateShowsTripBoardLoginAction() {
        let app = XCUIApplication()
        app.launchArguments += ["UITEST_LOGGED_OUT_VERIFIED"]
        app.launch()

        openSettings(in: app)

        let loginButton = scrollToTripBoardAction(in: app)
        XCTAssertTrue(loginButton.waitForExistence(timeout: 5))
        XCTAssertEqual(loginButton.label, "TripBoard Log-in")
    }

    func test_settingsHidesInternalDemoAndDiagnosticsControls() {
        let app = XCUIApplication()
        app.launchArguments += ["UITEST_LOGGED_OUT_VERIFIED"]
        app.launch()

        openSettings(in: app)

        XCTAssertFalse(app.switches["settings.openTimeDemoMode"].exists)
        XCTAssertFalse(app.staticTexts["Sync Diagnostics"].exists)

        let tripBoardButton = scrollToTripBoardAction(in: app)
        XCTAssertTrue(tripBoardButton.waitForExistence(timeout: 5))
        XCTAssertEqual(tripBoardButton.label, "TripBoard Log-in")
    }

    func test_phoneNavigationUsesExpandableMenuWithoutTabBar() {
        let app = XCUIApplication()
        app.launchArguments += ["UITEST_TIMELINE_SEED"]
        app.launch()

        XCTAssertEqual(app.tabBars.count, 0)

        let menuButton = app.buttons["Open Menu"]
        XCTAssertTrue(menuButton.waitForExistence(timeout: 5))
        menuButton.tap()

        XCTAssertTrue(app.buttons["Timeline"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Browser"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Add Event"].exists)
        XCTAssertTrue(app.buttons["Settings"].exists)

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "iPhone expandable navigation menu"
        screenshot.lifetime = .keepAlways
        add(screenshot)

    }

    /// Calendar is a required iPad workspace surface. It is deliberately hidden from the iPhone
    /// floating menu while that phone UI is redesigned, so this test is skipped on iPhone and must
    /// be run against an iPadOS Simulator in CI/release verification.
    func test_iPadCalendarShowsCurrentBidPeriod() throws {
        try XCTSkipUnless(
            UIDevice.current.userInterfaceIdiom == .pad,
            "The Calendar UI is verified on iPadOS only."
        )

        let app = XCUIApplication()
        app.launchArguments += ["UITEST_TIMELINE_SEED"]
        app.launch()

        // Match any bid-period header rather than a hardcoded id: the calendar opens on today's
        // BP, so a literal such as BP26-04 becomes stale at the next bid-period transition.
        let bidPeriodHeader = app.staticTexts
            .matching(NSPredicate(format: "label MATCHES %@", #"BP\d{2}-\d{2}"#))
            .firstMatch
        XCTAssertTrue(bidPeriodHeader.waitForExistence(timeout: 10))

        let calendarScreenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        calendarScreenshot.name = "iPad calendar layout"
        calendarScreenshot.lifetime = .keepAlways
        add(calendarScreenshot)
    }

    private func openSettings(in app: XCUIApplication) {
        let menuButton = app.buttons["Open Menu"]
        XCTAssertTrue(menuButton.waitForExistence(timeout: 5))
        menuButton.tap()

        let settingsButton = app.buttons["Settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 2))
        settingsButton.tap()
    }

    private func scrollToTripBoardAction(in app: XCUIApplication) -> XCUIElement {
        let action = app.buttons["settings.tripboardAction"]
        var remainingScrolls = 6
        while (!action.exists || !action.isHittable) && remainingScrolls > 0 {
            app.swipeUp()
            remainingScrolls -= 1
        }
        return action
    }

}

final class BrowserImportInteractionUITests: XCTestCase {

    func test_threeDistinctImportsAndReplacementsRetainScrollingAndNavigation() throws {
        try exerciseDistinctTrips(diagnostics: false)
    }

    func test_diagnosticsObserveCancellationAndThreeDistinctImportReplaceCycles() throws {
        throw XCTSkip("Requires the explicitly compiled browser diagnostic build")
    }

    private func exerciseDistinctTrips(diagnostics: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UITEST_LOGGED_OUT_VERIFIED", "UITEST_LOCAL_BROWSER_IMPORT", "UITEST_BROWSER_DISTINCT_TRIPS"]
        if diagnostics { app.launchArguments.append("TDH_BROWSER_DIAGNOSTICS") }
        app.launch()
        let parent = app.buttons["Parent interaction"]
        XCTAssertTrue(parent.waitForExistence(timeout: 15))
        var deliveries = 0
        if diagnostics {
            app.buttons["Import Trip A"].tap()
            deliveries += 1
            XCTAssertTrue(app.navigationBars["Import Preview"].waitForExistence(timeout: 20))
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Import Preview"].waitForNonExistence(timeout: 10))
        }
        for (round, trip) in ["A", "B", "C", "A", "B", "C"].enumerated() {
            app.buttons["Import Trip " + trip].tap()
            deliveries += 1
            XCTAssertTrue(app.navigationBars["Import Preview"].waitForExistence(timeout: 20))
            if round < 3 {
                XCTAssertTrue(app.buttons["Import"].waitForExistence(timeout: 5))
                app.buttons["Import"].tap()
            } else {
                app.buttons["Replace Trip"].firstMatch.tap()
                XCTAssertTrue(app.alerts["Replace Existing Trip?"].waitForExistence(timeout: 5))
                app.alerts["Replace Existing Trip?"].buttons["Replace Trip"].tap()
            }
            XCTAssertTrue(app.navigationBars["Import Preview"].waitForNonExistence(timeout: 20))
            XCTAssertTrue(parent.isHittable)
            parent.tap()
            XCTAssertTrue(app.staticTexts["Parent clicks: \(round + 1)"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Imports requested: \(deliveries)"].exists)
            let bottom = app.buttons["Bottom interaction"]
            for _ in 0..<5 where !bottom.isHittable { app.webViews.firstMatch.swipeUp() }
            XCTAssertTrue(bottom.isHittable, "Actual WK scrolling must reach the bottom control")
            bottom.tap()
            app.links["Return to top"].tap()
            XCTAssertTrue(parent.isHittable, "Anchor navigation must return to the same parent page")
            XCTAssertTrue(app.staticTexts["Scroll clicks: \(round + 1)"].exists)
        }
    }

    func test_parentRespondsAfterNewImportAndTwoReplacementsWithoutReload() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UITEST_LOGGED_OUT_VERIFIED", "UITEST_LOCAL_BROWSER_IMPORT"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Browser"].waitForExistence(timeout: 15))
        let parent = app.buttons["Parent interaction"]
        XCTAssertTrue(parent.waitForExistence(timeout: 15))
        for round in 1...3 {
            app.buttons["Import synthetic trip"].tap()
            XCTAssertTrue(app.navigationBars["Import Preview"].waitForExistence(timeout: 20))
            if round == 1 {
                XCTAssertTrue(app.buttons["Import"].waitForExistence(timeout: 5))
                app.buttons["Import"].tap()
            } else {
                XCTAssertTrue(app.buttons["Replace Trip"].firstMatch.waitForExistence(timeout: 5))
                app.buttons["Replace Trip"].firstMatch.tap()
                XCTAssertTrue(app.alerts["Replace Existing Trip?"].waitForExistence(timeout: 5))
                app.alerts["Replace Existing Trip?"].buttons["Replace Trip"].tap()
            }
            XCTAssertTrue(app.navigationBars["Import Preview"].waitForNonExistence(timeout: 20))
            XCTAssertTrue(parent.waitForExistence(timeout: 5))
            XCTAssertTrue(parent.isHittable)
            parent.tap()
            XCTAssertTrue(app.staticTexts["Parent clicks: \(round)"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Imports requested: \(round)"].exists, "parent DOM state must survive without reload")
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = "Local WKWebView interaction after import \(round)"
            capture.lifetime = .keepAlways
            add(capture)
        }
    }

    /// A swipe used to hide the Preview without ending its import, so the next import was refused.
    /// Each later Preview appearing proves that the explicit choice before it really ended that import.
    func test_pendingPreviewCannotBeSwipedAwayAndEveryExplicitChoiceStillWorks() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UITEST_LOGGED_OUT_VERIFIED", "UITEST_LOCAL_BROWSER_IMPORT"]
        app.launch()
        let button = app.buttons["Import synthetic trip"]
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        // XCUITest can report a stale position for page content once a sheet has covered it.
        let importTrip = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: button.frame.midX, dy: button.frame.midY))
        let preview = app.navigationBars["Import Preview"]
        for (round, choice) in ["Cancel", "Import", "Replace Trip", "Cancel"].enumerated() {
            let step = "round \(round + 1), \(choice)"
            importTrip.tap()
            XCTAssertTrue(preview.waitForExistence(timeout: 20), step)
            let start = preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 600)),
                        withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertFalse(preview.waitForNonExistence(timeout: 3), "\(step): a swipe must not hide a pending import")
            let control = app.buttons[choice].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 5), step)
            control.tap()
            if choice == "Replace Trip" {
                let alert = app.alerts["Replace Existing Trip?"]
                XCTAssertTrue(alert.waitForExistence(timeout: 5), step)
                alert.buttons["Replace Trip"].tap()
            }
            XCTAssertTrue(preview.waitForNonExistence(timeout: 20), step)
            XCTAssertTrue(app.staticTexts["Imports requested: \(round + 1)"].waitForExistence(timeout: 5), step)
        }
    }

    /// CrewAccess freezes when the page is not told it has focus again, so tapping the page afterwards
    /// proves nothing here: only the page's own `focus` count shows that the handoff happened.
    func test_pageRegainsFocusOnceAfterThePopupIsClosedOrSwipedAway() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UITEST_LOGGED_OUT_VERIFIED", "UITEST_LOCAL_BROWSER_IMPORT", "UITEST_LAYOUT_POPUP"]
        app.launch()
        let parent = app.buttons["Parent interaction"]
        XCTAssertTrue(parent.waitForExistence(timeout: 15))
        parent.tap()

        let counter = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Page focus events: ")
        ).firstMatch
        let popupBar = app.navigationBars["Print Preview"]
        for (round, swipes) in [false, true, true, false].enumerated() {
            XCTAssertTrue(counter.waitForExistence(timeout: 5))
            let before = Int(counter.label.split(separator: " ").last ?? "") ?? -1
            app.buttons["Open layout popup"].tap()
            XCTAssertTrue(popupBar.waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["Close report"].waitForExistence(timeout: 10))
            if swipes {
                let start = popupBar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 600)),
                            withVelocity: .fast, thenHoldForDuration: 0)
            } else {
                popupBar.buttons["Close"].tap()
            }
            XCTAssertTrue(popupBar.waitForNonExistence(timeout: 10))
            let how = "round \(round + 1), \(swipes ? "swipe" : "Close")"
            XCTAssertTrue(app.staticTexts["Page focus events: \(before + 1)"].waitForExistence(timeout: 5), how)
            parent.tap()
            XCTAssertTrue(app.staticTexts["Parent clicks: \(round + 2)"].waitForExistence(timeout: 5), how)
            XCTAssertTrue(app.staticTexts["Page focus events: \(before + 1)"].exists, "\(how): only one handoff")
        }
    }
}

/// Captures actual device layouts. Native Device Hub pose changes happen outside this test;
/// launch flags select synthetic content/appearance only, never geometry or size classes.
final class NativeLayoutCaptureUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func test_capturePrincipalScreensLight() { capturePrincipalScreens(dark: false) }
    func test_capturePrincipalScreensDark() { capturePrincipalScreens(dark: true) }

    private func frameData(_ rect: CGRect) -> [String: Double] {
        ["x": Double(rect.minX), "y": Double(rect.minY), "width": Double(rect.width), "height": Double(rect.height)]
    }

    private func capturePrincipalScreens(dark: Bool) {
        let appearance = dark ? "dark" : "light"
        for screen in ["roster", "menu", "browser", "preview", "settings"] {
            let app = XCUIApplication()
            app.launchArguments = ["UITEST_NATIVE_LAYOUT_QA", "UITEST_LOGGED_OUT_VERIFIED",
                                   dark ? "UITEST_LAYOUT_DARK" : "UITEST_LAYOUT_LIGHT",
                                   "UITEST_LAYOUT_SCREEN_" + screen.uppercased()]
            app.launch()
            let ready: XCUIElement
            switch screen {
            case "browser": ready = app.buttons["Parent interaction"]
            case "preview": ready = app.navigationBars["Import Preview"]
            case "settings": ready = app.staticTexts["Settings"].firstMatch
            case "menu": ready = app.buttons["Close Menu"]
            default: ready = app.buttons["Open Menu"]
            }
            XCTAssertTrue(ready.waitForExistence(timeout: 15), "Native QA surface: " + screen)
            if screen == "roster" || screen == "menu" {
                let populated: XCUIElement
                if app.buttons["Previous Bid Period"].exists {
                    populated = app.buttons.matching(NSPredicate(format: "identifier CONTAINS %@", "VQA101")).firstMatch
                } else {
                    populated = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "VQA101")).firstMatch
                }
                XCTAssertTrue(populated.waitForExistence(timeout: 15), "Synthetic Trip must be rendered before capture")
                if screen == "roster" {
                    let visible = expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: populated)
                    wait(for: [visible], timeout: 15)
                }
            }
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "native-" + appearance + "-" + screen
            attachment.lifetime = .keepAlways
            add(attachment)
            var controls: [[String: Any]] = []
            for label in ["Open Menu", "Close Menu", "Timeline", "Browser", "Add Event", "Settings", "Import", "Replace Trip", "Cancel", "Not Now", "Parent interaction"] {
                let button = app.buttons[label].firstMatch
                if button.exists {
                    controls.append(["label": label, "hittable": button.isHittable, "frame": frameData(button.frame)])
                }
            }
            let report: [String: Any] = ["screen": screen, "appearance": appearance,
                                       "appFrame": frameData(app.frame), "controls": controls]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                let metrics = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
                metrics.name = "native-" + appearance + "-" + screen + "-controls"
                metrics.lifetime = .keepAlways
                add(metrics)
            }
            app.terminate()
        }
    }
}

final class RosterContinuityUITests: XCTestCase {
    func test_iPadCalendarPreservesUnsavedManualEditorThroughRotation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Expanded Calendar editor continuity regression")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["UITEST_NATIVE_LAYOUT_QA", "UITEST_LOGGED_OUT_VERIFIED", "UITEST_LAYOUT_LIGHT", "UITEST_LAYOUT_SCREEN_ROSTER", "UITEST_LAYOUT_EDITABLE_DRAFTS"]
        app.launch()
        let event = app.buttons["calendar.manual-operational.00000000-0000-0000-0000-000000000001"].firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: 15))
        event.tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.navigationBars["Edit Event"].waitForExistence(timeout: 10))
        let notes = app.descendants(matching: .any)["manual.event.notes"].firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        notes.tap()
        notes.typeText("UNSAVED-NATIVE-QA")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(app.navigationBars["Edit Event"].waitForExistence(timeout: 10))
            XCTAssertEqual(notes.value as? String, "UNSAVED-NATIVE-QA")
            keepScreenshot("Unsaved Calendar editor after rotation " + String(orientation.rawValue))
        }
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit"].waitForNonExistence(timeout: 5))
        event.tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["UNSAVED-NATIVE-QA"].exists, "A fresh model-backed detail must retain unchanged notes after Cancel")
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.navigationBars["Edit Event"].waitForExistence(timeout: 5))
        XCTAssertNotEqual(notes.value as? String, "UNSAVED-NATIVE-QA")
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
    }

    func test_iPadSidebarPreservesUnsavedFlightLogThroughRotation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Expanded Sidebar draft continuity regression")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["UITEST_NATIVE_LAYOUT_QA", "UITEST_LOGGED_OUT_VERIFIED", "UITEST_LAYOUT_LIGHT", "UITEST_LAYOUT_SCREEN_ROSTER"]
        app.launch()
        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "100"))
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Synthetic expanded Roster before Flight Log selection"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        let visibleRow = expectation(for: NSPredicate { _, _ in rows.allElementsBoundByIndex.contains { $0.isHittable } }, evaluatedWith: nil)
        wait(for: [visibleRow], timeout: 15)
        let flightRow = try XCTUnwrap(rows.allElementsBoundByIndex.first { $0.isHittable })
        flightRow.tap()
        XCTAssertTrue(app.navigationBars["Flight Log"].waitForExistence(timeout: 10))
        let registration = app.textFields["Aircraft registration"]
        XCTAssertTrue(registration.waitForExistence(timeout: 5))
        registration.tap()
        registration.typeText("NQA123")
        XCTAssertEqual(registration.value as? String, "NQA123")
        keepScreenshot("Unsaved Flight Log before Sidebar removal")
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(app.navigationBars["Flight Log"].waitForExistence(timeout: 10))
            XCTAssertEqual(registration.value as? String, "NQA123", "Rotation must retain the live unsaved draft")
            keepScreenshot("Unsaved Flight Log after rotation " + String(orientation.rawValue))
        }
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Flight Log"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(flightRow.isHittable)
        flightRow.tap()
        XCTAssertTrue(app.navigationBars["Flight Log"].waitForExistence(timeout: 5))
        XCTAssertNotEqual(registration.value as? String, "NQA123", "Close must leave the model registration unchanged without Save")
        app.buttons["Close"].firstMatch.tap()
    }

    func test_iPadCalendarPreservesNonCurrentWeekAndTripThroughRotation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad rotation regression; Duo fold continuity is verified in native Device Hub.")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["UITEST_NATIVE_LAYOUT_QA", "UITEST_LOGGED_OUT_VERIFIED", "UITEST_LAYOUT_LIGHT", "UITEST_LAYOUT_SCREEN_ROSTER"]
        app.launch()
        let calendar = app.scrollViews["roster.calendar.scroll"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 15))
        waitForState(calendar) { !$0.isEmpty && ($0["navigationPending"] as? Bool) == false && ($0["week"] as? Int ?? -1) >= 0 }
        let initialPeriod = viewportState(calendar)["centerBP"] as? String
        app.buttons["Previous Bid Period"].tap()
        waitForState(calendar) { ($0["centerBP"] as? String) == "BP26-06" && ($0["navigationPending"] as? Bool) == false }
        let start = calendar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        let end = calendar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end)
        waitForState(calendar) { ($0["anchorBP"] as? String) == "BP26-06" && ($0["week"] as? Int ?? -1) >= 1 }
        let previousTrip = app.buttons.matching(NSPredicate(format: "identifier CONTAINS %@", "VQA606")).firstMatch
        XCTAssertTrue(previousTrip.isHittable)
        previousTrip.tap()
        waitForState(calendar) { ($0["selectedTrip"] as? String)?.contains("VQA606") == true }
        let before = viewportState(calendar)
        keepScreenshot("Non-current Calendar and selected Trip before rotation")

        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            waitForState(calendar) { state in
                self.viewport(state, matches: orientation)
                    && state["anchorBP"] as? String == before["anchorBP"] as? String
                    && state["week"] as? Int == before["week"] as? Int
                    && state["selectedTrip"] as? String == before["selectedTrip"] as? String
                    && state["restoring"] as? Bool == false
                    && abs((state["fraction"] as? Double ?? -1) - (before["fraction"] as? Double ?? 0)) < 0.04
            }
            XCTAssertTrue(app.buttons["Close"].firstMatch.isHittable)
            keepScreenshot("Calendar state after rotation " + String(orientation.rawValue))
        }
        app.buttons["Close"].firstMatch.tap()
        app.buttons["Next Bid Period"].tap(withNumberOfTaps: 2, numberOfTouches: 1)
        app.buttons["Previous Bid Period"].tap()
        app.buttons["Today"].firstMatch.tap()
        waitForState(calendar) { state in
            state["centerBP"] as? String == initialPeriod && state["navigationPending"] as? Bool == false
        }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier CONTAINS %@", "VQA101")).firstMatch.isHittable)

        for _ in 0..<4 { calendar.swipeUp(velocity: .fast) }
        waitForState(calendar) { state in
            state["navigationPending"] as? Bool == false && state["restoring"] as? Bool == false
                && abs((state["currentOffset"] as? Double ?? -9999) - (state["maximumOffset"] as? Double ?? 0)) <= 2
        }
        let edgeState = viewportState(calendar)
        let endAnchor = edgeState["anchorBP"] as? String
        XCTAssertNotEqual(endAnchor, initialPeriod, "exercise the end of the rendered BP window")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            waitForState(calendar) { state in
                self.viewport(state, matches: orientation)
                    && state["anchorBP"] as? String == endAnchor
                    && state["week"] as? Int == edgeState["week"] as? Int
                    && state["restoring"] as? Bool == false
                    && abs((state["fraction"] as? Double ?? -1) - (edgeState["fraction"] as? Double ?? 0)) < 0.04
            }
        }
        keepScreenshot("Calendar restoration at the end of content")
        app.buttons["Today"].firstMatch.tap()
        waitForState(calendar) { $0["centerBP"] as? String == initialPeriod && $0["navigationPending"] as? Bool == false }

        let longTrip = app.buttons.matching(NSPredicate(format: "identifier CONTAINS %@", "VQA900")).firstMatch
        XCTAssertTrue(longTrip.isHittable)
        longTrip.tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertTrue(close.isHittable)
        XCTAssertGreaterThanOrEqual(close.frame.width, 44)
        XCTAssertGreaterThanOrEqual(close.frame.height, 44)
        XCTAssertTrue(app.buttons["Export Trip JSON"].isHittable)
        keepScreenshot("Long Trip popup bounded in landscape")
    }

    private func viewportState(_ calendar: XCUIElement) -> [String: Any] {
        guard let value = calendar.value as? String,
              let data = value.data(using: .utf8),
              let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return state
    }

    private func waitForState(_ calendar: XCUIElement, condition: @escaping ([String: Any]) -> Bool) {
        let ready = expectation(for: NSPredicate { _, _ in
            let state = self.viewportState(calendar)
            return state["nativeViewportMatches"] as? Bool == true
                && (state["maximumRowOffsetDifference"] as? Double ?? .infinity) <= 1
                && condition(state)
        }, evaluatedWith: nil)
        let result = XCTWaiter.wait(for: [ready], timeout: 15)
        if result != .completed {
            let diagnostic = XCTAttachment(string: String(describing: viewportState(calendar)))
            diagnostic.name = "Calendar state at unmet continuity condition"
            diagnostic.lifetime = .keepAlways
            add(diagnostic)
        }
        XCTAssertEqual(result, .completed, "Calendar state: \(viewportState(calendar))")
    }

    private func viewport(_ state: [String: Any], matches orientation: UIDeviceOrientation) -> Bool {
        guard let width = state["measuredWidth"] as? Double,
              let height = state["measuredHeight"] as? Double else { return false }
        return orientation.isLandscape ? width > height : height > width
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
