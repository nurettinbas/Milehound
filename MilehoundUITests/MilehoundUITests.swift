import XCTest

class MilehoundUITestCase: XCTestCase {
    private(set) var app: XCUIApplication!

    var extraLaunchArguments: [String] { [] }

    var uiTimeout: TimeInterval {
        ProcessInfo.processInfo.environment["CI"] == "true" ? 25 : 15
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-UITesting"] + extraLaunchArguments
        app.launchEnvironment["AppleLanguages"] = "(en)"
        app.launchEnvironment["AppleLocale"] = "en_US"
        addUIInterruptionMonitor(withDescription: "System permission alerts") { alert in
            let titles = [
                "Allow While Using App",
                "Allow Once",
                "Allow",
                "OK",
                "Don’t Allow",
                "Don't Allow"
            ]
            for title in titles {
                let button = alert.buttons[title]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
        app.launch()
    }

    override func tearDownWithError() throws {
        if app.state == .runningForeground || app.state == .runningBackground {
            app.terminate()
        }
        app = nil
        try super.tearDownWithError()
    }

    func tabButton(identifier: String, fallbackLabels: String...) -> XCUIElement {
        let inTabBar = app.tabBars.buttons.matching(identifier: identifier)
        if inTabBar.firstMatch.waitForExistence(timeout: 1) {
            return visibleMatch(inTabBar)
        }
        let byIdentifier = app.buttons.matching(identifier: identifier)
        if byIdentifier.firstMatch.waitForExistence(timeout: 1) {
            return visibleMatch(byIdentifier)
        }
        for label in fallbackLabels {
            let tabBarButton = app.tabBars.buttons.matching(identifier: label)
            if tabBarButton.firstMatch.waitForExistence(timeout: 0.5) {
                return visibleMatch(tabBarButton)
            }
            let button = app.buttons.matching(identifier: label)
            if button.firstMatch.waitForExistence(timeout: 0.5) {
                return visibleMatch(button)
            }
        }
        return app.buttons[fallbackLabels.first ?? identifier]
    }

    /// iPad keeps the tab bar and the sidebar in the hierarchy, so a tab identifier can match twice.
    private func visibleMatch(_ query: XCUIElementQuery) -> XCUIElement {
        query.allElementsBoundByIndex.first { $0.isHittable } ?? query.firstMatch
    }

    /// The UI test runner targets iPhone only, so `UIDevice` reports a phone even on the iPad Simulator.
    var appRunsOnPad: Bool {
        let size = app.windows.firstMatch.frame.size
        return min(size.width, size.height) >= 700
    }

    var tripsTab: XCUIElement {
        tabButton(identifier: "tab.trips", fallbackLabels: "Trips")
    }

    var statsTab: XCUIElement {
        tabButton(identifier: "tab.stats", fallbackLabels: "Statistics")
    }

    var yearTab: XCUIElement {
        tabButton(identifier: "tab.year", fallbackLabels: "Recap", "Yıllık")
    }

    var settingsTab: XCUIElement {
        tabButton(identifier: "tab.settings", fallbackLabels: "Settings")
    }

    var pairingTab: XCUIElement {
        tabButton(identifier: "tab.pairing", fallbackLabels: "Vehicles", "Pairing")
    }

    func openStatsFilterPanel() {
        let card = app.descendants(matching: .any)["stats.filters.card"]
        _ = card.waitForExistence(timeout: 5)
    }

    func revealSettingsControl(_ query: XCUIElement) {
        for _ in 0..<12 {
            if query.waitForExistence(timeout: 1), query.isHittable { return }
            if query.exists, !query.isHittable {
                app.swipeDown()
                if query.isHittable { return }
            }
            app.swipeUp()
        }
    }
}

final class MilehoundUITests: MilehoundUITestCase {

    func testAppLaunchesToTripsTab() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
    }

    /// Vehicle picker and Start share one leading capsule. iPad used to collapse
    /// that pair into a circle around the vehicle Menu and drop Start.
    func testStartCapsuleKeepsVehicleAndStartTogether() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let starts = app.buttons.matching(identifier: "shell.start")
        let start = starts.allElementsBoundByIndex.first { $0.isHittable } ?? starts.firstMatch
        let vehicle = app.descendants(matching: .any)["shell.vehicle"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: uiTimeout), "Start missing from the leading capsule")
        XCTAssertTrue(vehicle.waitForExistence(timeout: uiTimeout), "Vehicle picker missing from the leading capsule")
        XCTAssertGreaterThan(start.frame.minX, vehicle.frame.minX, "Start sits beside the vehicle picker")
        XCTAssertEqual(start.frame.midY, vehicle.frame.midY, accuracy: 16, "Start and the vehicle picker share one capsule")
        XCTAssertGreaterThan(
            start.frame.maxX - vehicle.frame.minX,
            64,
            "The leading capsule collapsed to the vehicle circle"
        )
    }

    func testTabNavigationTripsStatsSettingsPairing() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))

        statsTab.tap()
        XCTAssertTrue(app.navigationBars.element.waitForExistence(timeout: 10))

        settingsTab.tap()
        XCTAssertTrue(app.switches["settings.recordingSounds"].waitForExistence(timeout: 10))

        pairingTab.tap()
        XCTAssertTrue(app.navigationBars.element.waitForExistence(timeout: 10))

        tripsTab.tap()
        XCTAssertTrue(tripsTab.exists)
    }

    func testTripDetailSwipeBackStaysOnList() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let firstTrip = app.buttons["trips.row.first"]
        XCTAssertTrue(firstTrip.waitForExistence(timeout: uiTimeout))
        firstTrip.tap()

        let detail = app.otherElements["tripDetail.screen"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 15))
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.7))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.7))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)

        XCTAssertTrue(firstTrip.waitForExistence(timeout: 5))
        XCTAssertFalse(detail.waitForExistence(timeout: 2))
    }

    func testReadTripNotificationOpensDetail() throws {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let notifications = app.buttons["trips.notifications"]
        XCTAssertTrue(notifications.waitForExistence(timeout: uiTimeout))
        notifications.tap()
        let ended = app.staticTexts["Trip ended"].firstMatch
        guard ended.waitForExistence(timeout: 5) else {
            throw XCTSkip("No ended-trip notification in this inbox.")
        }
        ended.tap()
        XCTAssertTrue(app.otherElements["tripDetail.screen"].waitForExistence(timeout: 15))
    }

    func testTripListOpensDetail() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))

        let firstTrip = app.buttons["trips.row.first"]
        XCTAssertTrue(firstTrip.waitForExistence(timeout: uiTimeout))
        firstTrip.tap()

        XCTAssertTrue(app.otherElements["tripDetail.screen"].waitForExistence(timeout: 15))
    }

    func testSettingsRecordingSoundsToggle() {
        XCTAssertTrue(settingsTab.waitForExistence(timeout: uiTimeout))
        settingsTab.tap()
        let toggle = app.switches["settings.recordingSounds"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        XCTAssertTrue(toggle.isEnabled)
    }

    func testSettingsTipJarOpensAndCloses() {
        XCTAssertTrue(settingsTab.waitForExistence(timeout: uiTimeout))
        settingsTab.tap()
        let row = app.buttons["settings.tipJar"]
        revealSettingsControl(row)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let panel = app.descendants(matching: .any).matching(identifier: "tipJar.panel").firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        // The panel is in the tree before its opening animation ends; a gesture that early can be dropped.
        for _ in 0..<3 where panel.exists {
            panel.swipeDown(velocity: .fast)
            if panel.waitForNonExistence(timeout: 3) { break }
        }
        XCTAssertTrue(panel.waitForNonExistence(timeout: 10))
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        for _ in 0..<3 where panel.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            if panel.waitForNonExistence(timeout: 3) { break }
        }
        XCTAssertTrue(panel.waitForNonExistence(timeout: 10))
    }

    func testSettingsAcknowledgementsCreditsTripSounds() {
        XCTAssertTrue(settingsTab.waitForExistence(timeout: uiTimeout))
        settingsTab.tap()
        let row = app.buttons["settings.acknowledgements"]
        revealSettingsControl(row)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        let startCredit = app.descendants(matching: .any)["acknowledgements.credit.trip_start"]
        XCTAssertTrue(startCredit.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.descendants(matching: .any)["acknowledgements.credit.trip_stop"].exists)
        let author = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Edvvc")).firstMatch
        XCTAssertTrue(author.exists)
    }

    func testTravelsSegmentOpensJournalEmptyState() throws {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let segment = app.segmentedControls["trips.segment"]
        guard segment.waitForExistence(timeout: uiTimeout) else {
            throw XCTSkip("Travels segment is hidden until the library has trips.")
        }
        segment.buttons["Travels"].tap()
        XCTAssertTrue(
            app.staticTexts["Create your first travel"].waitForExistence(timeout: 10)
                || app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "travel")).firstMatch.exists
        )
    }

    func testNotificationsListOpens() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))

        let notifications = app.buttons["trips.notifications"]
        XCTAssertTrue(notifications.waitForExistence(timeout: 15))
        notifications.tap()

        XCTAssertTrue(app.navigationBars.element.waitForExistence(timeout: 15))
    }

    func testTripDetailSaveButtonExists() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["trips.row.first"].waitForExistence(timeout: uiTimeout))
        app.buttons["trips.row.first"].tap()

        XCTAssertTrue(app.buttons["tripDetail.save"].waitForExistence(timeout: 15))
    }

    func testTripDetailScrollRevealsSaveButton() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["trips.row.first"].waitForExistence(timeout: uiTimeout))
        app.buttons["trips.row.first"].tap()
        XCTAssertTrue(app.otherElements["tripDetail.screen"].waitForExistence(timeout: 15))

        let saveButton = app.buttons["tripDetail.save"]
        if !saveButton.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(saveButton.waitForExistence(timeout: 10))
    }

    func testStatsFiltersClearResetsToLast7Days() {
        XCTAssertTrue(statsTab.waitForExistence(timeout: uiTimeout))
        statsTab.tap()

        let week = app.buttons["stats.filters.period.week"]
        XCTAssertTrue(week.waitForExistence(timeout: uiTimeout))
        openStatsFilterPanel()
        XCTAssertTrue(app.buttons["stats.filters.category"].waitForExistence(timeout: 10))

        let month = app.buttons["stats.filters.period.month"]
        XCTAssertTrue(month.waitForExistence(timeout: 5))
        month.tap()

        let clear = app.buttons["stats.filters.clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()

        XCTAssertTrue(week.waitForExistence(timeout: 5))
        XCTAssertTrue(
            clear.waitForNonExistence(timeout: 5),
            "Clear All should hide after filters reset to Last 7 days"
        )
    }

    func testLightAppearanceKeepsTabsAndStatsFilters() {
        XCTAssertTrue(settingsTab.waitForExistence(timeout: uiTimeout))
        settingsTab.tap()

        let theme = app.switches["settings.themeSwitch"]
        revealSettingsControl(theme)
        XCTAssertTrue(theme.waitForExistence(timeout: uiTimeout), "Day/night switch should exist after scrolling Settings")
        if String(describing: theme.value ?? "") == "1" {
            theme.tap()
        }

        let appearance = app.descendants(matching: .any)["settings.appearance"]
        revealSettingsControl(appearance)
        XCTAssertTrue(appearance.waitForExistence(timeout: uiTimeout), "Appearance row should exist after scrolling Settings")
        appearance.tap()

        let orangeSwatch = app.buttons["settings.shellPalette.orange"]
        revealSettingsControl(orangeSwatch)
        XCTAssertTrue(
            orangeSwatch.waitForExistence(timeout: uiTimeout),
            "Orange palette swatch is in a lazy Settings grid and must be scrolled on screen"
        )
        orangeSwatch.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: orangeSwatch)
        XCTAssertEqual(XCTWaiter().wait(for: [selected], timeout: 5), .completed, "Orange should become the selected palette")

        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        tripsTab.tap()
        XCTAssertTrue(tripsTab.exists)

        statsTab.tap()
        let week = app.descendants(matching: .any)["stats.filters.period.week"]
        XCTAssertTrue(week.waitForExistence(timeout: uiTimeout), "Last 7 days filter should remain after Light appearance")
        openStatsFilterPanel()
        XCTAssertTrue(app.descendants(matching: .any)["stats.filters.card"].waitForExistence(timeout: uiTimeout))
    }

    func testTextSizeAndLanguagePages() {
        XCTAssertTrue(settingsTab.waitForExistence(timeout: uiTimeout))
        settingsTab.tap()

        let appearance = app.descendants(matching: .any)["settings.appearance"]
        revealSettingsControl(appearance)
        XCTAssertTrue(appearance.waitForExistence(timeout: uiTimeout))
        appearance.tap()

        let large = app.descendants(matching: .any)["settings.textSize.large"]
        revealSettingsControl(large)
        XCTAssertTrue(large.waitForExistence(timeout: uiTimeout), "Large text size tile should be on the Appearance page")
        large.tap()

        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: uiTimeout))
        back.tap()

        let language = app.descendants(matching: .any)["settings.language"]
        revealSettingsControl(language)
        XCTAssertTrue(language.waitForExistence(timeout: uiTimeout))
        language.tap()

        XCTAssertTrue(app.descendants(matching: .any)["settings.language.en"].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.descendants(matching: .any)["settings.language.tr"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["settings.language.system"].exists)
    }

    func testStatsSectionTitlePinsWhileScrolling() {
        XCTAssertTrue(statsTab.waitForExistence(timeout: uiTimeout))
        statsTab.tap()
        let summary = app.descendants(matching: .any)["stats.section.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: uiTimeout))
        app.swipeUp()
        let daily = app.descendants(matching: .any)["stats.section.daily"]
        XCTAssertTrue(
            daily.waitForExistence(timeout: 8) || summary.waitForExistence(timeout: 1),
            "A pinned section title should stay on screen after scrolling"
        )
    }

    func testRecapYearPickerIsOnAwardsCard() {
        XCTAssertTrue(yearTab.waitForExistence(timeout: uiTimeout))
        yearTab.tap()
        let yearPicker = app.descendants(matching: .any)["recap.year.toggle"]
        XCTAssertTrue(yearPicker.waitForExistence(timeout: uiTimeout))
    }

    func testSettingsBackupExportIsReachable() {
        XCTAssertTrue(settingsTab.waitForExistence(timeout: uiTimeout))
        settingsTab.tap()
        let export = app.buttons["settings.export.json"]
        revealSettingsControl(export)
        XCTAssertTrue(
            export.waitForExistence(timeout: uiTimeout),
            "Backup export should be reachable by scrolling Settings"
        )
    }

    func testTripDetailBellAndBackSurviveRotation() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let firstTrip = app.buttons["trips.row.first"]
        XCTAssertTrue(firstTrip.waitForExistence(timeout: uiTimeout))
        firstTrip.tap()
        XCTAssertTrue(app.otherElements["tripDetail.screen"].firstMatch.waitForExistence(timeout: uiTimeout))

        let orientations: [(UIDeviceOrientation, String)] = [
            (.portrait, "portrait"),
            (.landscapeLeft, "landscapeLeft"),
            (.portrait, "portraitAfterLandscape"),
            (.landscapeRight, "landscapeRight"),
            (.portraitUpsideDown, "portraitUpsideDown"),
            (.portrait, "portraitAgain")
        ]
        for (orientation, name) in orientations {
            XCUIDevice.shared.orientation = orientation
            let bells = app.buttons.matching(identifier: "trips.notifications")
            XCTAssertTrue(bells.firstMatch.waitForExistence(timeout: uiTimeout), "Bell missing on trip detail after \(name)")
            XCTAssertEqual(bells.count, 1, "Bell duplicated on trip detail after \(name)")

            let capsuleBack = app.buttons["settings.detail.back"]
            let barBack = app.navigationBars.buttons["BackButton"]
            let leadingBack = app.buttons["tripDetail.back"]
            XCTAssertTrue(
                capsuleBack.waitForExistence(timeout: 3)
                    || leadingBack.waitForExistence(timeout: 3)
                    || barBack.waitForExistence(timeout: 3),
                "Back missing on trip detail after \(name)"
            )

            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "trip-detail-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testSideColumnChromeSurvivesRotation() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let orientations: [(UIDeviceOrientation, String)] = [
            (.portrait, "portrait"),
            (.landscapeLeft, "landscapeLeft"),
            (.landscapeRight, "landscapeRight"),
            (.portraitUpsideDown, "portraitUpsideDown"),
            (.portrait, "portraitAgain")
        ]
        for (orientation, name) in orientations {
            XCUIDevice.shared.orientation = orientation
            let bells = app.buttons.matching(identifier: "trips.notifications")
            XCTAssertTrue(bells.firstMatch.waitForExistence(timeout: uiTimeout), "Bell missing after \(name)")
            XCTAssertEqual(bells.count, 1, "Bell duplicated after \(name)")

            let merges = app.buttons.matching(identifier: "trips.merge")
            if merges.firstMatch.waitForExistence(timeout: 2) {
                XCTAssertEqual(merges.count, 1, "Merge duplicated after \(name)")
            }

            let shot = XCUIScreen.main.screenshot()
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = "side-column-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)

            let bell = bells.firstMatch.frame
            XCTAssertLessThan(bell.midY, app.frame.height * 0.28, "Bell is not on the top row after \(name)")
            XCTAssertGreaterThan(bell.midX, app.frame.width * 0.45, "Bell is not on the trailing side after \(name)")
            // A hidden tab can leave a second Start with an empty frame. The visible one has a real frame.
            let starts = app.buttons.matching(identifier: "shell.start").allElementsBoundByIndex
            let visibleStart = starts.first { $0.frame.width > 1 && $0.frame.maxX.isFinite }
            if starts.contains(where: \.exists) {
                XCTAssertNotNil(visibleStart, "Start has no frame after \(name)")
                if let visibleStart {
                    XCTAssertLessThan(visibleStart.frame.maxX, bell.minX, "Start is joined to the bell after \(name)")
                }
            }
            if merges.count == 1 {
                let merge = merges.firstMatch.frame
                let stacked = abs(merge.midX - bell.midX) < 24 && merge.minY >= bell.maxY - 8
                if stacked {
                    XCTAssertLessThan(merge.maxY, app.frame.height * 0.45, "Stacked pair is not under the status cluster after \(name)")
                } else {
                    XCTAssertEqual(merge.midY, bell.midY, accuracy: CGFloat(12), "Merge is not beside the bell after \(name)")
                    XCTAssertGreaterThan(merge.midX, bell.midX, "Merge is not to the right of the bell after \(name)")
                }
            }
        }
    }
}

final class MilehoundDrivingSafetyNoticeUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.drivingNoticeSeed"] }

    func testFirstStartShowsDrivingNoticeOnlyOnce() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let start = visibleStart()
        XCTAssertTrue(start.waitForExistence(timeout: uiTimeout))
        start.tap()

        let notice = app.alerts["Eyes on the road"]
        XCTAssertTrue(notice.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(app.alerts.count, 1)
        notice.buttons["Got it"].firstMatch.tap()
        XCTAssertTrue(notice.waitForNonExistence(timeout: 10))

        // Start hides while recording. If the simulator had no location and stayed idle, a second tap must not ask again.
        let again = visibleStart()
        if again.waitForExistence(timeout: 3), again.isHittable {
            again.tap()
            XCTAssertFalse(app.alerts["Eyes on the road"].waitForExistence(timeout: 3))
        }
    }

    private func visibleStart() -> XCUIElement {
        let starts = app.buttons.matching(identifier: "shell.start")
        return starts.allElementsBoundByIndex.first { $0.isHittable } ?? starts.firstMatch
    }
}

final class MilehoundSmartCategoryUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.smartCategorySeed"] }

    func testSmartCategorySettingsToggleHidesWorkHours() {
        XCTAssertTrue(settingsTab.waitForExistence(timeout: uiTimeout))
        settingsTab.tap()

        let places = app.descendants(matching: .any)["settings.places"]
        revealSettingsControl(places)
        XCTAssertTrue(places.waitForExistence(timeout: uiTimeout))
        places.tap()

        let toggle = app.switches["settings.smartCategory"]
        revealSettingsControl(toggle)
        XCTAssertTrue(toggle.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(toggle.isHittable, "Smart category toggle must be tappable, not under the tab bar")
        XCTAssertTrue(toggle.isEnabled)

        if (toggle.value as? String) != "1" {
            toggle.tap()
        }
        XCTAssertEqual(toggle.value as? String, "1")

        let workStart = app.descendants(matching: .any)["settings.smartCategory.workStart"]
        XCTAssertTrue(
            workStart.waitForExistence(timeout: 5),
            "Work-hour start should be visible while suggestions are on"
        )

        toggle.tap()
        if ["1", "On"].contains(toggle.value as? String ?? "") {
            toggle.swipeLeft()
        }

        let rawValue = String(describing: toggle.value)
        let pickersHidden = !app.descendants(matching: .any)["settings.smartCategory.workStart"].waitForExistence(timeout: 3)
        XCTAssertTrue(
            pickersHidden,
            "Work-hour pickers should hide when suggestions are off (toggle value=\(rawValue))"
        )
        XCTAssertFalse(app.descendants(matching: .any)["settings.smartCategory.workEnd"].exists)
    }

    private func element(identifier: String) -> XCUIElement {
        let button = app.buttons[identifier]
        if button.exists { return button }
        let cell = app.cells[identifier]
        if cell.exists { return cell }
        let other = app.otherElements[identifier]
        if other.exists { return other }
        return button
    }

    private func waitForIdentifier(_ identifier: String) -> Bool {
        if app.buttons[identifier].waitForExistence(timeout: uiTimeout) {
            return true
        }
        if app.cells[identifier].waitForExistence(timeout: 3) {
            return true
        }
        if app.otherElements[identifier].waitForExistence(timeout: 3) {
            return true
        }
        return app.descendants(matching: .any)[identifier].waitForExistence(timeout: 3)
    }

    func testSuggestedCategoryChipAppearsOnTripRow() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(
            waitForIdentifier("trips.row.first.suggested"),
            "Seeded commute trip should be the first row with a pending suggestion"
        )
    }

    func testSwipeAcceptsSuggestedCategory() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(
            waitForIdentifier("trips.row.first.suggested"),
            "Seeded commute trip should be the first row with a pending suggestion"
        )

        element(identifier: "trips.row.first.suggested").swipeRight()
        let accept = element(identifier: "trips.row.acceptSuggestedCategory")
        if accept.waitForExistence(timeout: 3) {
            accept.tap()
        }

        XCTAssertTrue(
            waitForIdentifierGone("trips.row.first.suggested"),
            "Accepting the suggestion should replace the pending chip with a normal first row"
        )
        XCTAssertTrue(waitForIdentifier("trips.row.first"))

        let toast = app.staticTexts["Category updated"]
        _ = toast.waitForExistence(timeout: 2)
    }

    private func waitForIdentifierGone(_ identifier: String) -> Bool {
        app.descendants(matching: .any)[identifier].waitForNonExistence(timeout: 5)
    }

    func testRecapCardsExpandAndCollapse() {
        XCTAssertTrue(yearTab.waitForExistence(timeout: uiTimeout))
        yearTab.tap()
        expandAndCollapse(
            openID: "stats.premium.achievements",
            expandedID: "stats.achievements.expanded",
            closeID: "stats.achievement.expanded.close"
        )
        expandAndCollapse(
            openID: "stats.premium.routes",
            expandedID: "stats.premium.routes.expanded",
            closeID: "stats.premium.routes.expanded.close"
        )
        expandAndCollapse(
            openID: "stats.premium.forecast",
            expandedID: "stats.premium.forecast.expanded",
            closeID: "stats.premium.forecast.expanded.close"
        )
    }

    private func expandAndCollapse(openID: String, expandedID: String, closeID: String) {
        let open = app.descendants(matching: .any)[openID].firstMatch
        revealSettingsControl(open)
        XCTAssertTrue(open.waitForExistence(timeout: uiTimeout), openID)
        open.tap()

        let expanded = app.descendants(matching: .any)[expandedID].firstMatch
        XCTAssertTrue(expanded.waitForExistence(timeout: uiTimeout), expandedID)
        let close = app.descendants(matching: .any)[closeID].firstMatch
        let hittable = NSPredicate(format: "isHittable == true")
        let appeared = XCTNSPredicateExpectation(predicate: hittable, object: close)
        XCTAssertEqual(XCTWaiter().wait(for: [appeared], timeout: uiTimeout), .completed, closeID)
        close.tap()
        XCTAssertTrue(expanded.waitForNonExistence(timeout: uiTimeout), expandedID)
    }
}

