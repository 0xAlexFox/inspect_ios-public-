import XCTest

final class CafeDirectoryUITests: XCTestCase {
    @MainActor func testCreateEditArchiveRestoreAndReopenDirectory() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        app.tabBars.buttons["Адреса"].tap()
        XCTAssertTrue(app.buttons["add-cafe"].waitForExistence(timeout: 5))
        app.buttons["add-cafe"].tap()
        app.buttons["save-cafe"].tap()
        XCTAssertTrue(app.staticTexts["cafe-save-error"].exists)
        enter("Control Cafe", into: "cafe-name", app: app)
        enter("Kazan, Test Street, 7", into: "cafe-address", app: app)
        enter("0016", into: "cafe-code", app: app)
        app.buttons["save-cafe"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap(); search.typeText("0016")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cafe-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap()
        XCTAssertTrue(app.staticTexts["Kazan, Test Street, 7"].waitForExistence(timeout: 3))
        app.buttons["copy-cafe-address"].tap()
        XCTAssertTrue(app.staticTexts["Адрес скопирован"].exists)
        app.buttons["cafe-route"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Для маршрута нужны")).firstMatch.waitForExistence(timeout: 3))
        app.buttons["edit-cafe"].tap()
        enter(" Changed", into: "cafe-name", app: app)
        app.buttons["save-cafe"].tap()
        XCTAssertTrue(app.staticTexts["Control Cafe Changed"].waitForExistence(timeout: 3))
        app.buttons["archive-cafe"].tap()
        app.buttons["Архивировать"].tap()
        XCTAssertTrue(app.staticTexts["Адрес в архиве"].waitForExistence(timeout: 3))
        app.navigationBars.buttons["Готово"].tap()
        XCTAssertTrue(app.staticTexts["Ничего не найдено"].waitForExistence(timeout: 3))
        app.buttons["directory-filter"].tap()
        app.buttons["Архивные"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 3)); row.tap()
        app.buttons["restore-cafe"].tap()
        app.terminate()
        app.launch()
        app.tabBars.buttons["Адреса"].tap()
        app.searchFields.firstMatch.tap(); app.searchFields.firstMatch.typeText("0016")
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap()
        XCTAssertTrue(app.staticTexts["Control Cafe Changed"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Адрес в архиве"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Карточка адреса"; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor private func enter(_ text: String, into id: String, app: XCUIApplication) {
        let field = app.textFields[id].exists ? app.textFields[id] : app.textViews[id]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap(); field.typeText(text)
    }
}
