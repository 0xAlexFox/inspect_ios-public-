import XCTest

// Physical integrations are exercised explicitly; all test data uses a private DEBUG scope.
final class DeviceIntegrationUITests: XCTestCase {
    @MainActor func testYandexRoutesWithCoordinatesAndLinkCoordinatesReturnToSavedCard() throws {
        try requirePhone()
        let app = launch()
        let maps = XCUIApplication(bundleIdentifier: "ru.yandex.traffic")
        for query in ["1-я Брестская", "Стремянный"] {
            app.tabBars.buttons["Адреса"].tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap()
            if let old = search.value as? String, old != search.placeholderValue {
                search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
            }
            search.typeText(query)
            let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cafe-row-")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap()
            tap("cafe-route", app)
            XCTAssertTrue(maps.wait(for: .runningForeground, timeout: 15), "The native Maps app must actually open")
            capture("Яндекс Карты — " + query, maps)
            attachHierarchy("Маршрут — " + query, maps)
            app.activate()
            XCTAssertTrue(app.buttons["copy-cafe-address"].waitForExistence(timeout: 5))
            app.navigationBars.buttons["Готово"].tap()
        }
        app.terminate(); app.launch(); app.tabBars.buttons["Адреса"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor func testVoiceMemosReturnAndExactMessageDraftCancellation() throws {
        try requirePhone()
        let app = launch(), recipient = "70001234567"
        app.tabBars.buttons["Настройки"].tap(); app.buttons["recipient-link"].tap()
        let phone = app.textFields["recipient-field"]
        XCTAssertTrue(phone.waitForExistence(timeout: 5)); phone.tap(); phone.typeText(recipient)
        XCTAssertEqual(phone.value as? String, recipient)
        back(app)
        app.tabBars.buttons["Проверки"].tap(); app.buttons["add-run"].tap()
        let cafe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pick-cafe-")).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5)); cafe.tap(); app.buttons["save-run-selection"].tap()
        let visit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "visit-row-")).firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 5)); visit.tap(); app.buttons["open-visit-report"].tap()
        app.buttons["prepare-report"].tap()
        tap("missing-employee_mode", app); app.buttons["answer-employee_mode-one"].tap()
        app.buttons["employee-line-description"].tap(); app.buttons["Девушка — бейдж не удалось прочитать"].tap(); back(app)
        for (question,option) in [("line_greeting","yes"),("line_offers","none"),("checkout_offers","none"),("app_asked","no"),("discount_mentioned","no")] {
            tap("missing-" + question, app); tap("answer-" + question + "-" + option, app); back(app)
        }
        tap("missing-inspection_time", app); app.buttons["confirm-report-time"].tap()
        app.buttons["prepare-report"].tap()
        let text = app.textViews["report-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5)); let saved = try XCTUnwrap(text.value as? String)
        tap("open-voice-memos", app)
        let recorder = XCUIApplication(bundleIdentifier: "com.apple.VoiceMemos")
        let opened = recorder.wait(for: .runningForeground, timeout: 20)
        if !opened {
            let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
            capture("Recorder — результат запуска команды", shortcuts)
            attachHierarchy("Recorder — результат запуска команды", shortcuts)
        }
        XCTAssertTrue(opened, "Recorder must actually open Voice Memos; accepting the URL alone is insufficient")
        capture("Recorder — Диктофон открыт без начала записи", recorder)
        print("PHYSICAL_VOICE_MEMOS=shortcut_Recorder_opened")
        app.activate()
        XCTAssertTrue(text.waitForExistence(timeout: 5)); XCTAssertEqual(text.value as? String, saved)
        tap("message-report", app)
        let body = app.descendants(matching: .any).matching(identifier: "messageBodyField").firstMatch
        let to = app.descendants(matching: .any).matching(identifier: "To:").firstMatch
        let bodyExists = body.waitForExistence(timeout: 10)
        let toExists = to.waitForExistence(timeout: 5)
        if !bodyExists || !toExists { capture("Редактор сообщения — ожидание полей", app); attachHierarchy("Редактор сообщения — ожидание полей", app) }
        XCTAssertTrue(bodyExists); XCTAssertTrue(toExists)
        let cancel = app.navigationBars["CKModalTranscript"].buttons.matching(NSPredicate(format: "label IN %@", ["Отменить","Отмена","Cancel"])).firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: cancel)
        let readiness = XCTWaiter.wait(for: [ready], timeout: 10)
        capture("Системный черновик сообщения без отправки", app)
        attachHierarchy("Системный черновик сообщения", app)
        XCTAssertEqual(readiness, .completed, "System composer must finish presenting and expose a usable Cancel")
        XCTAssertEqual(body.value as? String, saved)
        XCTAssertEqual((to.value as? String ?? "").filter(\.isNumber), recipient)
        cancel.tap() // Send is never tapped.
        if app.alerts.firstMatch.exists {
            let discard = app.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Удалить черновик","Delete Draft"]))
                .allElementsBoundByIndex.first { $0.isHittable }
            try XCTUnwrap(discard, "Only the synthetic message draft may be discarded").tap()
        }
        XCTAssertTrue(app.navigationBars["Предпросмотр"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["transfer-notice"].exists)
        XCTAssertEqual(text.value as? String, saved)
        capture("Отмена сообщения — текст сохранён", app)
        tap("complete-report", app)
        app.alerts.buttons.matching(identifier: "confirm-complete-report").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["run-point-count"].waitForExistence(timeout: 5))
        app.terminate(); app.launch()
        app.buttons["open-report-archive"].tap()
        let archived = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "archive-report-")).firstMatch
        XCTAssertTrue(archived.waitForExistence(timeout: 5)); archived.tap()
        XCTAssertEqual(app.staticTexts["archived-report-text"].label, saved)
        tap("open-voice-memos", app)
        XCTAssertTrue(recorder.wait(for: .runningForeground, timeout: 20))
        capture("Recorder — запуск из архива", recorder)
        app.activate()
        XCTAssertEqual(app.staticTexts["archived-report-text"].label, saved)
        print("PHYSICAL_VOICE_MEMOS=archive_Recorder_opened")
    }

    private func requirePhone() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Physical integrations require the owner's connected iPhone")
        #endif
    }
    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-scope",UUID().uuidString,"-AppleLanguages","(ru)","-AppleLocale","ru_RU"]
        app.launch(); XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10)); return app
    }
    @MainActor private func back(_ app: XCUIApplication) { DeviceTestNavigation.back(app) }
    @MainActor private func tap(_ id: String, _ app: XCUIApplication) {
        let button = app.buttons[id]
        func ready() -> Bool {
            button.exists && button.isHittable && button.frame.midY > app.frame.minY + 115 && button.frame.midY < app.frame.maxY - 125
        }
        _ = button.waitForExistence(timeout: 3)
        for up in [true,false] {
            for _ in 0..<7 {
                if ready() { button.tap(); return }
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.025,dy: up ? 0.75 : 0.3)).press(forDuration: 0.05,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025,dy: up ? 0.3 : 0.75)))
            }
        }
        capture("Недоступная кнопка " + id, app); XCTFail(id)
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    @MainActor private func attachHierarchy(_ name: String, _ app: XCUIApplication) {
        let a = XCTAttachment(string: app.debugDescription); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