/// Trip A open on the Trips stack, user switches tab, then opens trip B from a read
/// notification. B must draw B's own route — never A's route under B's pins.
final class TripDetailTripSwitchUITests: MilehoundUITestCase {
    private let newestID = "AAAAAAAA-0000-4000-8000-0000000000A1"
    private let olderID = "AAAAAAAA-0000-4000-8000-0000000000B2"

    override var extraLaunchArguments: [String] { ["-UITesting.tripSwitchSeed"] }

    private var routeIdentity: XCUIElement {
        app.descendants(matching: .any)["tripDetail.routeIdentity"].firstMatch
    }

    private func waitForRoute(of tripID: String, file: StaticString = #filePath, line: UInt = #line) {
        let expected = "trip=\(tripID) model=\(tripID) route=match"
        let predicate = NSPredicate(format: "label == %@", expected)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: routeIdentity)
        let result = XCTWaiter().wait(for: [expectation], timeout: uiTimeout)
        XCTAssertEqual(
            result, .completed,
            "Route readout was '\(routeIdentity.exists ? routeIdentity.label : "missing")', expected '\(expected)'",
            file: file, line: line
        )
    }

    func testNotificationOpenAfterTabSwitchDrawsTheNewTripsRoute() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let firstRow = app.buttons["trips.row.first"]
        XCTAssertTrue(firstRow.waitForExistence(timeout: uiTimeout))
        firstRow.tap()
        XCTAssertTrue(app.otherElements["tripDetail.screen"].waitForExistence(timeout: uiTimeout))
        waitForRoute(of: newestID)

        pairingTab.tap()
        let bell = app.buttons["trips.notifications"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: uiTimeout))
        bell.tap()
        let row = app.descendants(matching: .any)["notifications.row.trip.\(olderID)"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: uiTimeout), "Seeded Switch B inbox row should be listed")
        row.tap()

        XCTAssertTrue(app.otherElements["tripDetail.screen"].waitForExistence(timeout: uiTimeout))
        waitForRoute(of: olderID)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(firstRow.waitForExistence(timeout: uiTimeout), "One back must land on the list")

        firstRow.tap()
        waitForRoute(of: newestID)
    }
}

