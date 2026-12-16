import XCTest

final class StorageUITests: XCTestCase {
    @MainActor func testNativeFilePickersCancelWithoutChangingData() throws {
        let app = launch()
        app.tabBars.buttons["Настройки"].tap(); app.buttons["storage-link"].tap()
        XCTAssertTrue(app.staticTexts["Рабочие данные"].waitForExistence(timeout: 5))
        capture("Размер данных и резервная копия", app)
        tap("export-backup", app)
        XCTAssertTrue(app.buttons["save-prepared-export"].waitForExistence(timeout: 10)); app.buttons["save-prepared-export"].tap()
        cancelFilePicker(app)
        XCTAssertTrue(app.staticTexts["storage-notice"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["storage-notice"].label.contains("отменено"))
        tap("import-backup", app)
        cancelFilePicker(app)
        XCTAssertTrue(app.navigationBars["Данные на устройстве"].waitForExistence(timeout: 5))
        app.terminate(); app.launch()
        app.tabBars.buttons["Адреса"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cafe-row-")).firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor func testCleanupProtectsActiveRunAndCacheClearKeepsItAfterRestart() throws {
        let app = launch()
        XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 5)); app.buttons["add-run"].tap()
        let cafe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-")).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5)); cafe.tap(); app.buttons["save-run-selection"].tap()
        app.tabBars.buttons["Настройки"].tap(); app.buttons["storage-link"].tap()
        tap("history-cleanup", app)
        tap("preview-history-cleanup", app)
        let deletion = app.buttons["delete-history"]
        for _ in 0..<3 { if deletion.exists { break }; swipe(app) }
        XCTAssertTrue(deletion.exists); XCTAssertFalse(deletion.isEnabled)
        capture("Очистка периода — активный выезд защищён", app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap("clear-cache", app)
        let clear = app.alerts.buttons["Очистить"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 3)); clear.tap()
        XCTAssertTrue(app.buttons["refresh-storage-usage"].waitForExistence(timeout: 5))
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "run-row-")).firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Проверки"].waitForExistence(timeout: 10))
        return app
    }
    @MainActor private func cancelFilePicker(_ app: XCUIApplication) {
        let picker = DeviceFilePickerUI.root(app)
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        let cancel = picker.buttons.matching(NSPredicate(format: "label IN %@", ["Отменить", "Отмена", "Cancel"]))
            .allElementsBoundByIndex.first { $0.isHittable }
        capture("Системный выбор файла", app)
        if let cancel { cancel.tap() }
        else {
            // Export on this runtime has Save and no Cancel; dismiss the system sheet.
            // Scope the query to the picker so the covered app's Cancel cannot match.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).press(forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        }
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        let discard = app.buttons["discard-prepared-export"]
        if discard.exists && discard.isHittable { discard.tap() }
    }
    @MainActor private func tap(_ id: String, _ app: XCUIApplication) {
        let button = app.buttons[id]
        func ready() -> Bool { button.exists && button.isHittable && button.frame.midY < app.frame.maxY - 125 }
        for _ in 0..<6 { if ready() { break }; swipe(app) }
        XCTAssertTrue(ready(), id); button.tap()
    }
    @MainActor private func swipe(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.75)).press(forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.3)))
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
}
