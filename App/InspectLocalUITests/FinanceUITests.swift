import XCTest

final class FinanceUITests: XCTestCase {
    @MainActor func testAddEditCancelAndOpeningBalancesPersistWithAudit() throws {
        let app = launch()
        app.tabBars.buttons["Финансы"].tap(); tap("add-finance", app)
        enter("finance-amount", "1000", app); enter("finance-note", "Advance control", app)
        hideKeyboard(app); tap("save-finance", app)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "finance-row-")).firstMatch
        reveal(row, app); row.tap()
        tap("edit-finance", app)
        enter("finance-amount", "1500", app); enter("finance-reason", "Correction", app)
        hideKeyboard(app); tap("save-finance", app)
        XCTAssertTrue(app.staticTexts["Correction"].waitForExistence(timeout: 5))
        capture("Финансовая запись и история исправлений", app)
        tap("cancel-finance", app); enter("finance-reason", "Cancelled control", app)
        hideKeyboard(app); tap("save-finance", app)
        XCTAssertTrue(app.staticTexts["Отменена — в расчёте не участвует"].waitForExistence(timeout: 5))
        app.terminate(); app.launch(); app.tabBars.buttons["Финансы"].tap()
        XCTAssertTrue(app.staticTexts["Взаимный долг закрыт"].waitForExistence(timeout: 5))
        tap("opening-finance", app)
        enter("finance-opening-p", "200", app); enter("finance-opening-w", "500", app)
        hideKeyboard(app); tap("save-finance", app)
        XCTAssertTrue(app.staticTexts["Работодатель должен работнику"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["finance-debt"].label.filter(\.isNumber), "30000")
        capture("Финансы — остатки и журнал", app)
        app.terminate(); app.launch(); app.tabBars.buttons["Финансы"].tap()
        XCTAssertTrue(app.staticTexts["finance-debt"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["finance-debt"].label.filter(\.isNumber), "30000")
    }
    @MainActor func testExpenseRequiresRunAndCSVPickerCancellationPreservesEntry() throws {
        let app = launch()
        app.buttons["add-run"].tap()
        let cafe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-")).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5)); cafe.tap(); app.buttons["save-run-selection"].tap()
        app.tabBars.buttons["Финансы"].tap(); tap("add-finance", app)
        app.buttons["finance-kind"].tap(); app.buttons["Расход на покупку"].firstMatch.tap()
        enter("finance-amount", "50.25", app); hideKeyboard(app); tap("save-finance", app)
        XCTAssertTrue(app.staticTexts["finance-editor-error"].waitForExistence(timeout: 5))
        let run = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "finance-pick-run-")).firstMatch
        reveal(run, app); run.tap(); tap("save-finance", app)
        XCTAssertTrue(app.navigationBars["Финансы"].waitForExistence(timeout: 5))
        tap("export-finance-csv", app)
        XCTAssertTrue(app.buttons["save-prepared-export"].waitForExistence(timeout: 10)); app.buttons["save-prepared-export"].tap()
        let picker = app.otherElements["Browse View (Picker)"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).press(forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        app.terminate(); app.launch(); app.tabBars.buttons["Финансы"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "finance-row-")).firstMatch
        reveal(row, app); XCTAssertTrue(row.label.contains("Расход на покупку"))
    }
    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["-ui-test-scope",UUID().uuidString,"-AppleLanguages","(ru)","-AppleLocale","ru_RU"]
        app.launch(); XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10)); return app
    }
    @MainActor private func enter(_ id: String, _ value: String, _ app: XCUIApplication) {
        hideKeyboard(app)
        let field = app.textFields[id]; reveal(field, app); field.tap()
        if let old = field.value as? String, old != field.placeholderValue { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        field.typeText(value)
    }
    @MainActor private func tap(_ id: String, _ app: XCUIApplication) { let element = app.buttons[id]; reveal(element, app); element.tap() }
    @MainActor private func reveal(_ element: XCUIElement, _ app: XCUIApplication) {
        func ready() -> Bool { element.exists && element.isHittable && element.frame.midY > app.frame.minY + 115 && element.frame.midY < app.frame.maxY - (app.buttons["save-finance"].exists ? 45 : 125) }
        _ = element.waitForExistence(timeout: 2)
        for up in [true,false] {
            for _ in 0..<7 {
                if ready() { return }
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: up ? 0.75 : 0.3)).press(forDuration: 0.05,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: up ? 0.3 : 0.75)))
            }
        }
        if !ready() { capture("Недоступный элемент", app) }
        XCTAssertTrue(ready(), element.debugDescription)
    }
    @MainActor private func hideKeyboard(_ app: XCUIApplication) {
        if app.keyboards.firstMatch.exists {
            XCTAssertTrue(app.buttons["Скрыть клавиатуру"].waitForExistence(timeout: 3))
            app.buttons["Скрыть клавиатуру"].tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "Keyboard must really close before the next field or Save")
        }
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
