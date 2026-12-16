import XCTest
import SwiftData
@testable import InspectLocal

@MainActor final class LocalStoreTests: XCTestCase {
    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func open(_ root: URL) throws -> LocalStore {
        try LocalStore(directory: root.appendingPathComponent("Data"),
                       cacheDirectory: root.appendingPathComponent("Cache"))
    }

    private func form(count: Int = 12) -> QuestionnaireSnapshot {
        QuestionnaireSnapshot(questions: (0..<count).map {
            QuestionDefinition(id: "q-\($0)", title: "Вопрос \($0)", kind: "text")
        })
    }

    func testDiskReopenPreservesMoreThanEightQuestionsAndManualDraft() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let formID = UUID(), visitID = UUID()
        let answers: [String: AnswerValue] = [
            "q-0": .text("Сохранённый ответ"),
            "q-1": .fields(["name": .text("Анна"), "gender": .text("female")]),
            "q-11": .time(minutes: 721)
        ]
        do {
            let store = try open(root)
            try store.savePreferences(PreferencesValue(theme: .dark, recipient: "70001234567"))
            try store.saveQuestionnaire(id: formID, title: "Контрольный опросник", snapshot: form())
            try store.createVisit(id: visitID, runID: UUID(), cafeID: UUID(), cafeName: "Тестовая точка",
                                  address: "Тестовый адрес", questionnaireID: formID)
            try store.saveVisitContent(id: visitID, answers: answers,
                                       generatedText: "Автоматический текст", manualText: "Ручная редакция")
        }
        let reopened = try open(root)
        XCTAssertEqual(try reopened.preferences(), PreferencesValue(theme: .dark, recipient: "70001234567"))
        let content = try reopened.visitContent(id: visitID)
        XCTAssertEqual(content.questionnaire.questions.count, 12)
        XCTAssertEqual(content.answers, answers)
        XCTAssertEqual(content.generatedText, "Автоматический текст")
        XCTAssertEqual(content.manualText, "Ручная редакция")
        XCTAssertEqual(try ModelContext(reopened.container).fetchCount(FetchDescriptor<StorageV1.Preferences>()), 1)
        XCTAssertNil(reopened.container.configurations.first?.cloudKitContainerIdentifier)
        XCTAssertEqual(reopened.container.configurations.first?.isStoredInMemoryOnly, false)
    }

    func testQuestionEditsAndSharedChoicesDoNotChangeExistingVisit() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), formID = UUID(), first = UUID(), second = UUID()
        var snapshot = QuestionnaireSnapshot(questions: [
            QuestionDefinition(id: "line", title: "На линии?", kind: "multiple", sharedChoicesID: "offers"),
            QuestionDefinition(id: "checkout", title: "На кассе?", kind: "multiple", sharedChoicesID: "offers")
        ], sharedChoices: [SharedChoices(id: "offers", options: [AnswerOption(id: "tea", label: "чай")])])
        try store.saveQuestionnaire(id: formID, title: "Начальный", snapshot: snapshot)
        try store.createVisit(id: first, runID: UUID(), cafeID: UUID(), cafeName: "A", address: "A", questionnaireID: formID)
        snapshot.questions[0].title = "Новая формулировка"
        snapshot.sharedChoices[0].options.append(AnswerOption(id: "coffee", label: "кофе"))
        try store.saveQuestionnaire(id: formID, title: "Изменённый", snapshot: snapshot)
        try store.createVisit(id: second, runID: UUID(), cafeID: UUID(), cafeName: "B", address: "B", questionnaireID: formID)
        let old = try store.visitContent(id: first).questionnaire
        let new = try store.visitContent(id: second).questionnaire
        XCTAssertEqual(old.questions[0].title, "На линии?")
        XCTAssertEqual(old.options(for: old.questions[0]).count, 1)
        XCTAssertEqual(new.options(for: new.questions[0]).count, 2)
        XCTAssertEqual(new.options(for: new.questions[0]), new.options(for: new.questions[1]))
    }

    func testInvalidSnapshotIsRejectedWithoutReplacingSavedForm() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), id = UUID(), valid = form()
        try store.saveQuestionnaire(id: id, title: "Исходный", snapshot: valid)
        var invalid = valid
        invalid.questions[1].id = invalid.questions[0].id
        XCTAssertThrowsError(try store.saveQuestionnaire(id: id, title: "Дубликат", snapshot: invalid))
        XCTAssertEqual(try store.questionnaire(id: id), valid)
        invalid = valid
        invalid.questions[0].sharedChoicesID = "missing"
        XCTAssertThrowsError(try invalid.validate())
        invalid = valid
        invalid.questions[0].visibleWhen = VisibilityCondition(questionID: "missing", optionID: "yes")
        XCTAssertThrowsError(try invalid.validate())
        invalid = valid
        invalid.formatVersion = 99
        XCTAssertThrowsError(try invalid.validate())
    }

    func testCorruptDatabaseIsNotReplacedWithEmptyDatabase() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let dataDirectory = root.appendingPathComponent("Data")
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        let url = dataDirectory.appendingPathComponent("inspect.sqlite")
        let original = Data("This is a deliberately invalid test database".utf8)
        try original.write(to: url)
        XCTAssertThrowsError(try open(root))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testFailedSaveKeepsUserInputAndRetriesWithoutClaimingSuccess() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fault = SaveFault()
        let store = try LocalStore(directory: root.appendingPathComponent("Data"),
                                   cacheDirectory: root.appendingPathComponent("Cache")) { context in
            if fault.enabled { throw CocoaError(.fileWriteOutOfSpace) }
            try context.save()
        }
        let workspace = try AppWorkspace(store: store)
        fault.enabled = true
        workspace.setRecipient("70001234567")
        XCTAssertNotNil(workspace.saveError)
        XCTAssertEqual(workspace.preferences.recipient, "70001234567")
        XCTAssertEqual(try store.preferences().recipient, "")
        fault.enabled = false
        workspace.save()
        XCTAssertNil(workspace.saveError)
        XCTAssertEqual(try open(root).preferences().recipient, "70001234567")
    }

    func testUnknownAnswerAndDuplicateVisitCannotOverwriteSavedSnapshot() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), formID = UUID(), visitID = UUID()
        try store.saveQuestionnaire(id: formID, title: "Тест", snapshot: form())
        try store.createVisit(id: visitID, runID: UUID(), cafeID: UUID(), cafeName: "A", address: "A", questionnaireID: formID)
        let before = try store.visitContent(id: visitID)
        XCTAssertThrowsError(try store.saveVisitContent(id: visitID, answers: ["unknown": .text("x")],
                                                       generatedText: "x", manualText: nil))
        XCTAssertThrowsError(try store.createVisit(id: visitID, runID: UUID(), cafeID: UUID(),
                                                  cafeName: "B", address: "B", questionnaireID: formID))
        XCTAssertEqual(try store.visitContent(id: visitID), before)
    }

    func testBackupExclusionAndSeparateUsageAccounting() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root)
        let values = try store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        try FileManager.default.createDirectory(at: store.cacheDirectory, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 64).write(to: store.cacheDirectory.appendingPathComponent("test-cache"))
        let usage = try store.usage()
        XCTAssertGreaterThan(usage.databaseBytes, 0)
        XCTAssertEqual(usage.cacheBytes, 64)
        XCTAssertEqual(usage.totalBytes, usage.databaseBytes + 64)
    }
}

@MainActor private final class SaveFault {
    var enabled = false
}
