import XCTest

/// Apple Intelligence surfaces with the deterministic runner. The model only parses questions;
/// every number on screen comes from the seeded store.
class IntelligenceUITestCase: MilehoundUITestCase {
    override var extraLaunchArguments: [String] {
        ["-UITesting.intelligenceFake", "-UITesting.expenseQASeed", "-UITesting.fillUpSeed"]
    }

    func any(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    func reveal(_ element: XCUIElement) {
        for _ in 0..<12 {
            if element.waitForExistence(timeout: 1), element.isHittable { return }
            if element.exists, !element.isHittable {
                app.swipeDown()
                if element.isHittable { return }
            }
            app.swipeUp()
        }
    }

    func openStatsAssistant() {
        XCTAssertTrue(statsTab.waitForExistence(timeout: uiTimeout))
        statsTab.tap()
        let entry = any("assistant.entry")
        reveal(entry)
        XCTAssertTrue(entry.waitForExistence(timeout: uiTimeout), "Ask entry shows when the model is available")
        entry.tap()
        XCTAssertTrue(any("assistant.question").waitForExistence(timeout: uiTimeout))
    }

    /// The panel fades in after `glassPanelOpenDelay`; a tap during the fade does not focus the field.
    func ask(_ question: String) {
        let field = any("assistant.question")
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        for _ in 0..<4 where !hasKeyboardFocus(field) {
            field.tap()
            _ = XCTWaiter.wait(for: [expectation(for: NSPredicate { _, _ in self.hasKeyboardFocus(field) }, evaluatedWith: nil)], timeout: 2)
        }
        field.typeText(question)
        any("assistant.ask").tap()
    }

    private func hasKeyboardFocus(_ element: XCUIElement) -> Bool {
        (element.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
    }

    func assertPanelCloses(file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: any("assistant.question"))
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 3), .completed, "The panel closes with its fade, never lingers", file: file, line: line)
    }

    func openVehicle(named name: String) {
        XCTAssertTrue(pairingTab.waitForExistence(timeout: uiTimeout))
        pairingTab.tap()
        let row = app.staticTexts[name].firstMatch
        reveal(row)
        XCTAssertTrue(row.waitForExistence(timeout: uiTimeout), "\(name) should be listed")
        row.tap()
        // iPad shows a vehicle summary pane first; Vehicle care opens the full screen.
        let care = any("vehicles.care.open")
        if care.waitForExistence(timeout: 2) {
            care.tap()
            return
        }
        // A tap while the seeded store is still settling can be dropped; the list stays up.
        let listed = any("vehicles.row")
        for _ in 0..<2 where !listed.waitForNonExistence(timeout: 3) && row.exists && row.isHittable {
            row.tap()
        }
    }
}

final class AssistantUITests: IntelligenceUITestCase {
    func testAskSpendThisMonthShowsAnswerAndSource() {
        openStatsAssistant()
        ask("How much did I spend this month?")
        let answer = any("assistant.answer")
        XCTAssertTrue(answer.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(any("assistant.source").waitForExistence(timeout: 5), "Show Records leads to the data")
    }

    func testExampleQuestionAsksImmediately() {
        openStatsAssistant()
        let example = any("assistant.example")
        XCTAssertTrue(example.waitForExistence(timeout: uiTimeout))
        example.tap()
        XCTAssertTrue(any("assistant.answer").waitForExistence(timeout: uiTimeout))
    }

    func testFuelShareQuestionForSeededVehicle() {
        openStatsAssistant()
        ask("Expense QA: how much of this month's spending was fuel?")
        let answer = any("assistant.answer")
        XCTAssertTrue(answer.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(answer.label.contains("%") || app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "%")).count > 0)
    }

    func testShowRecordsOpensStats() {
        openStatsAssistant()
        ask("How much did I spend this month?")
        let source = any("assistant.source")
        XCTAssertTrue(source.waitForExistence(timeout: uiTimeout))
        source.tap()
        XCTAssertFalse(any("assistant.question").waitForExistence(timeout: 2), "The panel closes when it opens the records")
    }

    /// The phone panel is modal over the tab bar; tapping outside it is how it closes.
    /// The iPad floating panel has no backdrop and closes with its own Close.
    func testTapOutsideClosesThePanel() throws {
        try XCTSkipIf(appRunsOnPad, "Phone bottom panel only")
        openStatsAssistant()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        assertPanelCloses()
    }