final class OdometerCareUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.odometerCareSeed"] }

    func testSeededTripShowsKilometresLeftOnTheServiceChip() {
        XCTAssertTrue(pairingTab.waitForExistence(timeout: uiTimeout))
        pairingTab.tap()

        let vehicle = app.staticTexts["Vespa"].firstMatch
        XCTAssertTrue(vehicle.waitForExistence(timeout: uiTimeout), "Seeded Vespa should be listed")
        vehicle.tap()

        let chip = app.descendants(matching: .any)["vehicle.care.due.chip"].firstMatch
        revealControl(chip)
        XCTAssertTrue(chip.waitForExistence(timeout: uiTimeout), "Service chip should show kilometres left")
        XCTAssertTrue(chip.label.localizedCaseInsensitiveContains("500"))
        XCTAssertTrue(chip.label.localizedCaseInsensitiveContains("km"))
    }

    private func revealControl(_ query: XCUIElement) {
        for _ in 0..<12 {
            if query.waitForExistence(timeout: 1), query.isHittable { return }
            if query.exists, !query.isHittable {
                app.swipeDown()
                if query.isHittable { return }
            }
            app.swipeUp()
        }
    }
}

final class VehicleExpenseCategoryUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.expenseCategorySeed"] }

    func testAddHgsExpenseShowsHgsRow() {
        XCTAssertTrue(pairingTab.waitForExistence(timeout: uiTimeout))
        pairingTab.tap()

        let vehicleRow = app.descendants(matching: .any)["vehicles.row"].firstMatch
        XCTAssertTrue(vehicleRow.waitForExistence(timeout: uiTimeout), "Seeded vehicle row should be on Vehicles")
        vehicleRow.tap()

        let addExpense = app.descendants(matching: .any)["expense.add"].firstMatch
        revealControl(addExpense)
        XCTAssertTrue(addExpense.waitForExistence(timeout: uiTimeout), "Add expense should be on the vehicle screen")
        addExpense.tap()

        let category = app.descendants(matching: .any)["expense.category"].firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: uiTimeout))
        category.tap()
        let hgs = app.descendants(matching: .any)["expense.category.hgs"].firstMatch
        XCTAssertTrue(hgs.waitForExistence(timeout: uiTimeout), "Road toll must be a picker option")
        hgs.tap()

        let amount = app.descendants(matching: .any)["expense.amount"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: uiTimeout))
        amount.tap()
        amount.typeText("25")

        let save = app.descendants(matching: .any)["expense.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: uiTimeout))
        save.tap()

        let row = app.descendants(matching: .any)["expense.row.hgs"].firstMatch
        revealControl(row)
        XCTAssertTrue(row.waitForExistence(timeout: uiTimeout), "Saved road-toll expense should appear in the list")
    }

    private func revealControl(_ query: XCUIElement) {
        for _ in 0..<12 {
            if query.waitForExistence(timeout: 1), query.isHittable { return }
            if query.exists, !query.isHittable {
                app.swipeDown()
                if query.isHittable { return }
            }
            app.swipeUp()
        }
    }
}

final class PadLayoutUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.odometerCareSeed"] }

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard appRunsOnPad else { return }
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    func testPadVehicleDetailSplitsInLandscape() throws {
        try skipUnlessPad()
        XCTAssertTrue(pairingTab.waitForExistence(timeout: uiTimeout))
        pairingTab.tap()
        let vehicle = app.staticTexts["Vespa"].firstMatch
        XCTAssertTrue(vehicle.waitForExistence(timeout: uiTimeout))
        vehicle.tap()
        // iPad lists vehicles beside a summary pane; care detail opens from its button.
        let openCare = app.buttons["vehicles.care.open"].firstMatch
        XCTAssertTrue(openCare.waitForExistence(timeout: uiTimeout))
        openCare.tap()

        let profile = app.descendants(matching: .any)["vehicle.detail.profilePane"].firstMatch
        let tracking = app.descendants(matching: .any)["vehicle.detail.trackingPane"].firstMatch
        let addReminder = app.descendants(matching: .any)["vehicle.care.tracking.add"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(tracking.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(addReminder.waitForExistence(timeout: uiTimeout))
        XCTAssertGreaterThan(addReminder.frame.minX, profile.frame.minX)
        XCTAssertLessThan(addReminder.frame.minY, profile.frame.maxY)
    }

    func testPadRecapPairsCardsInLandscape() throws {
        try skipUnlessPad()
        XCTAssertTrue(yearTab.waitForExistence(timeout: uiTimeout))
        yearTab.tap()
        let awards = app.descendants(matching: .any)["recap.section.awards"].firstMatch
        let explore = app.descendants(matching: .any)["recap.section.explore"].firstMatch
        XCTAssertTrue(awards.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(explore.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(awards.frame.minY, explore.frame.minY, accuracy: 24)
        XCTAssertGreaterThan(abs(awards.frame.midX - explore.frame.midX), 40)
    }

    private func skipUnlessPad() throws {
        try XCTSkipUnless(appRunsOnPad, "iPad layout")
    }
}

/// Live-map planned route: pick a saved place, see remaining distance + arrival, remove it.
/// `-UITesting.plannedRouteSeed` swaps MapKit for a straight-line provider and seeds "Route Seed Office".
class LiveMapPlannedRouteUITestCase: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.plannedRouteSeed"] }

    let seedPlaceIdentifier = "destinationSheet.place.AAAAAAAA-0000-4000-8000-0000000000D5"

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func openLiveMap() throws {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let starts = app.buttons.matching(identifier: "shell.start")
        let start = starts.allElementsBoundByIndex.first { $0.isHittable } ?? starts.firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: uiTimeout))
        start.tap()
        guard element("recording.live_map.open").waitForExistence(timeout: uiTimeout) else {
            throw XCTSkip("Recording did not start on this simulator (no location authorization).")
        }
        liveMapOpenButton().tap()
        // On a fresh simulator the "Always" location alert covers this tap. Closing it removes the
        // banner above the card, so the tap lands where the button used to be.
        let destination = element("liveMap.destination")
        for _ in 0..<2 where !destination.waitForExistence(timeout: 5) && element("recording.live_map.open").exists {
            liveMapOpenButton().tap()
        }
        XCTAssertTrue(destination.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(element("liveMap.pause").waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(element("liveMap.stop").exists)
        XCTAssertTrue(element("liveMap.speed").exists)
    }

    /// The recording card shares the identifier; the map glyph is the smallest match.
    func liveMapOpenButton() -> XCUIElement {
        let matches = app.buttons.matching(identifier: "recording.live_map.open").allElementsBoundByIndex
        return matches.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            ?? element("recording.live_map.open")
    }

    /// The seed place is the oldest row, under the fold of the scrolling list.
    func tapDestinationPlace(_ identifier: String) {
        let place = element(identifier)
        if !place.waitForExistence(timeout: uiTimeout) {
            let ids = app.descendants(matching: .any)
                .allElementsBoundByIndex
                .map(\.identifier)
                .filter { $0.contains("destinationSheet") }
            XCTFail("Missing \(identifier). Visible: \(ids)")
            return
        }
        let list = element("destinationSheet.saved.list")
        var swipes = 0
        while !place.isHittable && swipes < 8 {
            if list.exists {
                list.swipeUp()
            } else {
                app.swipeUp()
            }
            swipes += 1
        }
        place.tap()
    }

    func stopRecording() {
        let close = element("liveMap.close")
        if close.waitForExistence(timeout: 5) {
            close.tap()
        }
        let stop = app.buttons["Stop"].firstMatch
        if stop.waitForExistence(timeout: uiTimeout) {
            stop.tap()
        }
    }
}

final class LiveMapPlannedRouteUITests: LiveMapPlannedRouteUITestCase {
    func testLiveMapPlannedRouteShowsEtaAndClears() throws {
        try openLiveMap()
        element("liveMap.destination").tap()

        XCTAssertTrue(element("destinationSheet.search").waitForExistence(timeout: uiTimeout), "Stopped car: search is open")
        tapDestinationPlace(seedPlaceIdentifier)

        let eta = element("liveMap.eta")
        XCTAssertTrue(eta.waitForExistence(timeout: uiTimeout))
        eta.tap()

        let clear = element("liveMap.destination.clear")
        XCTAssertTrue(clear.waitForExistence(timeout: uiTimeout))
        clear.tap()
        XCTAssertTrue(element("liveMap.destination").waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(eta.exists)

        stopRecording()
    }

    func testDestinationSurvivesClosingTheLiveMap() throws {
        try openLiveMap()
        element("liveMap.destination").tap()
        tapDestinationPlace(seedPlaceIdentifier)
        XCTAssertTrue(element("liveMap.eta").waitForExistence(timeout: uiTimeout))

        element("liveMap.close").tap()
        XCTAssertTrue(element("recording.live_map.open").waitForExistence(timeout: uiTimeout))
        liveMapOpenButton().tap()
        XCTAssertTrue(element("liveMap.eta").waitForExistence(timeout: uiTimeout))

        stopRecording()
    }

    func testRouteCardCollapsesAndReopens() throws {
        try openLiveMap()
        element("liveMap.destination").tap()
        tapDestinationPlace(seedPlaceIdentifier)
        XCTAssertTrue(element("liveMap.eta").waitForExistence(timeout: uiTimeout))

        let collapse = element("liveMap.route.collapse")
        XCTAssertTrue(collapse.waitForExistence(timeout: uiTimeout))
        collapse.tap()
        let expand = element("liveMap.route.expand")
        XCTAssertTrue(expand.waitForExistence(timeout: uiTimeout))
        expand.tap()
        XCTAssertTrue(collapse.waitForExistence(timeout: uiTimeout))

        stopRecording()
    }

    func testNearbyPlaceSetsTheDestination() throws {
        try openLiveMap()
        element("liveMap.destination").tap()
        let nearby = element("destinationSheet.nearby.0")
        XCTAssertTrue(nearby.waitForExistence(timeout: uiTimeout))
        nearby.tap()
        XCTAssertTrue(element("liveMap.eta").waitForExistence(timeout: uiTimeout))
        stopRecording()
    }

    func testLongSavedPlaceListScrollsInsideTheSheet() throws {
        try openLiveMap()
        pickSeedFromTheScrollingList()
        stopRecording()
    }

    func testLongSavedPlaceListScrollsInLandscape() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        try openLiveMap()
        element("liveMap.destination").tap()
        let search = element("destinationSheet.search")
        XCTAssertTrue(search.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(search.isHittable, "Search stays on screen in landscape")
        let list = element("destinationSheet.saved.list")
        XCTAssertTrue(list.waitForExistence(timeout: uiTimeout))
        let visible = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "destinationSheet.place."))
            .allElementsBoundByIndex
            .first { $0.isHittable }
        XCTAssertNotNil(visible, "A saved place is on screen inside the scrolling list")
        visible?.tap()
        XCTAssertTrue(element("liveMap.eta").waitForExistence(timeout: uiTimeout))
        stopRecording()
    }

    private func pickSeedFromTheScrollingList() {
        element("liveMap.destination").tap()
        let search = element("destinationSheet.search")
        XCTAssertTrue(search.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(search.isHittable, "Search stays on screen while the saved list scrolls inside its box")
        let list = element("destinationSheet.saved.list")
        XCTAssertTrue(list.waitForExistence(timeout: uiTimeout))
        list.swipeUp()
        tapDestinationPlace(seedPlaceIdentifier)
        XCTAssertTrue(element("liveMap.eta").waitForExistence(timeout: uiTimeout))
    }
}

final class LiveMapPlannedRouteMovingUITests: LiveMapPlannedRouteUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.plannedRouteSeed", "-UITesting.plannedRouteMoving"] }

    func testSearchStaysOpenWhileMoving() throws {
        try openLiveMap()
        element("liveMap.destination").tap()

        XCTAssertTrue(element("destinationSheet.search").waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(element("destinationSheet.search.locked").exists)
        tapDestinationPlace(seedPlaceIdentifier)
        XCTAssertTrue(element("liveMap.eta").waitForExistence(timeout: uiTimeout))

        stopRecording()
    }
}

/// Apple splits a median U-turn into "Turn left" and "Bear left" 20 m apart; the card names one U-turn.
final class LiveMapPlannedRouteUTurnUITests: LiveMapPlannedRouteUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.plannedRouteSeed", "-UITesting.plannedRouteUTurn"] }

    func testMedianUTurnShowsAsOneUTurn() throws {
        try openLiveMap()
        element("liveMap.destination").tap()
        tapDestinationPlace(seedPlaceIdentifier)
        XCTAssertTrue(element("liveMap.eta").waitForExistence(timeout: uiTimeout))

        let maneuver = element("liveMap.route.maneuver")
        let approach = element("liveMap.route.approach")
        XCTAssertTrue(
            maneuver.waitForExistence(timeout: uiTimeout) || approach.exists,
            "The route card names the next maneuver"
        )
        let label = maneuver.exists ? maneuver.label : approach.label
        XCTAssertTrue(label.contains("U-turn") || label.contains("U dönüşü"), "Card said: \(label)")
        XCTAssertFalse(label.contains("Turn left") || label.contains("Bear left"), "Card said: \(label)")

        stopRecording()
    }
}

final class LiveMapPlannedRoutePadUITests: LiveMapPlannedRouteUITestCase {
    /// The runner can report a phone idiom on an iPad simulator; the app window cannot lie.
    private var isPad: Bool {
        let frame = app.windows.firstMatch.frame
        return min(frame.width, frame.height) >= 744
    }

    func testPadDestinationFormPicksAndCloses() throws {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        try XCTSkipUnless(isPad, "iPad layout")
        XCUIDevice.shared.orientation = .landscapeLeft
        try openLiveMap()
        element("liveMap.destination").tap()

        let close = element("destinationSheet.close")
        XCTAssertTrue(close.waitForExistence(timeout: uiTimeout))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: uiTimeout))

        element("liveMap.destination").tap()
        tapDestinationPlace(seedPlaceIdentifier)
        XCTAssertTrue(element("liveMap.eta").waitForExistence(timeout: uiTimeout))

        stopRecording()
    }

    /// The live map keeps its pane; the trip takes the list's pane with its own Back.
    func testPadTripOpensBesideTheLiveMap() throws {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        try XCTSkipUnless(isPad, "iPad layout")
        XCUIDevice.shared.orientation = .landscapeLeft
        try openLiveMap()

        let row = app.buttons["trips.row.first"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: uiTimeout))
        row.tap()

        let back = element("recording.paneTrip.back")
        XCTAssertTrue(back.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(back.isHittable, "Back sits on the pane, not under hidden chrome")
        XCTAssertTrue(element("liveMap.pause").exists, "The live map stays open")

        back.tap()
        XCTAssertTrue(row.waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(back.exists)
        XCTAssertTrue(element("liveMap.pause").exists)

        stopRecording()
    }
}

