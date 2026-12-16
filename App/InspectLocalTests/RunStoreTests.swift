import XCTest
import SwiftData
@testable import InspectLocal

@MainActor final class RunStoreTests: XCTestCase {
    private func location() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func open(_ root: URL) throws -> LocalStore {
        try LocalStore(directory: root.appendingPathComponent("Data"), cacheDirectory: root.appendingPathComponent("Cache"))
    }
    private func cafes(_ store: LocalStore, count: Int = 3) throws -> [CafeValue] {
        try (0..<count).map { index in
            var draft = CafeDraft(); draft.name = "Кафе \(index)"; draft.address = "Казань, Улица \(index)"
            draft.latitude = "55.79"; draft.longitude = "49.12"
            return try store.saveCafe(draft: draft)
        }
    }
    private func form() -> QuestionnaireSnapshot {
        QuestionnaireSnapshot(questions: (0..<12).map { QuestionDefinition(id: "q\($0)", title: "Вопрос \($0)", kind: "text") })
    }

    func testInitialSnapshotUsesSharedOffersConditionAndEmployeeDescriptions() async throws {
        let snapshot = try QuestionnaireSnapshot.initial()
        XCTAssertEqual(snapshot.questions.count, 8)
        XCTAssertEqual(snapshot.sharedChoices.first?.options.count, 14)
        XCTAssertEqual(snapshot.questions[2].sharedChoicesID, snapshot.questions[3].sharedChoicesID)
        XCTAssertEqual(snapshot.questions[5].visibleWhen, VisibilityCondition(questionID: "app_asked", optionID: "yes"))
        XCTAssertEqual(snapshot.questions[0].employeeDescriptions?.count, 7)
    }

