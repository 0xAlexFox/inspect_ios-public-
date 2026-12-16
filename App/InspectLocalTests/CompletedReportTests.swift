import XCTest
import SwiftData
@testable import InspectLocal

@MainActor final class CompletedReportTests: XCTestCase {
    private func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    private func open(_ root: URL, fault: CompletionFault? = nil) throws -> LocalStore {
        try LocalStore(directory: root.appendingPathComponent("Data"), cacheDirectory: root.appendingPathComponent("Cache")) {
            if fault?.enabled == true { throw CocoaError(.fileWriteOutOfSpace) }; try $0.save()
        }
    }
    private func visit(_ store: LocalStore, date: Date = .now, address: String = "Москва, Ёлочная 7") throws -> RunVisitValue {
        var draft = CafeDraft(); draft.name = "Точка"; draft.address = address
        let cafe = try store.saveCafe(draft: draft)
        let run = try store.createRun(date: date, cafeIDs: [cafe.id], questionnaire: .initial())
        return try XCTUnwrap(store.runVisits(runID: run).first)
    }
    private func prepare(_ store: LocalStore, visit: RunVisitValue, manual: String? = nil) throws {
        let content = try ReportFixtures.complete()
        let text = try ReportEngine.generate(content: content, address: visit.cafe.address)
        try store.saveVisitContent(id: visit.id, answers: content.answers, generatedText: text, manualText: manual)
    }