final class JournalCornerCardUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.journalCoverSeed", "-UITesting.closedCover"] }

    private let journalRow = "journal.row.AAAAAAAA-0000-4000-8000-0000000000C1"

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        try super.tearDownWithError()
    }

    func testCornerCardShowsAMemberThenCollapses() throws {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let segment = app.segmentedControls["trips.segment"]
        XCTAssertTrue(segment.waitForExistence(timeout: uiTimeout))
        segment.buttons["Travels"].tap()

        let row = app.descendants(matching: .any)[journalRow]
        XCTAssertTrue(row.waitForExistence(timeout: uiTimeout))
        row.tap()

        XCUIDevice.shared.orientation = .landscapeLeft
        let card = app.descendants(matching: .any)["journal.cornerCard"]
        XCTAssertTrue(card.waitForExistence(timeout: uiTimeout))

        let expand = app.descendants(matching: .any)["journal.cornerCard.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: uiTimeout))
        expand.tap()
        let member = app.descendants(matching: .any)["journal.cornerCard.member"]
        XCTAssertTrue(member.waitForExistence(timeout: uiTimeout))

        let collapse = app.descendants(matching: .any)["journal.cornerCard.collapse"]
        XCTAssertTrue(collapse.waitForExistence(timeout: uiTimeout))
        collapse.tap()
        XCTAssertTrue(member.waitForNonExistence(timeout: uiTimeout))
    }
}

/// `-UITesting.emptyLibrary` launches with no trips, so each data page shows its showcase.
final class MilehoundEmptyLibraryUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.emptyLibrary"] }

    func testEmptyLibraryShowcasesLeadBackToTrips() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let tripsEmpty = app.descendants(matching: .any)["trips.empty.firstRun"]
        XCTAssertTrue(tripsEmpty.waitForExistence(timeout: uiTimeout), "Trips should show the first-run showcase")

        statsTab.tap()
        XCTAssertTrue(app.descendants(matching: .any)["stats.empty"].waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(app.descendants(matching: .any)["stats.filters.card"].exists, "Empty Stats should not show the filter card")

        yearTab.tap()
        XCTAssertTrue(app.descendants(matching: .any)["recap.empty"].waitForExistence(timeout: uiTimeout))
        let goTrips = app.buttons["recap.empty.goTrips"]
        XCTAssertTrue(goTrips.waitForExistence(timeout: uiTimeout))
        goTrips.tap()

        XCTAssertTrue(tripsEmpty.waitForExistence(timeout: uiTimeout), "Go to Trips should land on the Trips showcase")
    }
}