    func testVehicleExpensesEntryAnswersForThatVehicle() {
        openVehicle(named: "Expense QA")
        let entry = any("assistant.entry")
        reveal(entry)
        XCTAssertTrue(entry.waitForExistence(timeout: uiTimeout), "Ask sits in the vehicle expenses header")
        entry.tap()
        ask("How much did I spend this month?")
        let answer = any("assistant.answer")
        XCTAssertTrue(answer.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Expense QA")).count > 0,
            "The answer names the vehicle the panel was opened from"
        )
    }
}

final class AssistantUnavailableUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.intelligenceUnavailable", "-UITesting.expenseQASeed"] }

    func testNoAskEntryAndSettingsExplainsWhy() {
        XCTAssertTrue(statsTab.waitForExistence(timeout: uiTimeout))
        statsTab.tap()
        XCTAssertFalse(app.descendants(matching: .any)["assistant.entry"].firstMatch.waitForExistence(timeout: 3))

        settingsTab.tap()
        let status = app.descendants(matching: .any)["settings.intelligence.status"].firstMatch
        revealSettingsControl(status)
        XCTAssertTrue(status.waitForExistence(timeout: uiTimeout), "Settings says why suggestions are off")
    }
}

final class AssistantSettingOffUITests: IntelligenceUITestCase {
    func testSwitchingSuggestionsOffHidesAsk() {
        XCTAssertTrue(settingsTab.waitForExistence(timeout: uiTimeout))
        settingsTab.tap()
        let toggle = any("settings.intelligence")
        revealSettingsControl(toggle)
        XCTAssertTrue(toggle.waitForExistence(timeout: uiTimeout))
        if (toggle.value as? String) == "1" {
            // A centre tap lands on the label of a wide iPad row; the knob sits at the top trailing edge.
            let frame = toggle.frame
            toggle.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.width - 30, dy: min(22, frame.height / 2)))
                .tap()
        }
        XCTAssertEqual(toggle.value as? String, "0", "Suggestions switch is off")

        statsTab.tap()
        XCTAssertFalse(any("assistant.entry").waitForExistence(timeout: 3))
    }
}

final class AssistantAppLockUITests: IntelligenceUITestCase {
    override var extraLaunchArguments: [String] { super.extraLaunchArguments + ["-UITesting.appLockOn"] }

    func testLockedAppNeverShowsAnswers() {
        XCTAssertFalse(any("assistant.answer").waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "6,250")).firstMatch.exists)
    }
}

final class AssistantPadUITests: IntelligenceUITestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        guard appRunsOnPad else { return }
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    func testPadShowsAFloatingPanelOnTheTrailingEdge() throws {
        guard appRunsOnPad else { throw XCTSkip("iPad only") }
        openStatsAssistant()
        let field = any("assistant.question")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(field.frame.minX, window.midX, "Floating panel sits on the trailing half")
        XCTAssertLessThanOrEqual(field.frame.width, 412, "Never wider than the floating panel")
        XCTAssertTrue(any("assistant.close").exists, "Side panels carry their own Close")
    }

    /// The floating panel leaves the tab bar reachable; switching tabs closes it.
    func testTabSwitchClosesThePanel() throws {
        guard appRunsOnPad else { throw XCTSkip("iPad only") }
        openStatsAssistant()
        tripsTab.tap()
        assertPanelCloses()
    }
}

final class AssistantDuoBookUITests: IntelligenceUITestCase {
    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + ["-milehound.layout.debugClass", "duoOpen", "-UITesting.hingeFullyOpen"]
    }

    func testBookPaneStaysOnOneSideOfTheHinge() throws {
        guard appRunsOnPad else { throw XCTSkip("Book posture runs on the iPad simulator") }
        XCUIDevice.shared.orientation = .landscapeLeft
        openStatsAssistant()
        let field = any("assistant.question")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(field.frame.minX, window.midX, "Ask panel lives in the trailing pane")
    }
}

final class FuelStatusUITests: IntelligenceUITestCase {
    func testSeededFillUpsShowLevelRangeAndReminder() {
        openVehicle(named: "Fuel Seed")
        let level = any("vehicle.fuelStatus.level")
        reveal(level)
        XCTAssertTrue(level.waitForExistence(timeout: uiTimeout), "Tank size plus a full fill gives a level")
        // The reminder row sits under the level; on a tall detail page the list has not built it yet.
        let reminder = any("vehicle.fuelStatus.lowReminder")
        reveal(reminder)
        XCTAssertTrue(reminder.waitForExistence(timeout: 5))
    }

