import XCTest

final class TemplateUITests: XCTestCase {
    @MainActor func testAppliedCustomTextQuestionIsUsedByNewVisitAndAnswerSurvivesRestart() throws {
        let app = launch(); openTemplate(app)
        tap("add-template-question", app)
        enter("template-question-title", "Control question", app)
        app.buttons["template-question-kind"].tap(); app.buttons["Свободный текст"].firstMatch.tap()
        enter("template-prefix", "Control: ", app); hideKeyboard(app)
        app.buttons["save-template-question"].tap()
        tap("apply-template", app)
        XCTAssertTrue(app.staticTexts["template-saved"].waitForExistence(timeout: 5))
        app.buttons["close-template"].tap(); app.tabBars.buttons["Проверки"].tap()
        createRun(app); openReport(app)
        let question = customQuestion(app); reveal(question, app); question.tap()
        let answer = app.textFields.matching(NSPredicate(format: "identifier BEGINSWITH %@", "text-answer-")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 5)); answer.tap(); answer.typeText("Native answer")
        XCTAssertEqual(answer.value as? String, "Native answer")
        capture("Новый вопрос в новом посещении", app)
        app.terminate(); app.launch()
        let run = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "run-row-")).firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 5)); run.tap(); openReport(app)
        let restored = customQuestion(app); reveal(restored, app); restored.tap()
        XCTAssertEqual(app.textFields.matching(NSPredicate(format: "identifier BEGINSWITH %@", "text-answer-")).firstMatch.value as? String, "Native answer")
    }
    @MainActor func testSharedOptionDraftCancellationAndExplicitApplyPersist() throws {
        let app = launch(); openTemplate(app)
        editFirstSharedOption("Discarded product", app)
        app.buttons["close-template"].tap()
        let discard = app.alerts.buttons["Не сохранять"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 3)); discard.tap()
        openTemplate(app); tap("template-shared-offers", app)
        XCTAssertFalse(app.staticTexts["Discarded product"].exists)
        app.buttons["template-options-back"].tap()
        editFirstSharedOption("Applied product", app)
        tap("apply-template", app)
        XCTAssertTrue(app.staticTexts["template-saved"].waitForExistence(timeout: 5))
        capture("Конструктор — применённый общий список", app)
        app.buttons["close-template"].tap(); app.terminate(); app.launch(); openTemplate(app)
        tap("template-shared-offers", app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "template-option-", "Applied product")).firstMatch.waitForExistence(timeout: 5))
        capture("Общие ответы после повторного открытия", app)
    }
    @MainActor func testLargeTypeKeepsEditorAndFinanceActionsReachable() throws {
        let app = launch(large: true); openTemplate(app)
        tap("template-question-employee_mode", app)
        enter("template-question-title", "An accessible staff question with a deliberately long title that must wrap", app)
        hideKeyboard(app); app.buttons["save-template-question"].tap(); tap("apply-template", app)
        XCTAssertTrue(app.staticTexts["template-saved"].waitForExistence(timeout: 5))
        capture("Конструктор — увеличенный текст", app)
        app.buttons["close-template"].tap(); app.tabBars.buttons["Финансы"].tap(); tap("add-finance", app)
        enter("finance-amount", "10.25", app); hideKeyboard(app); tap("save-finance", app)
        XCTAssertTrue(app.navigationBars["Финансы"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["finance-debt"].exists)
        capture("Финансы — увеличенный текст", app)
    }
    @MainActor private func launch(large: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["-ui-test-scope",UUID().uuidString,"-AppleLanguages","(ru)","-AppleLocale","ru_RU"]
        if large { app.launchArguments.append("-ui-test-large-type") }
        app.launch(); XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10)); return app
    }
    @MainActor private func openTemplate(_ app: XCUIApplication) {
        app.tabBars.buttons["Настройки"].tap(); tap("questionnaire-link", app)
        XCTAssertTrue(app.navigationBars["Конструктор вопросов"].waitForExistence(timeout: 5))
    }
    @MainActor private func editFirstSharedOption(_ label: String, _ app: XCUIApplication) {
        tap("template-shared-offers", app)
        let option = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "template-option-")).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5)); option.tap()
        enter("template-option-label", label, app); hideKeyboard(app); app.buttons["save-template-option"].tap()
        app.buttons["template-options-back"].tap()
    }
    @MainActor private func customQuestion(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "question-", "Control question")).firstMatch
    }
    @MainActor private func createRun(_ app: XCUIApplication) {
        app.buttons["add-run"].tap()
        let point = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-")).firstMatch
        XCTAssertTrue(point.waitForExistence(timeout: 5)); point.tap(); app.buttons["save-run-selection"].tap()
    }
    @MainActor private func openReport(_ app: XCUIApplication) {
        let visit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "visit-row-")).firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 5)); visit.tap(); app.buttons["open-visit-report"].tap()
    }
    @MainActor private func enter(_ id: String, _ value: String, _ app: XCUIApplication) {
        hideKeyboard(app)
        let field = app.textFields[id]; reveal(field, app); field.tap()
        if let old = field.value as? String, old != field.placeholderValue { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,count: old.count)) }
        field.typeText(value)
    }
    @MainActor private func tap(_ id: String, _ app: XCUIApplication) { let element = app.buttons[id]; reveal(element, app); element.tap() }
    @MainActor private func reveal(_ element: XCUIElement, _ app: XCUIApplication) {
        func ready() -> Bool {
            let modal = app.buttons["close-template"].exists || app.buttons["save-template-question"].exists || app.buttons["save-template-option"].exists || app.buttons["save-finance"].exists
            let bottom = modal ? app.frame.maxY - 45 : app.tabBars.firstMatch.frame.minY - 5
            let top = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame.maxY : app.frame.minY + 60
            return element.exists && element.isHittable && element.frame.midY > top && element.frame.midY < bottom
        }
        _ = element.waitForExistence(timeout: 2)
        for up in [true,false] {
            for _ in 0..<9 {
                if ready() { return }
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.025,dy: up ? 0.75 : 0.3)).press(forDuration: 0.05,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025,dy: up ? 0.3 : 0.75)))
            }
        }
        capture("Недоступный элемент конструктора",app); XCTFail(element.debugDescription)
    }
    @MainActor private func hideKeyboard(_ app: XCUIApplication) {
        if app.keyboards.firstMatch.exists {
            XCTAssertTrue(app.buttons["Скрыть клавиатуру"].waitForExistence(timeout: 3))
            app.buttons["Скрыть клавиатуру"].tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        }
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
    }
}
