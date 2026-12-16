import XCTest

final class RunUITests: XCTestCase {
    @MainActor func testRemovePointRequiresCenteredConfirmationAndCancelKeepsPoint() throws {
        checkRemovePoint(theme: "light")
    }

    @MainActor func testRemovePointInDarkAppearance() throws {
        checkRemovePoint(theme: "dark")
    }

    @MainActor private func checkRemovePoint(theme: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Настройки"].tap()
        app.buttons["appearance-link"].tap()
        app.buttons["theme-" + theme].tap()
        XCTAssertTrue(app.buttons["theme-" + theme].isSelected)
        app.tabBars.buttons["Проверки"].tap()
        app.buttons["add-run"].tap()
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-"))
        XCTAssertTrue(choices.element(boundBy: 1).waitForExistence(timeout: 5))
        let firstChoice = choices.element(boundBy: 0).identifier
        let secondChoice = choices.element(boundBy: 1).identifier
        app.buttons[firstChoice].tap(); app.buttons[secondChoice].tap()
        app.buttons["save-run-selection"].tap()
        XCTAssertTrue(app.staticTexts["run-point-count"].waitForExistence(timeout: 5))
        let visits = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "visit-row-"))
        let firstID = visits.element(boundBy: 0).identifier
        let secondID = visits.element(boundBy: 1).identifier
        let alert = app.alerts["Убрать точку из выезда?"]

        app.buttons[firstID].swipeLeft()
        XCTAssertTrue(app.buttons["Убрать"].waitForExistence(timeout: 3))
        XCTAssertFalse(alert.exists, "A full swipe must not bypass the explicit button")
        XCTAssertEqual(app.staticTexts["run-point-count"].label, "Точек: 2")
        capture("Красная кнопка удаления точки — " + theme, app)
        app.buttons["Убрать"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertEqual(alert.buttons.count, 2)
        XCTAssertEqual(alert.frame.midX, app.frame.midX, accuracy: app.frame.width * 0.1)
        XCTAssertEqual(alert.frame.midY, app.frame.midY, accuracy: app.frame.height * 0.15)
        XCTAssertTrue(alert.buttons["Убрать"].exists)
        capture("Центральное подтверждение удаления точки — " + theme, app)
        alert.buttons["Отменить"].tap()
        XCTAssertEqual(app.staticTexts["run-point-count"].label, "Точек: 2")
        XCTAssertTrue(app.buttons[firstID].exists); XCTAssertTrue(app.buttons[secondID].exists)
        XCTAssertEqual(visits.element(boundBy: 0).identifier, firstID)
        XCTAssertEqual(visits.element(boundBy: 1).identifier, secondID)

        app.buttons[secondID].swipeLeft()
        app.buttons["Убрать"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["Убрать"].tap()
        XCTAssertEqual(app.staticTexts["run-point-count"].label, "Точек: 1")
        XCTAssertTrue(app.buttons[firstID].exists); XCTAssertFalse(app.buttons[secondID].exists)
        app.terminate(); app.launch()
        let runs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "run-row-"))
        XCTAssertTrue(runs.firstMatch.waitForExistence(timeout: 5)); runs.firstMatch.tap()
        XCTAssertTrue(app.buttons[firstID].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons[secondID].exists)
        XCTAssertEqual(app.staticTexts["run-point-count"].label, "Точек: 1")
    }

    @MainActor func testCreateSelectSkipFinishReopenAddAndPersistRun() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10))
        app.buttons["add-run"].tap()
        let done = app.buttons["save-run-selection"]
        XCTAssertTrue(done.waitForExistence(timeout: 5)); XCTAssertFalse(done.isEnabled)
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-"))
        let first = choices.element(boundBy: 0), second = choices.element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        let firstID = first.identifier, secondID = second.identifier
        first.tap(); app.buttons[secondID].tap()
        XCTAssertTrue(app.staticTexts["Выбрано: 2"].exists)
        app.buttons["Скрыть клавиатуру"].tap()
        app.descendants(matching: .any).matching(identifier: "selected-cafes").firstMatch.tap()
        app.buttons["remove-selected-cafe-" + firstID.replacingOccurrences(of: "pick-cafe-", with: "")].tap()
        XCTAssertTrue(app.staticTexts["Выбрано: 1"].exists)
        app.buttons[firstID].tap(); done.tap()
        XCTAssertTrue(app.staticTexts["run-point-count"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["run-point-count"].label, "Точек: 2")
        let visits = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "visit-row-"))
        XCTAssertEqual(visits.count, 2)
        visits.element(boundBy: 0).tap()
        app.buttons["copy-visit-address"].tap()
        XCTAssertTrue(app.staticTexts["Адрес скопирован"].exists)
        app.buttons["open-visit-report"].tap()
        app.buttons["question-line_greeting"].tap()
        app.buttons["answer-line_greeting-yes"].tap()
        DeviceTestNavigation.back(app); DeviceTestNavigation.back(app); DeviceTestNavigation.back(app)
        app.buttons["finish-run"].tap()
        let finishAlert = app.alerts["Завершить выезд?"]
        XCTAssertTrue(finishAlert.waitForExistence(timeout: 3))
        XCTAssertGreaterThan(finishAlert.frame.midY, app.frame.height * 0.2)
        XCTAssertLessThan(finishAlert.frame.midY, app.frame.height * 0.8)
        capture("Центральное подтверждение завершения выезда", app)
        finishAlert.buttons["Отмена"].tap()
        XCTAssertTrue(app.buttons["finish-run"].exists)
        XCTAssertFalse(app.buttons["reopen-run"].exists)
        app.buttons["finish-run"].tap(); finishAlert.buttons["Завершить выезд"].tap()
        XCTAssertTrue(app.staticTexts["run-error"].waitForExistence(timeout: 3), "An unfinished started report must block run completion")
        XCTAssertFalse(app.buttons["reopen-run"].exists)
        visits.element(boundBy: 0).tap()
        app.buttons["toggle-visit-skip"].tap()
        XCTAssertTrue(app.staticTexts["Пропущено"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["finish-run"].tap()
        app.buttons["Завершить выезд"].tap()
        XCTAssertTrue(app.buttons["reopen-run"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["add-run-cafes"].exists)
        app.buttons["reopen-run"].tap()
        app.buttons["add-run-cafes"].tap()
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons[firstID].exists); XCTAssertFalse(app.buttons[secondID].exists)
        choices.firstMatch.tap(); done.tap()
        XCTAssertTrue(app.staticTexts["run-point-count"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["run-point-count"].label, "Точек: 3")
        app.terminate(); app.launch()
        let runs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "run-row-"))
        XCTAssertTrue(runs.firstMatch.waitForExistence(timeout: 5)); XCTAssertEqual(runs.count, 1)
        runs.firstMatch.tap()
        XCTAssertEqual(app.staticTexts["run-point-count"].label, "Точек: 3")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "Пропущено")).count, 2)
        XCTAssertTrue(app.buttons["reorder-run"].waitForExistence(timeout: 3))
        app.buttons["reorder-run"].tap()
        let ordering = XCTAttachment(screenshot: app.screenshot())
        ordering.name = "Изменение порядка точек"; ordering.lifetime = .keepAlways; add(ordering)
        app.buttons["reorder-run"].tap()
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Выезд после повторного открытия"; shot.lifetime = .keepAlways; add(shot)
    }
    @MainActor func testSearchClearsAndNextResultStaysAboveKeyboard() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch(); XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10)); app.buttons["add-run"].tap()
        let search = app.textFields["run-cafe-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("1-я Брестская")
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "pick-cafe-", "Брестская")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5)); XCTAssertTrue(first.isHittable)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertLessThan(first.frame.maxY, app.keyboards.firstMatch.frame.minY, "The whole first result must fit above the keyboard")
        let firstID = first.identifier
        capture("Первое совпадение над клавиатурой", app)
        first.tap()
        XCTAssertTrue((search.value as? String ?? "").isEmpty || search.value as? String == search.placeholderValue)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertFalse(app.buttons[firstID].exists, "Already selected points must not be offered for another addition")
        // Do not tap the field again: the next address must be ready to type.
        search.typeText("Стремянный")
        let second = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "pick-cafe-", "Стремянный")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertLessThan(second.frame.maxY, app.keyboards.firstMatch.frame.minY)
        let secondID = second.identifier
        second.tap()
        XCTAssertTrue((search.value as? String ?? "").isEmpty || search.value as? String == search.placeholderValue)
        app.buttons["Скрыть клавиатуру"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        app.descendants(matching: .any).matching(identifier: "selected-cafes").firstMatch.tap()
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "remove-selected-cafe-")).count, 2)
        app.buttons["reorder-selected-cafes"].tap()
        let firstCell = app.cells.containing(.staticText, identifier: "selected-cafe-" + firstID.replacingOccurrences(of: "pick-cafe-", with: "")).firstMatch
        let secondCell = app.cells.containing(.staticText, identifier: "selected-cafe-" + secondID.replacingOccurrences(of: "pick-cafe-", with: "")).firstMatch
        XCTAssertTrue(firstCell.exists); XCTAssertTrue(secondCell.exists)
        capture("Выбранные точки — изменение порядка", app)
        firstCell.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).press(forDuration: 0.5,
            thenDragTo: secondCell.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.9)))
        app.buttons["save-run-selection"].tap()
        XCTAssertTrue(app.staticTexts["run-point-count"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["run-point-count"].label, "Точек: 2")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "visit-row-")).firstMatch.label.contains("Стремянный"), "The selected order must be saved")
        XCUIDevice.shared.press(.home)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            if home.icons["Inspect Local"].exists && home.icons["Inspect Local"].isHittable { break }
            home.swipeLeft()
        }
        capture("Иконка Inspect на домашнем экране", home)
        app.activate()
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