/// Trip detail card: pull the grabber up and the card stops under the navigation bar.
/// Runs on the phone overlay; the Duo subclass forces the upright Duo card.
class TripDetailPanelDetentUITests: MilehoundUITestCase {
    /// The screen's `tripDetail.screen` identifier wins over the grabber's own,
    /// so the grabber is found by its expand / collapse label.
    private var grabber: XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Expand details", "Collapse details"])
        ).firstMatch
    }

    private func openFirstTrip() throws {
        try XCTSkipIf(appRunsOnPad, "iPad keeps the details in a whole pane")
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let firstTrip = app.buttons["trips.row.first"]
        XCTAssertTrue(firstTrip.waitForExistence(timeout: uiTimeout))
        firstTrip.tap()
        XCTAssertTrue(app.otherElements["tripDetail.screen"].waitForExistence(timeout: 15))
        XCTAssertTrue(grabber.waitForExistence(timeout: uiTimeout))
        waitForCardToSettle()
    }

    private func waitForCardToSettle() {
        var last = grabber.frame.minY
        for _ in 0..<20 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let now = grabber.frame.minY
            if abs(now - last) < 0.5 { return }
            last = now
        }
    }

    private var barBottom: CGFloat {
        app.navigationBars.firstMatch.frame.maxY
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(String(describing: type(of: self)))-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func pullUp() {
        let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.05)
        waitForCardToSettle()
    }

    private func pullDown() {
        let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.05)
        waitForCardToSettle()
    }

    func testPullUpStopsUnderTheBarAndPullDownRestores() throws {
        try openFirstTrip()
        let restTop = grabber.frame.minY
        XCTAssertEqual(grabber.value as? String, "Half screen")
        snapshot("rest")

        pullUp()
        snapshot("full")
        XCTAssertEqual(grabber.value as? String, "Full screen")
        XCTAssertLessThan(grabber.frame.minY, restTop - 100, "card did not rise")
        XCTAssertGreaterThanOrEqual(grabber.frame.minY, barBottom, "card covers the navigation bar")
        XCTAssertLessThan(grabber.frame.minY - barBottom, 40, "card stops well short of the bar")
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.isHittable, "back button hidden")

        pullDown()
        XCTAssertEqual(grabber.value as? String, "Half screen")
        XCTAssertEqual(grabber.frame.minY, restTop, accuracy: 2)
    }

    func testTapTogglesTheCard() throws {
        try openFirstTrip()
        let restTop = grabber.frame.minY
        grabber.tap()
        waitForCardToSettle()
        XCTAssertEqual(grabber.value as? String, "Full screen")
        XCTAssertLessThan(grabber.frame.minY, restTop - 100)
        grabber.tap()
        waitForCardToSettle()
        XCTAssertEqual(grabber.frame.minY, restTop, accuracy: 2)
    }

    func testFullCardStillReachesSave() throws {
        try openFirstTrip()
        pullUp()
        let save = app.buttons["tripDetail.save"]
        XCTAssertTrue(save.waitForExistence(timeout: uiTimeout))
        for _ in 0..<8 where !save.isHittable {
            app.swipeUp()
        }
        snapshot("full-scrolled")
        XCTAssertTrue(save.isHittable)
        XCTAssertGreaterThanOrEqual(grabber.frame.minY, barBottom, "scrolling moved the card")
    }

    func testMapExpandFromFullReturnsToFull() throws {
        try openFirstTrip()
        pullUp()
        let fullTop = grabber.frame.minY
        let expand = app.buttons["Fullscreen map"].firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: uiTimeout))
        expand.tap()
        let exit = app.buttons["Exit fullscreen map"].firstMatch
        XCTAssertTrue(exit.waitForExistence(timeout: uiTimeout))
        RunLoop.current.run(until: Date().addingTimeInterval(1.6))
        exit.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.4))
        waitForCardToSettle()
        XCTAssertEqual(grabber.value as? String, "Full screen")
        XCTAssertEqual(grabber.frame.minY, fullTop, accuracy: 2)
    }

    func testRotationRoundTripLeavesAWorkingCard() throws {
        try openFirstTrip()
        pullUp()
        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        snapshot("landscape")
        // A wide landscape phone splits details and map: no card, no grabber.
        XCTAssertEqual(app.state, .runningForeground)
        if grabber.exists {
            waitForCardToSettle()
            XCTAssertGreaterThanOrEqual(grabber.frame.minY, barBottom)
        }
        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertTrue(grabber.waitForExistence(timeout: uiTimeout))
        waitForCardToSettle()
        snapshot("back-to-portrait")
        // A phone reopens the trip in another pane, so portrait rebuilds the card at rest.
        // The open Duo keeps the same page through the turn, so the card stays up.
        let value = grabber.value as? String
        XCTAssertTrue(value == "Half screen" || value == "Full screen", "unexpected \(value ?? "nil")")
        XCTAssertGreaterThanOrEqual(grabber.frame.minY, barBottom)
        if value == "Half screen" { pullUp() }
        XCTAssertEqual(grabber.value as? String, "Full screen")
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        try super.tearDownWithError()
    }
}

/// Same checks on the upright Duo card (forced layout class).
final class TripDetailPanelDetentDuoUITests: TripDetailPanelDetentUITests {
    override var extraLaunchArguments: [String] { ["-milehound.layout.debugClass", "duoOpen"] }
}

/// Trip detail keeps Back and Share in every posture, and the fullscreen-map button
/// wherever the card rests on a full-screen map. Subclasses force the Duo postures.
class TripDetailToolbarPostureUITests: MilehoundUITestCase {
    /// Orientation the trip is opened in.
    var openOrientation: UIDeviceOrientation { .portrait }
    /// Card on a full-screen map in that orientation (fullscreen-map button expected).
    var expectsMapButton: Bool { true }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        try super.tearDownWithError()
    }

    private var back: XCUIElement { reachableBack(in: app) }

    private var share: XCUIElement { app.buttons["Share"].firstMatch }
    private var mapButton: XCUIElement { app.buttons["Fullscreen map"].firstMatch }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(String(describing: type(of: self)))-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openFirstTrip() throws {
        try XCTSkipIf(appRunsOnPad, "Phone-family postures")
        XCUIDevice.shared.orientation = openOrientation
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let firstTrip = app.buttons["trips.row.first"]
        XCTAssertTrue(firstTrip.waitForExistence(timeout: uiTimeout))
        firstTrip.tap()
        XCTAssertTrue(share.waitForExistence(timeout: uiTimeout), "Share missing")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }

    private func assertChrome(_ context: String, map: Bool) {
        XCTAssertTrue(back.waitForExistence(timeout: uiTimeout), "\(context): Back missing")
        XCTAssertTrue(back.isHittable, "\(context): Back covered")
        XCTAssertTrue(share.waitForExistence(timeout: uiTimeout), "\(context): Share missing")
        XCTAssertTrue(share.isHittable, "\(context): Share covered")
        if map {
            XCTAssertTrue(mapButton.waitForExistence(timeout: uiTimeout), "\(context): map button missing")
            XCTAssertTrue(mapButton.isHittable, "\(context): map button covered")
        }
        assertBackNotParkedUnderTheBell(in: app, context: context)
    }

    func testOpenedTripShowsBackAndShare() throws {
        try openFirstTrip()
        snapshot("open")
        assertChrome("open", map: expectsMapButton)
    }

    func testTurningKeepsBackAndShare() throws {
        try openFirstTrip()
        let other: UIDeviceOrientation = openOrientation == .portrait ? .landscapeLeft : .portrait
        XCUIDevice.shared.orientation = other
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        snapshot("turned")
        assertChrome("turned", map: false)
        XCUIDevice.shared.orientation = openOrientation
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        snapshot("turned-back")
        assertChrome("turned back", map: expectsMapButton)
    }

    func testBackLeavesTheTrip() throws {
        try openFirstTrip()
        back.tap()
        XCTAssertTrue(app.buttons["trips.row.first"].waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(share.waitForExistence(timeout: 2))
    }
}

final class TripDetailToolbarUprightDuoUITests: TripDetailToolbarPostureUITests {
    override var extraLaunchArguments: [String] { ["-milehound.layout.debugClass", "duoOpen"] }
}

/// Open fold, landscape: details and map side by side.
final class TripDetailToolbarOpenDuoUITests: TripDetailToolbarPostureUITests {
    override var extraLaunchArguments: [String] { ["-milehound.layout.debugClass", "duoOpen"] }
    override var openOrientation: UIDeviceOrientation { .landscapeLeft }
    override var expectsMapButton: Bool { false }
}

/// Closed cover, landscape: the card rests on the bottom of the map, so the
/// fullscreen-map button stays, and it hides the card in place.
final class TripDetailToolbarClosedCoverUITests: TripDetailToolbarPostureUITests {
    override var extraLaunchArguments: [String] { ["-UITesting.closedCover"] }
    override var openOrientation: UIDeviceOrientation { .landscapeLeft }
    override var expectsMapButton: Bool { true }

    func testFullscreenMapHidesAndRestoresTheCard() throws {
        try XCTSkipIf(appRunsOnPad, "Phone-family postures")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let firstTrip = app.buttons["trips.row.first"]
        XCTAssertTrue(firstTrip.waitForExistence(timeout: uiTimeout))
        firstTrip.tap()
        let expand = app.buttons["Fullscreen map"].firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: uiTimeout))
        let grabber = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Expand details", "Collapse details"])
        ).firstMatch
        XCTAssertTrue(grabber.waitForExistence(timeout: uiTimeout))
        expand.tap()
        let exit = app.buttons["Exit fullscreen map"].firstMatch
        XCTAssertTrue(exit.waitForExistence(timeout: uiTimeout))
        RunLoop.current.run(until: Date().addingTimeInterval(1.8))
        XCTAssertFalse(grabber.isHittable, "card still covers the map")
        exit.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.6))
        XCTAssertTrue(grabber.isHittable, "card did not come back")
        XCTAssertTrue(app.buttons["Fullscreen map"].firstMatch.exists)
    }
}

