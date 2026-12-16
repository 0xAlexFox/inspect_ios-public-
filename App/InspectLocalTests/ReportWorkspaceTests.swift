import XCTest
@testable import InspectLocal

@MainActor final class ReportWorkspaceTests: XCTestCase {
    private func location() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func open(_ root: URL) throws -> LocalStore {
        try LocalStore(directory: root.appendingPathComponent("Data"), cacheDirectory: root.appendingPathComponent("Cache"))
    }
    private func visit(_ store: LocalStore) throws -> RunVisitValue {
        var draft = CafeDraft(); draft.name = "Точка"; draft.address = "Сохранённый адрес"
        let cafe = try store.saveCafe(draft: draft)
        let runID = try store.createRun(date: .now, cafeIDs: [cafe.id], questionnaire: .initial())
        return try XCTUnwrap(store.runVisits(runID: runID).first)
    }
    private func fill(_ workspace: ReportWorkspace) throws {
        for (id, value) in try ReportFixtures.complete().answers { workspace.updateAnswer(id: id, value: value) }
    }

    func testOpeningStartsDraftAndPreparationNamesMissingVisibleQuestions() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), visit = try visit(store)
        let workspace = try ReportWorkspace(store: store, visit: visit)
        XCTAssertEqual(try store.runVisits(runID: visit.runID).first?.state, .draft)
        XCTAssertThrowsError(try store.finishRun(runID: visit.runID))
        XCTAssertFalse(workspace.prepare())
        XCTAssertEqual(workspace.preparationIssues.count, 7)
        XCTAssertFalse(workspace.preparationIssues.contains { $0.id == "app_download_offer" })
        try fill(workspace)
        XCTAssertTrue(workspace.preparationIssues.isEmpty)
        XCTAssertTrue(workspace.prepare())
        XCTAssertNil(workspace.saveError)
        XCTAssertFalse(workspace.content.generatedText.isEmpty)
        // Text preparation is not report completion (that explicit action belongs to stage 5).
        XCTAssertEqual(try store.runVisits(runID: visit.runID).first?.state, .draft)
        XCTAssertThrowsError(try store.finishRun(runID: visit.runID))
    }

    func testAnswerAndManualTextPersistWithoutNavigatingBack() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), visit = try visit(store)
        let workspace = try ReportWorkspace(store: store, visit: visit)
        try fill(workspace); XCTAssertTrue(workspace.prepare())
        workspace.updateManualText("Ручная версия без выхода с экрана")
        let reopened = try open(root), saved = try reopened.visitContent(id: visit.id)
        XCTAssertEqual(saved.answers, workspace.content.answers)
        XCTAssertEqual(saved.manualText, "Ручная версия без выхода с экрана")
        XCTAssertFalse(saved.generatedText.isEmpty)
        XCTAssertEqual(saved.questionnaire, workspace.content.questionnaire)
    }

    func testAnswerChangeInvalidatesAutomaticTextButNeverOverwritesManualVersion() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), visit = try visit(store)
        let workspace = try ReportWorkspace(store: store, visit: visit)
        try fill(workspace); XCTAssertTrue(workspace.prepare())
        workspace.updateManualText("Моя ручная версия")
        workspace.updateAnswer(id: "line_greeting", value: .choices(["no"]))
        XCTAssertTrue(workspace.content.generatedText.isEmpty)
        XCTAssertTrue(workspace.manualNeedsReview)
        let reopened = try open(root)
        let restored = try ReportWorkspace(store: reopened, visit: visit)
        XCTAssertTrue(restored.manualNeedsReview)
        XCTAssertTrue(restored.prepare())
        XCTAssertEqual(restored.displayText, "Моя ручная версия")
        XCTAssertTrue(restored.content.generatedText.contains("на линии нет приветствия"))
        XCTAssertTrue(restored.manualNeedsReview)
        restored.confirmManualReview(); XCTAssertFalse(restored.manualNeedsReview)
        restored.useGeneratedText()
        XCTAssertNil(restored.content.manualText)
        XCTAssertEqual(try reopened.visitContent(id: visit.id).generatedText, restored.displayText)
    }

    func testFailedSaveRetainsInputAcrossScreenRecreationAndRetries() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let fault = ReportSaveFault()
        let store = try LocalStore(directory: root.appendingPathComponent("Data"), cacheDirectory: root.appendingPathComponent("Cache")) {
            if fault.enabled { throw CocoaError(.fileWriteOutOfSpace) }
            try $0.save()
        }
        let visit = try visit(store), workspace = try ReportWorkspace(store: store, visit: visit)
        fault.enabled = true
        workspace.updateAnswer(id: "line_greeting", value: .choices(["yes"]))
        XCTAssertNotNil(workspace.saveError)
        XCTAssertEqual(workspace.content.answers["line_greeting"], .choices(["yes"]))
        XCTAssertNil(try store.visitContent(id: visit.id).answers["line_greeting"])
        let returned = try ReportWorkspace(store: store, visit: visit)
        XCTAssertNotNil(returned.saveError)
        XCTAssertEqual(returned.content.answers["line_greeting"], .choices(["yes"]))
        XCTAssertNotNil(store.pendingReportEdits[visit.id])
        fault.enabled = false; returned.save()
        XCTAssertNil(returned.saveError)
        XCTAssertNil(store.pendingReportEdits[visit.id])
        XCTAssertEqual(try open(root).visitContent(id: visit.id).answers["line_greeting"], .choices(["yes"]))
    }

    func testFailedPreparationKeepsGeneratedTextAvailableWithoutFalseSavedStatus() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let fault = ReportSaveFault()
        let store = try LocalStore(directory: root.appendingPathComponent("Data"), cacheDirectory: root.appendingPathComponent("Cache")) {
            if fault.enabled { throw CocoaError(.fileWriteOutOfSpace) }
            try $0.save()
        }
        let visit = try visit(store), workspace = try ReportWorkspace(store: store, visit: visit)
        try fill(workspace)
        fault.enabled = true
        XCTAssertTrue(workspace.prepare(), "A preview may remain available even when disk persistence failed")
        XCTAssertNotNil(workspace.saveError)
        XCTAssertFalse(workspace.displayText.isEmpty)
        XCTAssertTrue(try store.visitContent(id: visit.id).generatedText.isEmpty)
        fault.enabled = false; workspace.save()
        XCTAssertNil(workspace.saveError)
        XCTAssertEqual(try store.visitContent(id: visit.id).generatedText, workspace.displayText)
    }

    func testSkipAndClosedRunCannotBeEditedAndDoNotDestroyAnswers() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), visit = try visit(store)
        let workspace = try ReportWorkspace(store: store, visit: visit)
        workspace.updateAnswer(id: "line_greeting", value: .choices(["yes"]))
        let before = try store.visitContent(id: visit.id)
        try store.skipRunVisit(runID: visit.runID, visitID: visit.id, skip: true)
        XCTAssertThrowsError(try store.saveVisitContent(id: visit.id, answers: [:], generatedText: "", manualText: nil))
        try store.finishRun(runID: visit.runID)
        let reader = try ReportWorkspace(store: store, visit: visit)
        XCTAssertTrue(reader.isReadOnly)
        reader.updateAnswer(id: "line_greeting", value: .choices(["no"]))
        XCTAssertEqual(try store.visitContent(id: visit.id), before)
        try store.reopenRun(runID: visit.runID)
        try store.skipRunVisit(runID: visit.runID, visitID: visit.id, skip: false)
        let resumed = try ReportWorkspace(store: store, visit: visit)
        XCTAssertFalse(resumed.isReadOnly)
        XCTAssertEqual(resumed.content.answers, before.answers)
    }
}

@MainActor private final class ReportSaveFault { var enabled = false }