    func testCompletionRequiresValidVisibleAnswersNonblankTextAndReviewedManual() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), visit = try visit(store)
        XCTAssertThrowsError(try store.completeReport(id: visit.id))
        try store.saveVisitContent(id: visit.id, answers: [:], generatedText: "", manualText: "Ручная версия")
        XCTAssertThrowsError(try store.completeReport(id: visit.id), "Manual text cannot bypass mandatory questions")
        try prepare(store, visit: visit, manual: " \n ")
        XCTAssertThrowsError(try store.completeReport(id: visit.id))
        let content = try ReportFixtures.complete()
        try store.saveVisitContent(id: visit.id, answers: content.answers, generatedText: "", manualText: "Ручная версия", manualNeedsReview: true)
        XCTAssertThrowsError(try store.completeReport(id: visit.id))
        try store.saveVisitContent(id: visit.id, answers: content.answers, generatedText: "", manualText: "Ручная версия", manualNeedsReview: false)
        let result = try store.completeReport(id: visit.id)
        XCTAssertEqual(result.text, "Ручная версия")
        XCTAssertEqual(try store.runVisits(runID: visit.runID).first?.state, .completed)
    }

    func testCompletedTextDateAndSnapshotsSurviveDirectoryRunAndQuestionnaireChanges() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), date = Date(timeIntervalSince1970: 1_790_000_000)
        let visit = try visit(store, date: date)
        try prepare(store, visit: visit, manual: "Окончательный текст")
        let content = try store.visitContent(id: visit.id)
        let timestamp = Date(timeIntervalSince1970: 1_795_000_000)
        let completed = try store.completeReport(id: visit.id, now: timestamp)
        try store.finishRun(runID: visit.runID); try store.reopenRun(runID: visit.runID)
        try store.changeRunDate(runID: visit.runID, date: .now)
        var cafe = CafeDraft(visit.cafe); cafe.address = "Новый адрес"
        try store.saveCafe(id: visit.cafe.id, draft: cafe)
        var draft = CafeDraft(); draft.name = "Вторая точка"; draft.address = "Другой адрес"
        let second = try store.saveCafe(draft: draft)
        var questions = try QuestionnaireSnapshot.initial(); questions.questions[0].title = "Новая формулировка"
        try store.addRunCafes(runID: visit.runID, cafeIDs: [second.id], questionnaire: questions)
        XCTAssertThrowsError(try store.saveVisitContent(id: visit.id, answers: [:], generatedText: "Другой текст", manualText: nil))
        XCTAssertThrowsError(try store.completeReport(id: visit.id))
        XCTAssertThrowsError(try store.skipRunVisit(runID: visit.runID, visitID: visit.id, skip: true))
        let reopened = try open(root)
        XCTAssertEqual(try reopened.completedReport(id: visit.id), completed)
        XCTAssertEqual(try reopened.visitContent(id: visit.id), content)
        let reader = try ReportWorkspace(store: reopened, visit: visit)
        XCTAssertTrue(reader.isReadOnly); XCTAssertEqual(reader.displayText, "Окончательный текст")
        XCTAssertEqual(reader.date, WorkDate.day(date)); XCTAssertEqual(reader.completion?.completedAt, timestamp)
        XCTAssertEqual(try reopened.runVisits(runID: visit.runID).first?.cafe, visit.cafe)
        reader.updateManualText("Попытка правки"); XCTAssertEqual(reader.displayText, completed.text)
    }

    func testFailedCompletionRollsBackArchiveAndStateAndKeepsSavedTextForRetry() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let fault = CompletionFault(), store = try open(root, fault: fault), visit = try visit(store)
        try prepare(store, visit: visit)
        let before = try store.visitContent(id: visit.id)
        fault.enabled = true
        XCTAssertThrowsError(try store.completeReport(id: visit.id))
        XCTAssertNil(try store.completedReport(id: visit.id))
        XCTAssertEqual(try store.runVisits(runID: visit.runID).first?.state, .draft)
        XCTAssertEqual(try store.visitContent(id: visit.id), before)
        let model = try ReportWorkspace(store: store, visit: visit)
        model.updateManualText("Несохранённая версия")
        XCTAssertFalse(model.complete()); XCTAssertFalse(model.isReadOnly)
        XCTAssertThrowsError(try store.completeReport(id: visit.id), "Pending in-memory changes must not complete an older saved version")
        fault.enabled = false; model.save(); XCTAssertTrue(model.complete())
        XCTAssertTrue(model.isReadOnly)
        XCTAssertEqual(try open(root).completedReport(id: visit.id)?.text, "Несохранённая версия")
    }

    func testArchiveFiltersFrozenAddressMoscowWorkDayAndBoundedPages() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root)
        let day = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-07T22:30:00Z")) // Nov 8 Moscow
        let first = try visit(store, date: day), second = try visit(store, date: day.addingTimeInterval(-86400), address: "Казань, Лесная")
        for v in [first, second] { try prepare(store, visit: v); try store.completeReport(id: v.id) }
        _ = try visit(store, date: day) // A draft must not appear in the archive.
        XCTAssertEqual(try store.completedReports().count, 2)
        XCTAssertEqual(try store.completedReports(limit: 1).map(\.id), [first.id])
        XCTAssertEqual(try store.completedReports(address: "ЕЛОЧНАЯ").map(\.id), [first.id])
        XCTAssertEqual(try store.completedReports(day: day).map(\.id), [first.id])
        XCTAssertTrue(try store.completedReports(address: "Лесная", day: day).isEmpty)
    }

    func testV3MigrationPreservesDraftSnapshotsSettingsAndCreatesEmptyArchive() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Data")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let runID = UUID(), visitID = UUID(), cafeID = UUID()
        var content = try ReportFixtures.complete(); content.manualText = "До обновления"
        let cafe = CafeValue(id: cafeID, name: "Исходная точка", address: "Исходный адрес", isArchived: false)
        try autoreleasepool {
            let schema = Schema(versionedSchema: StorageV3.self)
            let config = ModelConfiguration("InspectLocal", schema: schema, url: directory.appendingPathComponent("inspect.sqlite"), cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [config]), context = ModelContext(container)
            context.autosaveEnabled = false
            let preferences = StorageV1.Preferences(); preferences.recipient = "+70001234567"; preferences.theme = "dark"
            context.insert(preferences)
            context.insert(StorageV3.InspectionRun(id: runID, date: .now))
            context.insert(StorageV1.Visit(id: visitID, runID: runID, cafeID: cafeID, cafeName: cafe.name, address: cafe.address, contentData: try JSONEncoder().encode(content)))
            context.insert(StorageV3.VisitLocation(visitID: visitID, snapshotData: try JSONEncoder().encode(cafe)))
            try context.save()
        }
        let store = try open(root)
        XCTAssertEqual(try store.visitContent(id: visitID), content)
        XCTAssertEqual(try store.runVisits(runID: runID).first?.cafe, cafe)
        XCTAssertEqual(try store.preferences().recipient, "+70001234567")
        XCTAssertTrue(try store.completedReports().isEmpty)
        XCTAssertEqual(try store.completeReport(id: visitID).text, "До обновления")
    }

    func testMessageDraftUsesExactTextAndValidatesRecipientWithoutSending() throws {
        let draft = try ReportMessageDraft(recipient: " +7 (000) 123-45-67 ", text: "Точная ручная версия\nстрока 2")
        XCTAssertEqual(draft.recipient, "+70001234567"); XCTAssertEqual(draft.text, "Точная ручная версия\nстрока 2")
        for number in ["", "номер", "++70001234567", "123+456", "70001234567&body=other", "1234567890123456"] {
            XCTAssertThrowsError(try ReportMessageDraft(recipient: number, text: "Текст"))
        }
        XCTAssertThrowsError(try ReportMessageDraft(recipient: "70001234567", text: " \n"))
    }
}
@MainActor private final class CompletionFault { var enabled = false }
