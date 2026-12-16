import XCTest

final class ShellUITests: XCTestCase {
    @MainActor func testTabsAndPreferencesPersistAcrossProcessRestart() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Проверки"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Адреса"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cafe-row-")).firstMatch.exists)
        app.tabBars.buttons["Финансы"].tap()
        XCTAssertTrue(app.staticTexts["finance-debt"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Настройки"].tap()
        app.buttons["appearance-link"].tap()
        app.buttons["theme-dark"].tap()
        XCTAssertTrue(app.buttons["theme-dark"].isSelected)
        let dark = XCTAttachment(screenshot: app.screenshot())
        dark.name = "Тёмная тема"
        dark.lifetime = .keepAlways
        add(dark)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["recipient-link"].tap()
        let recipient = app.textFields["recipient-field"]
        XCTAssertTrue(recipient.waitForExistence(timeout: 3))
        recipient.tap()
        recipient.typeText("70001234567")
        // Confirm the input event was delivered, then terminate without leaving the field.
        XCTAssertEqual(recipient.value as? String, "70001234567")
        app.terminate()
        app.launch()
        app.tabBars.buttons["Настройки"].tap()
        app.buttons["recipient-link"].tap()
        XCTAssertEqual(app.textFields["recipient-field"].value as? String, "70001234567")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["appearance-link"].tap()
        XCTAssertTrue(app.buttons["theme-dark"].isSelected)
        app.buttons["theme-light"].tap()
        let light = XCTAttachment(screenshot: app.screenshot())
        light.name = "Светлая тема"
        light.lifetime = .keepAlways
        add(light)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["storage-link"].tap()
        XCTAssertTrue(app.staticTexts["Рабочие данные"].waitForExistence(timeout: 3))
    }
}
