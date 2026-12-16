import XCTest

final class ReportUITests: XCTestCase {
    @MainActor func testTimeSelectionAndCancelPersistAfterRestart() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10)); app.buttons["add-run"].tap()
        let cafe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-")).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5)); cafe.tap(); app.buttons["save-run-selection"].tap()
        openFirstVisitReport(app); tap("question-inspection_time", app: app)
        XCTAssertTrue(app.pickerWheels.element(boundBy: 1).waitForExistence(timeout: 5))
        app.pickerWheels.element(boundBy: 0).adjust(toPickerWheelValue: "12")
        app.pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: "30")
        capture("Время по Москве — выбранное значение", app: app)
        app.buttons["confirm-report-time"].tap()
        XCTAssertTrue(app.staticTexts["12:30"].waitForExistence(timeout: 3))
        tap("question-inspection_time", app: app)
        XCTAssertTrue(app.pickerWheels.element(boundBy: 0).waitForExistence(timeout: 3))
        app.pickerWheels.element(boundBy: 0).adjust(toPickerWheelValue: "13")
        app.buttons["Отменить"].tap()
        XCTAssertTrue(app.staticTexts["12:30"].exists)
        app.terminate(); app.launch()
        let run = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "run-row-")).firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 5)); run.tap(); openFirstVisitReport(app)
        tap("question-inspection_time", app: app)
        XCTAssertTrue(app.pickerWheels.element(boundBy: 0).waitForExistence(timeout: 3))
        XCTAssertTrue((app.pickerWheels.element(boundBy: 0).value as? String ?? "").contains("12"))
        XCTAssertTrue((app.pickerWheels.element(boundBy: 1).value as? String ?? "").contains("30"))
        app.buttons["Отменить"].tap()
    }

    @MainActor func testEmployeeEditorPreservesNameAndGenderWhenSwitchingModes() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10)); app.buttons["add-run"].tap()
        let cafe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-")).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5)); cafe.tap(); app.buttons["save-run-selection"].tap()
        openFirstVisitReport(app)
        tap("question-employee_mode", app: app)
        app.buttons["answer-employee_mode-one"].tap()
        app.buttons["employee-line-description"].tap(); app.buttons["Указать имя"].tap()
        let name = app.textFields["employee-line-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3)); XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3)); name.typeText("Control Name")
        hideKeyboard(app); expandGender("line", app: app); tap("employee-line-gender-female", app: app)
        tap("answer-employee_mode-two", app: app)
        tap("employee-checkout-description", app: app)
        app.buttons["Парень без бейджа"].tap()
        tap("answer-employee_mode-one", app: app)
        XCTAssertEqual(name.value as? String, "Control Name")
        app.terminate(); app.launch()
        let run = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "run-row-")).firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 5)); run.tap(); openFirstVisitReport(app)
        tap("question-employee_mode", app: app)
        XCTAssertEqual(name.value as? String, "Control Name")
        expandGender("line", app: app)
        XCTAssertTrue(app.buttons["employee-line-gender-female"].isSelected)
        tap("answer-employee_mode-two", app: app)
        XCTAssertTrue(app.buttons["employee-checkout-description"].label.contains("Парень без бейджа"))
        capture("Два сотрудника после повторного открытия", app: app)
    }

    @MainActor func testVisibleQuestionsPreparationAndManualTextSurviveProcessRestart() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10))
        app.buttons["add-run"].tap()
        let cafe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-")).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5)); cafe.tap()
        app.buttons["save-run-selection"].tap()
        capture("portfolio-ios-01-run", app: app)
        openFirstVisitReport(app)
        XCTAssertTrue(app.buttons["prepare-report"].waitForExistence(timeout: 5))
        app.buttons["prepare-report"].tap()
        XCTAssertTrue(app.buttons["missing-employee_mode"].waitForExistence(timeout: 3))
        app.buttons["missing-employee_mode"].tap()
        app.buttons["answer-employee_mode-one"].tap()
        app.buttons["employee-line-description"].tap()
        app.buttons["Указать имя"].tap()
        let name = app.textFields["employee-line-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3)); XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3)); name.typeText("Control Name")
        hideKeyboard(app)
        expandGender("line", app: app)
        tap("employee-line-gender-female", app: app)
        capture("portfolio-ios-02-question", app: app)
        back(app)
        answer("line_greeting", option: "yes", app: app)
        answer("line_offers", option: "none", app: app)
        answer("checkout_offers", option: "none", app: app)
        tap("missing-app_asked", app: app)
        tap("answer-app_asked-yes", app: app)
        XCTAssertTrue(app.buttons["answer-app_download_offer-download"].waitForExistence(timeout: 3))
        back(app)
        XCTAssertTrue(app.buttons["missing-app_asked"].exists, "Missing nested answer must remain reachable through its parent")
        XCTAssertFalse(app.buttons["missing-app_download_offer"].exists)
        tap("missing-app_asked", app: app)
        tap("answer-app_download_offer-download", app: app)
        tap("answer-app_asked-no", app: app)
        XCTAssertFalse(app.buttons["answer-app_download_offer-download"].exists)
        tap("answer-app_asked-yes", app: app)
        XCTAssertTrue(app.buttons["answer-app_download_offer-download"].isSelected, "Hiding the nested question must preserve its answer")
        back(app)
        XCTAssertFalse(app.buttons["question-app_download_offer"].exists)
        XCTAssertFalse(app.buttons["missing-app_download_offer"].exists)
        answer("discount_mentioned", option: "no", app: app)
        tap("question-discount_mentioned", app: app)
        XCTAssertFalse(app.buttons["Следующий пропуск"].exists)
        XCTAssertFalse(app.buttons["Вернуться к вопросам"].exists)
        XCTAssertFalse(app.staticTexts["Изменения сохранены"].exists)
        back(app)
        tap("missing-inspection_time", app: app)
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 3))
        app.buttons["Отменить"].tap()
        XCTAssertTrue(app.navigationBars["Отчёт"].waitForExistence(timeout: 3))
        tap("missing-inspection_time", app: app)
        capture("Выбор времени по Москве", app: app)
        app.buttons["confirm-report-time"].tap()
        app.buttons["prepare-report"].tap()
        let text = app.textViews["report-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Вернуться к вопросам"].exists)
        XCTAssertTrue((text.value as? String)?.contains("приложение спросила") == true)
        capture("portfolio-ios-03-preview", app: app)
        text.tap(); text.typeText("CUSTOM")
        let manual = try XCTUnwrap(text.value as? String)
        XCTAssertTrue(manual.contains("CUSTOM"))
        // Kill while editing: saving must not depend on leaving the field or the screen.
        app.terminate(); app.launch()
        let run = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "run-row-")).firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 5)); run.tap()
        openFirstVisitReport(app)
        app.buttons["prepare-report"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, manual)
        tap("regenerate-report", app: app)
        XCTAssertTrue(app.buttons["confirm-report-regeneration"].waitForExistence(timeout: 3))
        if app.buttons["cancel-report-regeneration"].exists { app.buttons["cancel-report-regeneration"].tap() }
        else { app.otherElements["PopoverDismissRegion"].tap() }
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
            object: app.buttons["confirm-report-regeneration"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 3), .completed)
        for _ in 0..<6 {
            if text.exists && text.isHittable { break }
            swipe(up: false, app: app)
        }
        XCTAssertTrue(text.waitForExistence(timeout: 3))
        XCTAssertEqual(text.value as? String, manual)
        back(app)
        tap("question-app_asked", app: app)
        tap("answer-app_asked-no", app: app)
        back(app)
        app.buttons["prepare-report"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, manual, "Changing answers must not overwrite the manual version")
        capture("Проверка ручной версии после изменения ответа", app: app)
        tap("Ручная версия проверена", app: app)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Предпросмотр с ручной редакцией"; shot.lifetime = .keepAlways; add(shot)
        back(app)
        XCTAssertFalse(app.buttons["question-app_download_offer"].exists)
        let overview = XCTAttachment(screenshot: app.screenshot())
        overview.name = "Заполненный отчёт"; overview.lifetime = .keepAlways; add(overview)
    }

    @MainActor func testCompletionArchiveAndShareCancellation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10)); app.buttons["add-run"].tap()
        let cafe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-")).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5)); cafe.tap(); cafe.tap(); app.buttons["save-run-selection"].tap()
        openFirstVisitReport(app)
        app.buttons["prepare-report"].tap()
        tap("missing-employee_mode", app: app)
        app.buttons["answer-employee_mode-one"].tap()
        app.buttons["employee-line-description"].tap(); app.buttons["Девушка — бейдж не удалось прочитать"].tap()
        back(app)
        answer("line_greeting", option: "yes", app: app)
        answer("line_offers", option: "none", app: app)
        answer("checkout_offers", option: "none", app: app)
        answer("app_asked", option: "no", app: app)
        answer("discount_mentioned", option: "no", app: app)
        tap("missing-inspection_time", app: app)
        app.buttons["confirm-report-time"].tap()
        app.buttons["prepare-report"].tap()
        let editor = app.textViews["report-text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5)); editor.tap(); editor.typeText(" FINAL")
        hideKeyboard(app)
        let text = try XCTUnwrap(editor.value as? String)
        tap("share-report", app: app)
        // Dismiss the system sheet without selecting a destination or transmitting anything.
        let close = app.buttons["Close"]
        let closeRU = app.buttons["Закрыть"]
        if close.waitForExistence(timeout: 3) { close.tap() }
        else if closeRU.exists { closeRU.tap() }
        else { app.swipeDown() }
        XCTAssertTrue(editor.waitForExistence(timeout: 5)); XCTAssertEqual(editor.value as? String, text)
        tap("message-report", app: app)
        XCTAssertTrue(app.staticTexts["transfer-notice"].exists, "Missing recipient is handled without opening or sending a message")
        tap("voice-memos-help", app: app)
        XCTAssertTrue(app.alerts["Диктофон"].waitForExistence(timeout: 3)); app.alerts.buttons["Понятно"].tap()
        capture("Передача и завершение", app: app)
        tap("complete-report", app: app)
        app.alerts.buttons["Отмена"].tap()
        XCTAssertTrue(app.navigationBars["Предпросмотр"].waitForExistence(timeout: 3))
        // Form recycles the editor while scrolling down to the completion button.
        for _ in 0..<6 {
            if editor.exists && editor.isHittable { break }
            swipe(up: false, app: app)
        }
        XCTAssertTrue(editor.waitForExistence(timeout: 3)); XCTAssertEqual(editor.value as? String, text)
        tap("complete-report", app: app)
        app.alerts.buttons.matching(identifier: "confirm-complete-report").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["run-point-count"].waitForExistence(timeout: 5), "Successful completion must return directly to the run")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "visit-row-")).firstMatch.label.contains("Завершено"))
        let nextVisit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "visit-row-")).element(boundBy: 1)
        XCTAssertTrue(nextVisit.exists)
        nextVisit.tap()
        XCTAssertTrue(app.buttons["open-visit-report"].waitForExistence(timeout: 3), "The next point must be available immediately")
        back(app)
        XCTAssertFalse(editor.exists)
        XCTAssertFalse(app.buttons["complete-report"].exists)
        for _ in 0..<3 { swipe(up: false, app: app) }
        capture("Завершённый отчёт", app: app)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["open-report-archive"].waitForExistence(timeout: 5)); app.buttons["open-report-archive"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "archive-report-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("NO_MATCH")
        XCTAssertTrue(app.staticTexts["Отчёты не найдены"].waitForExistence(timeout: 5))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        XCTAssertTrue(row.waitForExistence(timeout: 5)); search.typeText("\n")
        capture("Архив отчётов", app: app); row.tap()
        XCTAssertEqual(app.staticTexts["archived-report-text"].label, text)
        XCTAssertFalse(app.textViews["report-text"].exists)
        tap("voice-memos-help", app: app)
        app.alerts.buttons["Понятно"].tap()
        for _ in 0..<2 { swipe(up: false, app: app) }
        XCTAssertEqual(app.staticTexts["archived-report-text"].label, text)
        capture("Сохранённый текст архива", app: app)
    }

    @MainActor func testOfferEntryFocusSeparateChoicesAndFullQuestionHitArea() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope", UUID().uuidString, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch(); XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10)); app.buttons["add-run"].tap()
        let cafe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-")).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5)); cafe.tap(); app.buttons["save-run-selection"].tap()
        openFirstVisitReport(app, captureVisit: true)
        tap("question-line_greeting", app: app); back(app)
        let greeting = app.buttons["question-line_greeting"]
        greeting.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.35)).tap()
        XCTAssertTrue(app.buttons["answer-line_greeting-yes"].waitForExistence(timeout: 3), "The gap before the arrow must respond")
        back(app)
        for id in ["line_offers", "checkout_offers"] {
            tap("question-" + id, app: app)
            let custom = app.textFields["custom-answer-" + id]
            XCTAssertTrue(custom.waitForExistence(timeout: 3))
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
            custom.typeText("свой вариант") // No tap in the field: focus must already be ready.
            assertInput(custom, equals: "свой вариант", app: app)
            XCTAssertTrue(app.buttons["answer-" + id + "-other"].isSelected)
            XCTAssertFalse(app.buttons["answer-" + id + "-tea"].exists)
            XCTAssertFalse(app.staticTexts["Нет полного ответа"].exists)
            let offers = app.buttons["open-offer-choices-" + id]
            XCTAssertTrue(offers.isHittable)
            XCTAssertLessThanOrEqual(offers.frame.maxY, app.keyboards.firstMatch.frame.minY)
            capture("Предложения над клавиатурой " + id, app: app)
            offers.tap()
            XCTAssertTrue(app.buttons["answer-" + id + "-tea"].waitForExistence(timeout: 3))
            app.buttons["answer-" + id + "-tea"].tap(); app.buttons["answer-" + id + "-coffee"].tap()
            capture("Готовые предложения " + id, app: app)
            back(app)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
            custom.typeText(" ещё")
            assertInput(custom, equals: "свой вариант ещё", app: app)
            hideKeyboard(app)
            tap("answer-" + id + "-none", app: app)
            XCTAssertFalse(app.buttons["answer-" + id + "-other"].isSelected)
            XCTAssertTrue(offers.isHittable)
            offers.tap()
            XCTAssertFalse(app.buttons["answer-" + id + "-tea"].isSelected)
            XCTAssertFalse(app.buttons["answer-" + id + "-coffee"].isSelected)
            back(app); hideKeyboard(app)
            XCTAssertEqual(custom.value as? String, "свой вариант ещё", "Existing None semantics retain custom draft only")
            back(app)
        }
    }

    @MainActor private func assertInput(_ field: XCUIElement, equals text: String, app: XCUIApplication) {
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: field)
        let result = XCTWaiter.wait(for: [settled], timeout: 5)
        if result != .completed {
            capture("Ввод не достиг ожидаемого значения", app: app)
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Диагностика ввода"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        }
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(field.value as? String, text)
    }
    @MainActor private func expandGender(_ key: String, app: XCUIApplication) {
        let disclosure = app.descendants(matching: .any).matching(identifier: "employee-" + key + "-gender-disclosure").firstMatch
        XCTAssertTrue(disclosure.waitForExistence(timeout: 3)); disclosure.tap()
    }
    @MainActor private func openFirstVisitReport(_ app: XCUIApplication, captureVisit: Bool = false) {
        let visit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "visit-row-")).firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 5)); visit.tap()
        XCTAssertTrue(app.buttons["open-visit-report"].waitForExistence(timeout: 3))
        let report = app.buttons["open-visit-report"]
        XCTAssertTrue(report.label.contains("Заполнить отчёт"))
        if captureVisit { capture("Карточка точки — Заполнить отчёт", app: app) }
        report.tap()
    }
    @MainActor private func answer(_ id: String, option: String, app: XCUIApplication) {
        tap("missing-" + id, app: app)
        tap("answer-" + id + "-" + option, app: app)
        if id == "line_offers" { capture("Предложения на линии", app: app) }
        back(app)
    }
    @MainActor private func tap(_ id: String, app: XCUIApplication) {
        let button = app.buttons[id]
        // isHittable may be true for a row whose center is behind the floating tab bar.
        func ready() -> Bool {
            button.exists && button.isHittable && button.frame.midY > app.frame.minY + 115
                && button.frame.midY < app.frame.maxY - 125
        }
        _ = button.waitForExistence(timeout: 2)
        for _ in 0..<6 {
            if ready() { break }
            swipe(up: true, app: app)
        }
        if !ready() {
            for _ in 0..<6 {
                if ready() { break }
                swipe(up: false, app: app)
            }
        }
        XCTAssertTrue(ready(), id); button.tap()
    }
    @MainActor private func back(_ app: XCUIApplication) { DeviceTestNavigation.back(app) }
    @MainActor private func capture(_ name: String, app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    @MainActor private func swipe(up: Bool, app: XCUIApplication) {
        // Scroll the form at its margin, without scrolling the nested text editor.
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: up ? 0.75 : 0.3))
        let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: up ? 0.3 : 0.75))
        a.press(forDuration: 0.05, thenDragTo: b)
    }
    @MainActor private func hideKeyboard(_ app: XCUIApplication) {
        if app.buttons["Скрыть клавиатуру"].exists { app.buttons["Скрыть клавиатуру"].tap() }
    }
}