    func testFuelExpenseAsksForLitresAndFullTank() {
        openVehicle(named: "Fuel Seed")
        let add = any("expense.add")
        reveal(add)
        XCTAssertTrue(add.waitForExistence(timeout: uiTimeout))
        add.tap()
        let category = any("expense.category")
        XCTAssertTrue(category.waitForExistence(timeout: uiTimeout))
        category.tap()
        let fuel = any("expense.category.fuel")
        XCTAssertTrue(fuel.waitForExistence(timeout: uiTimeout))
        fuel.tap()
        let litres = any("expense.fuelVolume")
        reveal(litres)
        XCTAssertTrue(litres.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(any("expense.fullTank").waitForExistence(timeout: 5))
        let amount = any("expense.amount")
        XCTAssertEqual(amount.frame.midY, litres.frame.midY, accuracy: 2, "Amount and litres share one row")
        XCTAssertLessThan(amount.frame.maxX, litres.frame.minX)
        let receipt = any("vehicles.care.expense.receipt.add")
        XCTAssertTrue(receipt.exists)
        XCTAssertGreaterThan(receipt.frame.minY, category.frame.minY, "Receipt sits under the category")
        XCTAssertLessThan(receipt.frame.maxY, amount.frame.minY, "Receipt sits above the amount")
    }

    func testVehicleEditorHasTankCapacity() {
        openVehicle(named: "Fuel Seed")
        let capacity = any("vehicle.tankCapacity")
        reveal(capacity)
        XCTAssertTrue(capacity.waitForExistence(timeout: uiTimeout))
    }
}

/// Commute questions over the seeded Home/Work trips (latest March and February).
final class AssistantCommuteUITests: IntelligenceUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.intelligenceFake", "-UITesting.commuteSeed"] }

    private func label(_ identifier: String) -> String {
        let element = any(identifier)
        return element.label.isEmpty ? (element.value as? String ?? "") : element.label
    }

    private func waitForFebruary() {
        let february = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "February"),
            object: any("assistant.interpretation")
        )
        XCTAssertEqual(XCTWaiter.wait(for: [february], timeout: uiTimeout), .completed, "The follow-up moves the question to February")
    }

    func testCommuteFollowUpResetAndShowRecords() {
        openStatsAssistant()
        ask("Mart'ta işe gidip gelmek kaça mal oldu?")
        XCTAssertTrue(any("assistant.answer").waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(any("assistant.basis").waitForExistence(timeout: 5), "Commute answers say which trips were counted")
        XCTAssertTrue(any("assistant.interpretation").waitForExistence(timeout: 5))
        XCTAssertTrue(label("assistant.interpretation").contains("March"), label("assistant.interpretation"))

        ask("ya Şubat'ta?")
        waitForFebruary()
        XCTAssertTrue(label("assistant.interpretation").contains("Commute"), "The follow-up keeps the commute scope")

        any("assistant.context.reset").tap()
        XCTAssertFalse(any("assistant.interpretation").waitForExistence(timeout: 2), "Reset clears the remembered question")

        ask("Mart'ta işe gidip gelmek kaça mal oldu?")
        let source = any("assistant.source")
        XCTAssertTrue(source.waitForExistence(timeout: uiTimeout))
        source.tap()
        let search = app.textFields["trips.search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: uiTimeout), "Show Records opens Trips")
        let filtered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "March"), object: search)
        XCTAssertEqual(
            XCTWaiter.wait(for: [filtered], timeout: 5), .completed,
            "Trips open filtered to the month asked about; search reads \(search.value as? String ?? "nil")"
        )
    }

    func testCommuteAnswerSurvivesRotation() {
        openStatsAssistant()
        ask("Mart'ta işe gidip gelmek kaça mal oldu?")
        XCTAssertTrue(any("assistant.interpretation").waitForExistence(timeout: uiTimeout))
        let orientations: [(UIDeviceOrientation, String)] = [
            (.landscapeLeft, "landscapeLeft"),
            (.portrait, "portrait"),
            (.landscapeRight, "landscapeRight"),
            (.portrait, "portraitAgain"),
        ]
        for (orientation, name) in orientations {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(any("assistant.answer").waitForExistence(timeout: uiTimeout), "Answer lost after \(name)")
            XCTAssertTrue(any("assistant.interpretation").exists, "Remembered question lost after \(name)")
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "commute-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        ask("ya Şubat'ta?")
        waitForFebruary()
    }
}

/// Trip titles: the user's title is kept, found by search, and an empty field goes back to automatic.
final class TripTitleUITests: MilehoundUITestCase {
    private var firstRow: XCUIElement { app.buttons["trips.row.first"] }

    private func revealHittable(_ element: XCUIElement) {
        for _ in 0..<10 where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
    }