    func testCreateMultipleFutureRunsFreezeLocationAndQuestionnaireAfterReopen() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), values = try cafes(store)
        let future = Date(timeIntervalSince1970: 1_900_000_000)
        let id = try store.createRun(date: future, cafeIDs: [values[1].id, values[0].id], questionnaire: form())
        _ = try store.createRun(date: future, cafeIDs: [values[0].id], questionnaire: form())
        let visits = try store.runVisits(runID: id)
        XCTAssertEqual(visits.map { $0.cafe.id }, [values[1].id, values[0].id])
        XCTAssertEqual(visits.map(\.state), [.planned, .planned])
        var edit = CafeDraft(values[1]); edit.address = "Другой город, Другой адрес"; edit.latitude = "1"; edit.longitude = "2"; edit.routeReviewed = true
        try store.saveCafe(id: values[1].id, draft: edit)
        try store.setCafeArchived(id: values[1].id, archived: true)
        let reopened = try open(root)
        XCTAssertEqual(try reopened.runs().count, 2)
        XCTAssertEqual(try reopened.run(id: id).date, WorkDate.day(future))
        XCTAssertEqual(try reopened.runVisits(runID: id).first?.cafe, values[1])
        XCTAssertEqual(try reopened.visitContent(id: visits[0].id).questionnaire, form())
        XCTAssertEqual(CafeRoute.point(for: try XCTUnwrap(reopened.runVisits(runID: id).first).cafe)?.latitude, 55.79)
        // Midnight is evaluated in Moscow even when the input timestamp is still the previous UTC day.
        let boundary = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-07T22:30:00Z"))
        XCTAssertEqual(WorkDate.calendar.component(.day, from: WorkDate.day(boundary)), 8)
    }

    func testInvalidSelectionAndArchivedCafesDoNotPartiallyCreateOrAppend() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), values = try cafes(store)
        XCTAssertThrowsError(try store.createRun(date: .now, cafeIDs: [], questionnaire: form()))
        XCTAssertThrowsError(try store.createRun(date: .now, cafeIDs: [values[0].id, values[0].id], questionnaire: form()))
        XCTAssertThrowsError(try store.createRun(date: .now, cafeIDs: [values[0].id, UUID()], questionnaire: form()))
        XCTAssertTrue(try store.runs().isEmpty)
        XCTAssertEqual(try store.context.fetchCount(FetchDescriptor<StorageV1.Visit>()), 0)
        let id = try store.createRun(date: .now, cafeIDs: [values[0].id], questionnaire: form())
        try store.setCafeArchived(id: values[1].id, archived: true)
        XCTAssertThrowsError(try store.addRunCafes(runID: id, cafeIDs: [values[2].id, values[1].id], questionnaire: form()))
        XCTAssertThrowsError(try store.addRunCafes(runID: id, cafeIDs: [values[0].id], questionnaire: form()))
        XCTAssertEqual(try store.runVisits(runID: id).count, 1)
    }

    func testReorderAppendAndRemovePreserveIdentitiesAndProtectStartedWork() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), values = try cafes(store)
        let id = try store.createRun(date: .now, cafeIDs: values.map(\.id), questionnaire: form())
        let initial = try store.runVisits(runID: id)
        let order = initial.map(\.id).reversed().map { $0 }
        try store.reorderRun(runID: id, visitIDs: order)
        XCTAssertThrowsError(try store.reorderRun(runID: id, visitIDs: [order[0], order[0], order[1]]))
        XCTAssertThrowsError(try store.reorderRun(runID: id, visitIDs: [UUID()]))
        XCTAssertEqual(try store.runVisits(runID: id).map(\.id), order)
        try store.saveVisitContent(id: initial[0].id, answers: ["q0": .text("Начатый ответ")], generatedText: "", manualText: nil)
        XCTAssertThrowsError(try store.removeRunVisit(runID: id, visitID: initial[0].id))
        XCTAssertThrowsError(try store.deleteUntouchedRun(runID: id))
        try store.removeRunVisit(runID: id, visitID: initial[1].id)
        var changed = form(); changed.questions[0].title = "Новая формулировка"
        try store.addRunCafes(runID: id, cafeIDs: [initial[1].cafe.id], questionnaire: changed)
        let reopened = try open(root), visits = try reopened.runVisits(runID: id)
        XCTAssertEqual(visits.map(\.position), [0, 1, 2])
        XCTAssertEqual(try reopened.visitContent(id: initial[0].id).questionnaire, form())
        XCTAssertEqual(try reopened.visitContent(id: visits[2].id).questionnaire, changed)
    }

    func testFinishRequiresExplicitSkipOfDraftAndReopenPreservesCompletedReport() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), values = try cafes(store, count: 4)
        let id = try store.createRun(date: .now, cafeIDs: Array(values.prefix(3)).map(\.id), questionnaire: form())
        let visits = try store.runVisits(runID: id)
        try store.saveVisitContent(id: visits[0].id, answers: ["q0": .text("Неполный отчёт")], generatedText: "", manualText: "Ручной текст")
        // A previously completed report is a fixture; its completion UI belongs to later stages.
        let completedID = visits[2].id
        try store.saveVisitContent(id: completedID, answers: ["q0": .text("Сохранённый ответ")],
            generatedText: "Готовый текст", manualText: "Ручная версия завершённого отчёта")
        let query = FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.id == completedID })
        let completed = try XCTUnwrap(store.context.fetch(query).first)
        completed.state = VisitState.completed.rawValue
        try store.persist()
        let savedContent = try store.visitContent(id: completedID)
        XCTAssertThrowsError(try store.finishRun(runID: id))
        XCTAssertEqual(try store.run(id: id).state, .active)
        XCTAssertEqual(try store.runVisits(runID: id)[1].state, .planned)
        try store.skipRunVisit(runID: id, visitID: visits[0].id, skip: true)
        try store.finishRun(runID: id)
        XCTAssertEqual(try store.runVisits(runID: id).map(\.state), [.skipped, .skipped, .completed])
        XCTAssertThrowsError(try store.addRunCafes(runID: id, cafeIDs: [values[3].id], questionnaire: form()))
        XCTAssertThrowsError(try store.saveVisitContent(id: visits[0].id, answers: [:], generatedText: "", manualText: nil))
        try store.reopenRun(runID: id)
        try store.addRunCafes(runID: id, cafeIDs: [values[3].id], questionnaire: form())
        try store.skipRunVisit(runID: id, visitID: visits[0].id, skip: false)
        XCTAssertEqual(try store.runVisits(runID: id)[0].state, .draft)
        XCTAssertEqual(try store.visitContent(id: visits[0].id).manualText, "Ручной текст")
        XCTAssertEqual(try store.visitContent(id: completedID), savedContent)
        XCTAssertThrowsError(try store.saveVisitContent(id: completedID, answers: [:], generatedText: "", manualText: nil))
        XCTAssertThrowsError(try store.skipRunVisit(runID: id, visitID: completedID, skip: true))
    }

    func testWholeDirectoryCanBeSelectedWithoutSmallPointLimit() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root)
        try store.importInitialDirectory(.bundled())
        let ids = try store.cafes().map(\.id)
        let id = try store.createRun(date: .now, cafeIDs: ids, questionnaire: .initial())
        XCTAssertEqual(try store.runVisits(runID: id).count, 83)
        XCTAssertEqual(Set(try store.runVisits(runID: id).map { $0.cafe.id }), Set(ids))
        try store.finishRun(runID: id)
        XCTAssertEqual(try store.runVisits(runID: id).filter { $0.state == .skipped }.count, 83)
        XCTAssertEqual(try open(root).run(id: id).visitCount, 83)
    }

    func testFailedWritesRollbackWholeRunAndAllowRetry() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let fault = RunSaveFault()
        let store = try LocalStore(directory: root.appendingPathComponent("Data"), cacheDirectory: root.appendingPathComponent("Cache")) {
            if fault.enabled { throw CocoaError(.fileWriteOutOfSpace) }
            try $0.save()
        }
        let values = try cafes(store)
        fault.enabled = true
        XCTAssertThrowsError(try store.createRun(date: .now, cafeIDs: values.map(\.id), questionnaire: form()))
        XCTAssertTrue(try store.runs().isEmpty)
        XCTAssertEqual(try store.context.fetchCount(FetchDescriptor<StorageV3.VisitLocation>()), 0)
        XCTAssertEqual(try store.context.fetchCount(FetchDescriptor<StorageV1.Visit>()), 0)
        fault.enabled = false
        let id = try store.createRun(date: .now, cafeIDs: [values[0].id, values[1].id], questionnaire: form())
        let visits = try store.runVisits(runID: id)
        fault.enabled = true
        XCTAssertThrowsError(try store.reorderRun(runID: id, visitIDs: visits.map(\.id).reversed()))
        XCTAssertThrowsError(try store.finishRun(runID: id))
        XCTAssertThrowsError(try store.addRunCafes(runID: id, cafeIDs: [values[2].id], questionnaire: form()))
        XCTAssertThrowsError(try store.deleteUntouchedRun(runID: id))
        XCTAssertEqual(try store.runVisits(runID: id).map(\.id), visits.map(\.id))
        XCTAssertEqual(try store.runVisits(runID: id).map(\.state), [.planned, .planned])
        XCTAssertEqual(try store.run(id: id).state, .active)
        fault.enabled = false
        try store.deleteUntouchedRun(runID: id)
        XCTAssertTrue(try open(root).runs().isEmpty)
        XCTAssertEqual(try store.context.fetchCount(FetchDescriptor<StorageV3.VisitLocation>()), 0)
        XCTAssertEqual(try store.context.fetchCount(FetchDescriptor<StorageV1.Visit>()), 0)
    }

    func testV2MigrationKeepsDirectoryReceiptSettingsAndLegacyVisit() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let data = root.appendingPathComponent("Data")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let id = UUID(), cafeID = UUID()
        var content = VisitContent(questionnaire: form()); content.manualText = "Текст до миграции"
        try autoreleasepool {
            let schema = Schema(versionedSchema: StorageV2.self)
            let config = ModelConfiguration("InspectLocal", schema: schema, url: data.appendingPathComponent("inspect.sqlite"), cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [config]), context = ModelContext(container)
            context.autosaveEnabled = false
            let preferences = StorageV1.Preferences(); preferences.theme = "dark"
            context.insert(preferences)
            context.insert(StorageV2.Cafe(CafeValue(id: cafeID, name: "До миграции", address: "Адрес", isArchived: true)))
            context.insert(StorageV2.DirectoryImport(sourceTag: "fixture-v2", count: 1))
            context.insert(StorageV1.Visit(id: id, runID: UUID(), cafeID: cafeID, cafeName: "Снимок", address: "Старый адрес", contentData: try JSONEncoder().encode(content)))
            try context.save()
        }
        let store = try open(root)
        XCTAssertEqual(try store.preferences().theme, .dark)
        XCTAssertTrue(try store.hasInitialDirectory())
        XCTAssertEqual(try store.cafes(archived: true).first?.id, cafeID)
        XCTAssertEqual(try store.visitContent(id: id), content)
        let values = try cafes(store, count: 1)
        let runID = try store.createRun(date: .now, cafeIDs: values.map(\.id), questionnaire: form())
        let reopened = try open(root)
        XCTAssertEqual(try reopened.visitContent(id: id), content)
        XCTAssertEqual(try reopened.runVisits(runID: runID).count, 1)
    }
}

@MainActor private final class RunSaveFault { var enabled = false }
