import XCTest

// Opt-in: the owner changes connectivity and locks/unlocks the physical phone.
// The ordinary unattended suite skips this case.
final class DeviceOfflineLockUITests: XCTestCase {
    @MainActor func testOwnerOfflineLockAndLocalWritesPersist() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Requires a physical iPhone and the owner")
        #else
        guard ProcessInfo.processInfo.environment["INSPECT_OWNER_OFFLINE_CHECK"] == "1" else {
            throw XCTSkip("Opt in only during an agreed physical offline/lock session")
        }
        continueAfterFailure = false
        executionTimeAllowance = 1800
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch(); XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Настройки"].tap(); app.buttons["appearance-link"].tap()
        app.buttons["theme-dark"].tap(); DeviceTestNavigation.back(app)
        app.buttons["recipient-link"].tap()
        let recipient = app.textFields["recipient-field"]
        XCTAssertTrue(recipient.waitForExistence(timeout: 5)); recipient.tap(); recipient.typeText("70001234567")
        XCTAssertEqual(recipient.value as? String, "70001234567")
        FileHandle.standardOutput.write(Data("\nIPH_OWNER_READY_OFFLINE_LOCK\n".utf8))
        let left = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.state != .runningForeground }, object: nil)
        guard XCTWaiter.wait(for: [left], timeout: 900) == .completed else {
            throw XCTSkip("Owner interaction did not start; offline/lock acceptance remains pending")
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 900))
        XCTAssertEqual(recipient.value as? String, "70001234567")
        capture("После офлайн-блокировки — полный номер", app)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Настройки"].tap(); app.buttons["recipient-link"].tap()
        XCTAssertEqual(recipient.value as? String, "70001234567")
        DeviceTestNavigation.back(app); app.buttons["appearance-link"].tap()
        XCTAssertTrue(app.buttons["theme-dark"].isSelected)
        DeviceTestNavigation.back(app)
        app.tabBars.buttons["Финансы"].tap()
        XCTAssertTrue(app.staticTexts["finance-debt"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Адреса"].tap(); app.buttons["add-cafe"].tap()
        app.textFields["cafe-name"].tap(); app.textFields["cafe-name"].typeText("Offline control")
        let address = app.textFields["cafe-address"].exists ? app.textFields["cafe-address"] : app.textViews["cafe-address"]
        address.tap(); address.typeText("Test Street, 7")
        app.buttons["save-cafe"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.tabBars.buttons["Проверки"].tap(); app.buttons["add-run"].tap()
        let point = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-")).firstMatch
        XCTAssertTrue(point.waitForExistence(timeout: 5)); point.tap(); app.buttons["save-run-selection"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "visit-row-")).firstMatch.waitForExistence(timeout: 5))
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "run-row-")).firstMatch.waitForExistence(timeout: 10))
        app.tabBars.buttons["Адреса"].tap(); app.searchFields.firstMatch.tap(); app.searchFields.firstMatch.typeText("Offline control")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cafe-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap()
        XCTAssertTrue(app.staticTexts["Test Street, 7"].waitForExistence(timeout: 5))
        capture("Офлайн-точка после повторного запуска", app)
        #endif
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
