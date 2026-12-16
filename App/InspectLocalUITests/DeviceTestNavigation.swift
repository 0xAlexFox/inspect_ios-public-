import XCTest

@MainActor enum DeviceTestNavigation {
    static func back(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.navigationBars.firstMatch.identifier
        let previous = app.navigationBars[title]
        dismissNotification()
        previous.buttons.element(boundBy: 0).tap()
        if !previous.waitForNonExistence(timeout: 3) {
            // A notification can arrive between the check and the tap. Retry only
            // after dismissing an observed banner, rather than popping twice.
            if dismissNotification(), previous.exists { previous.buttons.element(boundBy: 0).tap() }
            XCTAssertTrue(previous.waitForNonExistence(timeout: 5), "Back did not leave " + title, file: file, line: line)
        }
    }
    @discardableResult private static func dismissNotification() -> Bool {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = springboard.descendants(matching: .any).matching(identifier: "NotificationShortLookView").firstMatch
        guard banner.exists else { return false }
        banner.swipeUp()
        _ = banner.waitForNonExistence(timeout: 3)
        return true
    }
}

@MainActor enum DeviceFilePickerUI {
    static func root(_ app: XCUIApplication) -> XCUIElement {
        app.otherElements.matching(NSPredicate(format: "identifier == %@ OR identifier BEGINSWITH %@", "Browse View (Picker)", "DOC.browsingRoot")).firstMatch
    }
}