    private func goBack() {
        for button in [app.buttons["tripDetail.back"], app.buttons["settings.detail.back"], app.navigationBars.buttons["BackButton"], app.navigationBars.buttons.firstMatch]
        where button.waitForExistence(timeout: 2) && button.isHittable {
            button.tap()
            return
        }
    }

    /// A tap that lands while the panel is still coasting from `revealHittable`'s swipe only
    /// stops the scroll, as on a device, and the field never takes the keyboard. Tap again
    /// until it does.
    private func focus(_ field: XCUIElement) {
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<3 {
            field.tap()
            let wait = XCTNSPredicateExpectation(predicate: focused, object: field)
            if XCTWaiter().wait(for: [wait], timeout: 2) == .completed { return }
            // The field can rest half under the tab bar, which takes the tap. Lift it clear.
            if field.frame.maxY > app.frame.maxY * 0.85 {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)))
            }
        }
        XCTFail("The title field never took the keyboard")
    }

    private func editTitle(_ text: String?) {
        XCTAssertTrue(firstRow.waitForExistence(timeout: uiTimeout))
        firstRow.tap()
        let field = app.textFields["trip.title.field"]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout), "The edit panel has a title field")
        revealHittable(field)
        focus(field)
        let current = (field.value as? String) ?? ""
        if current != field.placeholderValue, !current.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        if let text { field.typeText(text) }
        field.typeText("\n")
        let save = app.buttons["tripDetail.save"]
        revealHittable(save)
        save.tap()
        goBack()
    }

    func testUserTitleShowsInRowSearchAndGoesBackToAutomatic() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(firstRow.waitForExistence(timeout: uiTimeout))
        let automatic = firstRow.label

        editTitle("Okul servisi")
        let titled = NSPredicate(format: "label BEGINSWITH %@", "Okul servisi")
        expectation(for: titled, evaluatedWith: firstRow)
        waitForExpectations(timeout: uiTimeout)

        let search = app.textFields["trips.search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: uiTimeout))
        search.tap()
        search.typeText("okul serv")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Okul servisi")).firstMatch.waitForExistence(timeout: uiTimeout),
                      "Search finds the title")
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 9))
        search.typeText("\n")

        editTitle(nil)
        let back = NSPredicate(format: "label == %@", automatic)
        expectation(for: back, evaluatedWith: firstRow)
        waitForExpectations(timeout: uiTimeout)
    }

    func testTitleFieldKeepsTextAndFocusThroughRotation() {
        XCTAssertTrue(firstRow.waitForExistence(timeout: uiTimeout))
        firstRow.tap()
        let field = app.textFields["trip.title.field"]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        revealHittable(field)
        focus(field)
        field.typeText("Pazar kahvaltısı")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(field.waitForExistence(timeout: uiTimeout), "Title field lost after \(orientation.rawValue)")
            XCTAssertEqual(field.value as? String, "Pazar kahvaltısı")
        }
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard stays up for the focused title")
    }
}

final class WeeklyDigestUITests: IntelligenceUITestCase {
    func testDigestLineShowsUnderTheWeekSummaryAndHidesWhileSearching() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        tripsTab.tap()
        let line = any("trips.week.digest")
        XCTAssertTrue(line.waitForExistence(timeout: uiTimeout), "Digest line shows when the model is ready and the week has trips")
        let search = app.textFields["trips.search"]
        XCTAssertTrue(search.waitForExistence(timeout: uiTimeout))
        search.tap()
        search.typeText("a")
        XCTAssertTrue(line.waitForNonExistence(timeout: uiTimeout), "Digest line steps aside while searching")
    }

    func testNotificationSwitchIsOffAndTurnsOn() {
        XCTAssertTrue(settingsTab.waitForExistence(timeout: uiTimeout))
        settingsTab.tap()
        let toggle = any("settings.weeklyDigest")
        revealSettingsControl(toggle)
        XCTAssertTrue(toggle.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(toggle.value as? String, "0", "Off by default")
        let frame = toggle.frame
        toggle.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.width - 30, dy: min(22, frame.height / 2)))
            .tap()
        XCTAssertEqual(toggle.value as? String, "1")
    }
}

final class WeeklyDigestUnavailableUITests: MilehoundUITestCase {
    override var extraLaunchArguments: [String] { ["-UITesting.intelligenceUnavailable", "-UITesting.expenseQASeed"] }

    func testNoDigestLineWithoutTheModel() {
        XCTAssertTrue(tripsTab.waitForExistence(timeout: uiTimeout))
        tripsTab.tap()
        XCTAssertFalse(app.descendants(matching: .any)["trips.week.digest"].waitForExistence(timeout: 3))
    }
}
