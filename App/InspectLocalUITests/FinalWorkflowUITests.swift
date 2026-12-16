import XCTest

final class FinalWorkflowUITests: XCTestCase {
    @MainActor func testExportPreparationAllowsOtherTabsAndFileCanBeSavedFromThere() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope",UUID().uuidString,"-ui-test-export-delay","-AppleLanguages","(ru)","-AppleLocale","ru_RU"]
        app.launch(); XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Настройки"].tap(); app.buttons["storage-link"].tap()
        let export = app.buttons["export-backup"]
        XCTAssertTrue(export.waitForExistence(timeout: 5)); export.tap()
        XCTAssertTrue(app.buttons["cancel-background-export"].waitForExistence(timeout: 3))
        let addresses = app.tabBars.buttons["Адреса"]
        XCTAssertTrue(addresses.isHittable); addresses.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.searchFields.firstMatch.isHittable)
        let save = app.buttons["save-prepared-export"]
        XCTAssertTrue(save.waitForExistence(timeout: 12))
        XCTAssertFalse(app.otherElements["Browse View (Picker)"].exists)
        XCTAssertTrue(app.searchFields.firstMatch.isHittable)
        XCTAssertTrue(app.buttons["add-cafe"].isHittable)
        let ready = XCTAttachment(screenshot: app.screenshot()); ready.name = "Копия готова после перехода в адреса"; ready.lifetime = .keepAlways; add(ready)
        save.tap()
        XCTAssertTrue(app.otherElements["Browse View (Picker)"].waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5,dy: 0.08)).press(forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5,dy: 0.85)))
        XCTAssertTrue(app.otherElements["Browse View (Picker)"].waitForNonExistence(timeout: 5))
        let discard = app.buttons["discard-prepared-export"]
        if discard.exists && discard.isHittable { discard.tap() }
        XCTAssertTrue(app.staticTexts["storage-notice"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.searchFields.firstMatch.exists)
    }
}
