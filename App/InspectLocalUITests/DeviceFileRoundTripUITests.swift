import XCTest

final class DeviceFileRoundTripUITests: XCTestCase {
    @MainActor func testLocalFilesBackupCanBeReadAndRestoredAfterChangingPreferences() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Run this native Files acceptance case on the connected iPhone")
        #else
        continueAfterFailure = false
        let app = XCUIApplication(), folder = "InspectLocal-IPH-" + UUID().uuidString.prefix(8)
        app.launchArguments = ["-ui-test-scope",UUID().uuidString,"-AppleLanguages","(ru)","-AppleLocale","ru_RU"]
        app.launch(); XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Настройки"].tap(); app.buttons["storage-link"].tap()
        tapBody("export-backup", app)
        XCTAssertTrue(app.buttons["save-prepared-export"].waitForExistence(timeout: 15)); app.buttons["save-prepared-export"].tap()
        XCTAssertTrue(DeviceFilePickerUI.root(app).waitForExistence(timeout: 10))
        openLocalLocation(app)
        let more = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@", "OverflowBarButtonItem", ["Еще","Ещё","More"])).allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(more).tap()
        let newFolder = app.buttons.matching(NSPredicate(format: "label IN %@", ["Новая папка","New Folder"])).firstMatch
        XCTAssertTrue(newFolder.waitForExistence(timeout: 5)); newFolder.tap()
        let name = app.descendants(matching: .any).matching(identifier: "DOC.inlineRenameField").firstMatch
        let nameExists = name.waitForExistence(timeout: 5)
        if !nameExists { debugState("Создание папки — поле имени", app) }
        XCTAssertTrue(nameExists); name.tap()
        if let old = name.value as? String, old != name.placeholderValue {
            name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        name.typeText(String(folder))
        XCTAssertEqual(name.value as? String, String(folder))
        let create = app.buttons.matching(NSPredicate(format: "label IN %@", ["Создать","Create","Готово","Done"]))
            .allElementsBoundByIndex.first { $0.isHittable }
        if let create { create.tap() } else { name.typeText("\n") }
        debugState("Локальная папка после создания", app)
        let folderTitle = app.navigationBars.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", folder, folder + ",")).firstMatch
        if !folderTitle.waitForExistence(timeout: 3) {
            let row = app.cells.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", folder, folder + ",")).allElementsBoundByIndex.first { $0.isHittable }
            try XCTUnwrap(row).tap()
        }
        capture("Экспорт в отдельную папку На моём iPhone", app)
        let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["Сохранить","Save"]))
            .allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(save).tap()
        XCTAssertTrue(app.staticTexts["storage-notice"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["storage-notice"].label.contains("сохранён"))
        print("PHYSICAL_BACKUP_FOLDER=На моём iPhone/" + folder)
        if app.buttons["Скрыть"].exists { app.buttons["Скрыть"].tap() }
        DeviceTestNavigation.back(app)
        app.buttons["recipient-link"].tap()
        let recipient = app.textFields["recipient-field"]
        XCTAssertTrue(recipient.waitForExistence(timeout: 5)); recipient.tap(); recipient.typeText("70000000111")
        XCTAssertEqual(recipient.value as? String, "70000000111")
        DeviceTestNavigation.back(app); app.buttons["storage-link"].tap(); tapBody("import-backup", app)
        XCTAssertTrue(DeviceFilePickerUI.root(app).waitForExistence(timeout: 10))
        openLocalLocation(app)
        let folderRows = app.cells.matching(NSPredicate(format: "label CONTAINS %@", folder))
        let openedFolder = app.navigationBars.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", folder, folder + ",")).firstMatch
        for _ in 0..<8 {
            if let row = folderRows.allElementsBoundByIndex.first(where: { $0.isHittable }) {
                row.tap()
                if openedFolder.waitForExistence(timeout: 3) { break }
            } else { DeviceFilePickerUI.root(app).swipeUp() }
        }
        XCTAssertTrue(openedFolder.waitForExistence(timeout: 5), "Confirm navigation before choosing a file")
        debugState("Импорт — содержимое контрольной папки", app)
        let backups = app.cells.matching(NSPredicate(format: "label CONTAINS %@", "Inspect-"))
        XCTAssertTrue(backups.firstMatch.waitForExistence(timeout: 10))
        let backup = backups.allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(backup, "Only our newly created local folder is searched").tap()
        let confirm = app.buttons["confirm-restore"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 30))
        debugState("Файлы — предпросмотр копии", app)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "restore-cafe-count").firstMatch.value as? String, "83")
        capture("Файлы — проверенная локальная копия", app)
        confirm.tap()
        XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 30))
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["add-run"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Настройки"].tap(); app.buttons["recipient-link"].tap()
        XCTAssertTrue(recipient.waitForExistence(timeout: 5))
        XCTAssertTrue((recipient.value as? String ?? "").isEmpty || recipient.value as? String == recipient.placeholderValue,
                      "Restoring the earlier backup must replace the later recipient")
        capture("Восстановленная настройка после перезапуска", app)
        #endif
    }
    @MainActor private func openLocalLocation(_ app: XCUIApplication) {
        for _ in 0..<6 {
            let local = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES[c] %@ OR label BEGINSWITH[c] %@", "На\\s+(?:мо[её]м\\s+)?iPhone.*", "On My iPhone"))
                .allElementsBoundByIndex.first { $0.isHittable }
            if let local { local.tap(); return }
            let browse = app.tabBars["DOC.browsingModeTabBar"].buttons["Обзор"]
            if browse.exists && browse.isHittable && !browse.isSelected { browse.tap(); continue }
            let back = app.navigationBars.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.first { $0.isHittable }
            if let back { back.tap() } else { break }
        }
        capture("Не найдено локальное место сохранения", app)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = "Файлы — выбор места"; tree.lifetime = .keepAlways; add(tree)
        XCTFail("Select On My iPhone; do not save test data to another provider automatically")
    }
    @MainActor private func tapBody(_ id: String, _ app: XCUIApplication) {
        let button = app.buttons[id]
        for _ in 0..<6 {
            if button.exists && button.isHittable && button.frame.midY < app.frame.maxY - 90 { button.tap(); return }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.025,dy: 0.7)).press(forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025,dy: 0.25)))
        }
        capture("Недоступно действие " + id, app); XCTFail(id)
    }
    @MainActor private func debugState(_ name: String, _ app: XCUIApplication) {
        capture(name, app)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = name; tree.lifetime = .keepAlways; add(tree)
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