/// Upright Duo while recording: a trip opened from the list must keep a Back button,
/// before and after a turn, and after the recording stops.
final class TripDetailRecordingDuoUITests: LiveMapPlannedRouteUITestCase {
    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + ["-milehound.layout.debugClass", "duoOpen"]
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        try super.tearDownWithError()
    }

    private var back: XCUIElement { reachableBack(in: app) }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "TripDetailRecordingDuo-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
        let bars = XCTAttachment(string: app.navigationBars.debugDescription)
        bars.name = "TripDetailRecordingDuo-\(name)-navbar"
        bars.lifetime = .keepAlways
        add(bars)
    }

    private func startRecording() throws {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        let starts = app.buttons.matching(identifier: "shell.start")
        let start = starts.allElementsBoundByIndex.first { $0.isHittable } ?? starts.firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: uiTimeout))
        start.tap()
        guard element("recording.live_map.open").waitForExistence(timeout: uiTimeout) else {
            throw XCTSkip("Recording did not start on this simulator (no location authorization).")
        }
    }

    private func openFirstTrip() throws {
        let row = app.buttons["trips.row.first"]
        for _ in 0..<6 where !row.isHittable {
            app.swipeUp()
        }
        guard row.waitForExistence(timeout: uiTimeout) else {
            capture("no-row")
            throw XCTSkip("No completed trip in the list while recording.")
        }
        row.tap()
        XCTAssertTrue(app.buttons["Share"].firstMatch.waitForExistence(timeout: uiTimeout))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }

    func testTripOpenedWhileRecordingKeepsBack() throws {
        try XCTSkipIf(appRunsOnPad, "Phone-family postures")
        try startRecording()
        try openFirstTrip()
        capture("opened")
        XCTAssertTrue(back.waitForExistence(timeout: 5), "Back missing on a trip opened while recording")
        assertBackNotParkedUnderTheBell(in: app, context: "Back missing on a trip opened while recording")

        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        capture("landscape")
        XCTAssertTrue(back.waitForExistence(timeout: 5), "Back missing after turning to landscape")
        assertBackNotParkedUnderTheBell(in: app, context: "Back missing after turning to landscape")

        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        capture("portrait-again")
        XCTAssertTrue(back.waitForExistence(timeout: 5), "Back missing after turning back")
        assertBackNotParkedUnderTheBell(in: app, context: "Back missing after turning back")

        back.tap()
        XCTAssertTrue(app.buttons["trips.row.first"].waitForExistence(timeout: uiTimeout), "Back did not return to the list")
        stopRecording()
    }

    func testTripStaysReachableWhenRecordingStops() throws {
        try XCTSkipIf(appRunsOnPad, "Phone-family postures")
        try startRecording()
        try openFirstTrip()
        let stop = app.buttons["Stop"].firstMatch
        if !stop.exists, back.exists {
            back.tap()
        }
        stopRecording()
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        capture("after-stop")
        if app.buttons["Share"].firstMatch.exists {
            XCTAssertTrue(back.waitForExistence(timeout: 5), "Trip detail left without Back after stop")
        }
    }
}

// MARK: - Back placement on side tab columns

/// The back a person can actually reach: the side-column capsule's back on an open Duo
/// or closed cover, a pane's own back, or the bar's back.
func reachableBack(in app: XCUIApplication) -> XCUIElement {
    let capsule = app.buttons["settings.detail.back"].firstMatch
    if capsule.exists { return capsule }
    return app.buttons.matching(
        NSPredicate(
            format: "identifier IN %@ OR label IN %@",
            ["BackButton", "recording.paneTrip.back", "tripDetail.back", "journalDetail.back"],
            ["Cancel", "Back"]
        )
    ).firstMatch
}

/// iOS parks the bar's back where the side-column bell draws. Unless the page moves it
/// into the capsule, the bell covers it: present, "hittable", and impossible to see.
func assertBackNotParkedUnderTheBell(
    in app: XCUIApplication,
    context: String,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    // A trip detail has nothing to merge: not in the capsule, not in the bar.
    XCTAssertFalse(
        app.buttons["trips.merge"].firstMatch.exists,
        "\(context): merge shown on a trip detail",
        file: file,
        line: line
    )
    let capsuleBack = app.buttons["settings.detail.back"].firstMatch
    if capsuleBack.exists {
        // Back leads the side-column stack; the bell sits under it.
        let bell = app.buttons["trips.notifications"].firstMatch
        if bell.exists, abs(bell.frame.midX - capsuleBack.frame.midX) < 4 {
            XCTAssertGreaterThan(
                bell.frame.minY,
                capsuleBack.frame.minY,
                "\(context): bell above back in the side column",
                file: file,
                line: line
            )
        }
        return
    }
    let window = app.windows.firstMatch.frame
    let barBacks = app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex
    for barBack in barBacks where barBack.exists {
        let trailing = barBack.frame.midX > window.midX
        let belowBar = barBack.frame.minY > (app.navigationBars.firstMatch.frame.maxY + 8)
        XCTAssertFalse(
            trailing && belowBar,
            "\(context): bar back parked under the side-column bell at \(barBack.frame)",
            file: file,
            line: line
        )
    }
}



/// Badge notification → gallery opens with the newest badge spotlighted. Covers the cold
/// deep link where the Year screen loads achievements after the gallery is already up.
final class AchievementSpotlightUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.achievementSpotlightSeed"] }

    private func summary(_ rawID: String) -> XCUIElement {
        // The card's summary element (the Share button shares the identifier but is a Button).
        app.otherElements["stats.achievement.card.\(rawID)"].firstMatch
    }

    private func waitForValue(_ element: XCUIElement, _ value: String, _ message: String) {
        let predicate = NSPredicate(format: "value == %@", value)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: uiTimeout), .completed, message)
    }

    func testBadgeNotificationSpotlightsOnlyTheNewestBadge() {
        XCTAssertTrue(pairingTab.waitForExistence(timeout: uiTimeout))
        pairingTab.tap()
        let bell = app.buttons["trips.notifications"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: uiTimeout))
        bell.tap()
        let row = app.staticTexts["First 100 km"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: uiTimeout), "Seeded badge inbox row should be listed")
        row.tap()

        let expanded = app.descendants(matching: .any)["stats.achievements.expanded"].firstMatch
        XCTAssertTrue(expanded.waitForExistence(timeout: uiTimeout), "Notification should open the badge gallery")

        let newest = summary("distance.100")
        XCTAssertTrue(newest.waitForExistence(timeout: uiTimeout))
        waitForValue(newest, "New", "Newest unlock should carry the spotlight")
        let older = summary("first.trip")
        XCTAssertTrue(older.waitForExistence(timeout: uiTimeout))
        XCTAssertNotEqual(older.value as? String, "New", "Only one badge is spotlighted")

        let a = newest.frame, b = older.frame
        let sortsFirst = a.minY < b.minY - 1 || (abs(a.minY - b.minY) <= 1 && a.minX < b.minX)
        XCTAssertTrue(sortsFirst, "Newest unlock sorts first (\(a) vs \(b))")

        let close = app.descendants(matching: .any)["stats.achievement.expanded.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: uiTimeout))
        close.tap()
        XCTAssertTrue(expanded.waitForNonExistence(timeout: uiTimeout))

        let open = app.descendants(matching: .any)["stats.premium.achievements"].firstMatch
        revealSettingsControl(open)
        XCTAssertTrue(open.waitForExistence(timeout: uiTimeout))
        open.tap()
        XCTAssertTrue(expanded.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(newest.waitForExistence(timeout: uiTimeout))
        XCTAssertNotEqual(newest.value as? String, "New", "A plain open must not spotlight")
    }
}

/// January story window (`-UITesting.recapSeason` pins the recap clock to 3 January):
/// the story hub leads the Recap tab and plays.
class RecapSeasonUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.recapSeason"] }

    var storyHub: XCUIElement { app.descendants(matching: .any)["stats.premium.recap"].firstMatch }
    var storySection: XCUIElement { app.descendants(matching: .any)["recap.section.recap"].firstMatch }
    var awardsSection: XCUIElement { app.descendants(matching: .any)["recap.section.awards"].firstMatch }

    func openRecapTab() {
        XCTAssertTrue(yearTab.waitForExistence(timeout: uiTimeout))
        yearTab.tap()
        XCTAssertTrue(app.navigationBars.element.waitForExistence(timeout: uiTimeout))
    }

    func testStoryHubLeadsTheRecapTab() {
        openRecapTab()
        XCTAssertTrue(storyHub.waitForExistence(timeout: uiTimeout), "Story hub shows in the January window")
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: storyHub)
        XCTAssertEqual(XCTWaiter().wait(for: [hittable], timeout: uiTimeout), .completed, "Story hub is on screen without scrolling")
        XCTAssertTrue(awardsSection.waitForExistence(timeout: uiTimeout))
        XCTAssertLessThan(storySection.frame.minY, awardsSection.frame.minY, "Story sits above Year in Review")
    }

    func testStoryPlaysAndCloses() {
        openRecapTab()
        let play = app.descendants(matching: .any)["stats.premium.recap.play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: uiTimeout))
        play.tap()
        XCTAssertTrue(app.descendants(matching: .any)["stats.premium.recap.story"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["stats.premium.recap.segments"].waitForExistence(timeout: 5))
        let forward = app.descendants(matching: .any)["stats.premium.recap.forward"]
        if forward.waitForExistence(timeout: 2) {
            forward.tap()
        }
        let back = app.descendants(matching: .any)["stats.premium.recap.back"]
        if back.waitForExistence(timeout: 2) {
            back.tap()
        }
        let close = app.buttons["stats.premium.recap.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(storyHub.waitForExistence(timeout: 8))
    }
}

/// Same window on the upright Duo: the story leads the leading column, never full width.
final class RecapSeasonDuoUITests: RecapSeasonUITests {
    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + ["-milehound.layout.debugClass", "duoOpen"]
    }

    func testStoryStaysInTheLeadingColumn() {
        openRecapTab()
        let badges = app.descendants(matching: .any)["recap.section.badges"].firstMatch
        XCTAssertTrue(storySection.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(awardsSection.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(badges.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(storyHub.frame.minX, awardsSection.frame.minX, accuracy: 24, "Story and awards share a column")
        XCTAssertLessThan(storySection.frame.minY, awardsSection.frame.minY, "Story leads that column")
        XCTAssertLessThanOrEqual(storyHub.frame.maxX, badges.frame.minX + 1, "Story does not span into the trailing column")
    }
}

/// Default UI-test clock is 15 March: no story hub, but the link still plays last year's story.
final class RecapOffSeasonUITests: MilehoundUITestCase {
    func testStoryHubIsHiddenButTheLinkPlaysTheStory() throws {
        XCTAssertTrue(yearTab.waitForExistence(timeout: uiTimeout))
        yearTab.tap()
        XCTAssertTrue(app.descendants(matching: .any)["recap.section.awards"].firstMatch.waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(app.descendants(matching: .any)["stats.premium.recap"].firstMatch.exists, "No story hub off-season")

        app.open(URL(string: "milehound://stats/recap")!)
        XCTAssertTrue(app.descendants(matching: .any)["stats.premium.recap.story"].waitForExistence(timeout: uiTimeout))
        let close = app.buttons["stats.premium.recap.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertFalse(app.descendants(matching: .any)["stats.premium.recap"].firstMatch.waitForExistence(timeout: 2))
    }
}

/// `-UITesting.journalLargeSeed`: one travel journal with 150 routed trips. Covers the load,
/// drag, selection, and full-map path on a phone that the 138-trip recording stuttered on.
class JournalLargeUITestCase: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.journalLargeSeed"] }

    let journalRow = "journal.row.AAAAAAAA-0000-4000-8000-0000000000E1"

    func openLargeJournal(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout), file: file, line: line)
        let row = app.descendants(matching: .any)[journalRow]
        // iPad lists Travels beside Trips with no segment; the phone switches with one.
        if !row.waitForExistence(timeout: 3) {
            let segment = app.segmentedControls["trips.segment"]
            XCTAssertTrue(segment.waitForExistence(timeout: uiTimeout), file: file, line: line)
            let travels = segment.buttons["Travels"]
            travels.tap()
            // A tap while the seeded store is still settling can be dropped; select again.
            for _ in 0..<2 where !row.waitForExistence(timeout: 5) {
                travels.tap()
            }
        }
        XCTAssertTrue(row.waitForExistence(timeout: uiTimeout), file: file, line: line)
        row.tap()
        let map = app.descendants(matching: .any)["journal.map"]
        // The row's own tap can be dropped the same way.
        for _ in 0..<2 where !map.waitForExistence(timeout: 5) && row.exists && row.isHittable {
            row.tap()
        }
        XCTAssertTrue(
            map.waitForExistence(timeout: uiTimeout),
            "The MapKit travel map is on screen",
            file: file,
            line: line
        )
    }

    func member(_ index: Int) -> String {
        "journal.member.AAAAAAAA-0000-4000-8000-\(String(format: "%012X", index))"
    }
}

final class JournalLargeUITests: JournalLargeUITestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipIf(appRunsOnPad, "Phone sheet; the iPad corner card has JournalPadUITests")
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        try super.tearDownWithError()
    }

    /// The glass back stays through a turn into landscape and still leaves the travel.
    func testJournalBackSurvivesLandscapeAndLeaves() throws {
        openLargeJournal()
        XCTAssertTrue(reachableBack(in: app).waitForExistence(timeout: uiTimeout), "Back missing on travel detail")

        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        let back = reachableBack(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: uiTimeout), "Back missing after turning to landscape")
        XCTAssertTrue(back.isHittable, "Back covered after turning to landscape")
        assertBackNotParkedUnderTheBell(in: app, context: "travel detail landscape")

        back.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)[journalRow].waitForExistence(timeout: uiTimeout),
            "Back did not return to the travels list"
        )
    }

    func testLargeJournalSheetDragsListsAndSelects() throws {
        openLargeJournal()
        let grabber = app.descendants(matching: .any)["journal.sheet.grabber"]
        XCTAssertTrue(grabber.waitForExistence(timeout: uiTimeout))
        let restingTop = grabber.frame.minY

        let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -360)))
        let newest = app.descendants(matching: .any)[member(0)]
        XCTAssertTrue(newest.waitForExistence(timeout: uiTimeout), "Pulling the sheet up lists the trips")
        XCTAssertLessThan(grabber.frame.minY, restingTop - 100, "The sheet snapped to the list detent")

        let second = app.descendants(matching: .any)[member(1)]
        XCTAssertTrue(second.waitForExistence(timeout: uiTimeout))
        second.tap()
        // Rapid re-selection must settle on the last tap and leave the app responsive.
        newest.tap()
        second.tap()
        XCTAssertTrue(second.isHittable)

        let top = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 360)))
        XCTAssertTrue(newest.waitForNonExistence(timeout: uiTimeout), "Pulling down returns to the summary")
    }

    func testLargeJournalExpandsMapAndReturns() throws {
        openLargeJournal()
        let expand = app.buttons["Expand map"]
        XCTAssertTrue(expand.waitForExistence(timeout: uiTimeout))
        expand.tap()
        let grabber = app.descendants(matching: .any)["journal.sheet.grabber"]
        XCTAssertTrue(grabber.waitForNonExistence(timeout: uiTimeout) || !grabber.isHittable)

        let collapse = app.buttons["Show details"]
        XCTAssertTrue(collapse.waitForExistence(timeout: uiTimeout))
        collapse.tap()
        XCTAssertTrue(grabber.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["Expand map"].waitForExistence(timeout: uiTimeout))
    }

    func testLargeJournalSheetDragTiming() throws {
        openLargeJournal()
        let grabber = app.descendants(matching: .any)["journal.sheet.grabber"]
        XCTAssertTrue(grabber.waitForExistence(timeout: uiTimeout))
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTClockMetric()], options: options) {
            let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -360)))
            let up = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            up.press(forDuration: 0.05, thenDragTo: up.withOffset(CGVector(dx: 0, dy: 360)))
        }
    }
}

/// iPad keeps the travel card in the bottom-trailing corner at 44% of the width,
/// portrait (stacked) and landscape (floating panel), with 150 routed trips behind it.
final class JournalPadUITests: JournalLargeUITestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(appRunsOnPad, "iPad layout")
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        try super.tearDownWithError()
    }

    func testPadCornerCardPortraitAndLandscape() throws {
        XCUIDevice.shared.orientation = .portrait
        openLargeJournal()
        try assertCornerCardOpensAndCloses()

        XCUIDevice.shared.orientation = .landscapeLeft
        try assertCornerCardOpensAndCloses()
    }

    private func assertCornerCardOpensAndCloses(file: StaticString = #filePath, line: UInt = #line) throws {
        let card = app.descendants(matching: .any)["journal.floatingCard"]
        XCTAssertTrue(card.waitForExistence(timeout: uiTimeout), file: file, line: line)
        let window = app.windows.firstMatch.frame
        // Let a rotation settle before reading frames.
        let settled = expectation(for: NSPredicate { _, _ in
            let frame = card.frame
            return frame.maxX <= window.maxX + 0.5 && frame.width < window.width * 0.6
        }, evaluatedWith: nil)
        wait(for: [settled], timeout: uiTimeout)

        let frame = card.frame
        XCTAssertEqual(frame.width / window.width, 0.44, accuracy: 0.03, "Card is 44% of the width", file: file, line: line)
        XCTAssertGreaterThan(frame.minX, window.midX - 1, "Card sits on the trailing side", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxY, window.maxY, "Card stays on screen", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, window.minY, file: file, line: line)

        let expand = app.descendants(matching: .any)["journal.cornerCard.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: uiTimeout), file: file, line: line)
        expand.tap()
        let member = app.descendants(matching: .any)["journal.cornerCard.member"].firstMatch
        XCTAssertTrue(member.waitForExistence(timeout: uiTimeout), "Opening lists the trips", file: file, line: line)
        XCTAssertLessThanOrEqual(card.frame.maxY, window.maxY, "Open card stays on screen", file: file, line: line)
        XCTAssertGreaterThanOrEqual(card.frame.minY, window.minY, file: file, line: line)

        let collapse = app.descendants(matching: .any)["journal.cornerCard.collapse"]
        XCTAssertTrue(collapse.waitForExistence(timeout: uiTimeout), file: file, line: line)
        collapse.tap()
        XCTAssertTrue(member.waitForNonExistence(timeout: uiTimeout), file: file, line: line)
    }
}
