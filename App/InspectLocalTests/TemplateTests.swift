import XCTest
@testable import InspectLocal

@MainActor final class TemplateTests: XCTestCase {
    private func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    private func repository(_ root: URL) throws -> StorageRepository {
        try StorageRepository(root: root.appendingPathComponent("Data"), cache: root.appendingPathComponent("Cache"), spaceCheck: { _,_ in })
    }
    func testAppliedTemplateAffectsOnlyNewVisitsIncludingNewPointsInExistingRun() throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try repository(root).open(), cafes = try store.cafes()
        let initial = try store.activeTemplate()
        let run = try store.createRun(date: .now, cafeIDs: [cafes[0].id], questionnaire: initial.snapshot)
        let first = try store.runVisits(runID: run)[0]
        var updated = initial.snapshot
        updated.questions.append(QuestionDefinition(id: "custom", title: "Новый вопрос", kind: "text", reportPrefix: "Комментарий: ", reportRole: "custom"))
        try store.saveActiveTemplate(updated, expectedData: initial.data)
        try store.addRunCafes(runID: run, cafeIDs: [cafes[1].id], questionnaire: store.activeTemplate().snapshot)
        let visits = try store.runVisits(runID: run)
        XCTAssertEqual(try store.visitContent(id: first.id).questionnaire, initial.snapshot)
        XCTAssertEqual(try store.visitContent(id: visits[1].id).questionnaire.questions.last?.id, "custom")
        XCTAssertEqual(try repository(root).open().activeTemplate().snapshot, updated)
    }
    func testSharedOffersAndTheirOrderChangeBothQuestionsButNotOldSnapshot() throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try repository(root).open(), initial = try store.activeTemplate()
        var updated = initial.snapshot
        updated.sharedChoices[0].options.insert(AnswerOption(id: "new", label: "Новый товар", reportText: "новый товар"), at: 0)
        try store.saveActiveTemplate(updated, expectedData: initial.data)
        let active = try store.activeTemplate().snapshot
        for id in ["line_offers","checkout_offers"] {
            let q = try XCTUnwrap(active.questions.first { $0.id == id })
            XCTAssertEqual(active.options(for: q).first?.id, "new")
            XCTAssertFalse(initial.snapshot.options(for: q).contains { $0.id == "new" })
        }
    }
    func testMissingReferencesCyclesUnsupportedTypesAndSpecialOptionsCannotBeApplied() throws {
        let original = try QuestionnaireSnapshot.initial()
        var missing = original; missing.questions.removeAll { $0.id == "app_asked" }
        var cycle = original
        cycle.questions[1].visibleWhen = VisibilityCondition(questionID: "app_download_offer", optionID: "download")
        cycle.questions[cycle.questions.firstIndex { $0.id == "app_asked" }!].visibleWhen = VisibilityCondition(questionID: cycle.questions[1].id, optionID: "yes")
        var noEmployee = original; noEmployee.questions.removeAll { $0.kind == "employees" }
        var noNone = original; noNone.sharedChoices[0].options.removeAll { $0.id == "none" }
        var empty = original; empty.questions[1].options = []
        var unknown = original; unknown.questions[1].kind = "unknown"
        for invalid in [missing, cycle, noEmployee, noNone, empty, unknown] { XCTAssertThrowsError(try TemplateRules.validate(invalid)) }
        XCTAssertNoThrow(try TemplateRules.validate(original))
    }
    func testAllFourCustomTypesGenerateConfiguredPhrasesInSeparateReportOrder() throws {
        var content = try ReportFixtures.complete()
        let questions = [
            QuestionDefinition(id: "t", title: "Текст", kind: "text", reportPrefix: "Текст: ", reportOrder: 100, reportRole: "custom"),
            QuestionDefinition(id: "s", title: "Один", kind: "single", options: [AnswerOption(id: "a", label: "A", reportText: "Фраза одного")], reportOrder: 101, reportRole: "custom"),
            QuestionDefinition(id: "m", title: "Несколько", kind: "multiple", options: [AnswerOption(id: "b", label: "B", reportText: "Фраза нескольких")], reportOrder: 102, reportRole: "custom"),
            QuestionDefinition(id: "time", title: "Время", kind: "time", reportPrefix: "Время: ", reportOrder: 103, reportRole: "custom")]
        content.questionnaire.questions += questions.reversed()
        content.answers["t"] = .text("Проверка"); content.answers["s"] = .choices(["a"]); content.answers["m"] = .choices(["b"]); content.answers["time"] = .time(minutes: 12*60+34)
        try TemplateRules.validate(content.questionnaire)
        let text = try ReportEngine.generate(content: content, address: "Адрес")
        let ordered = ["Текст: Проверка","Фраза одного","Фраза нескольких","Время: 12:34"]
        let ranges = try ordered.map { try XCTUnwrap(text.range(of: $0)) }
        XCTAssertTrue(zip(ranges,ranges.dropFirst()).allSatisfy { $0.lowerBound < $1.lowerBound })
    }
    func testStaleEditorCannotOverwriteAppliedChangesAndFailureKeepsOldTemplate() throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let fault = TemplateSaveFault()
        let store = try LocalStore(directory: root.appendingPathComponent("Data"), cacheDirectory: root.appendingPathComponent("Cache"), commit: {
            if fault.fail { throw CocoaError(.fileWriteOutOfSpace) }; try $0.save()
        })
        let initial = try store.activeTemplate(); var changed = initial.snapshot; changed.questions[0].title = "Новое название"
        fault.fail = true
        XCTAssertThrowsError(try store.saveActiveTemplate(changed, expectedData: initial.data))
        XCTAssertEqual(try store.activeTemplate().snapshot, initial.snapshot)
        fault.fail = false; try store.saveActiveTemplate(changed, expectedData: initial.data)
        XCTAssertThrowsError(try store.saveActiveTemplate(initial.snapshot, expectedData: initial.data))
        XCTAssertEqual(try store.activeTemplate().snapshot, changed)
    }
    func testBackupRestoresAppliedTemplateAndCustomQuestion() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try repository(root), store = try repo.open(), initial = try store.activeTemplate()
        var changed = initial.snapshot; var q = TemplateRules.newQuestion(in: changed)
        q.title = "Контрольный вопрос"; changed.questions.append(q)
        try store.saveActiveTemplate(changed, expectedData: initial.data)
        let file = try await repo.export(store), candidate = try await repo.prepareRestore(from: file)
        let activation = try await repo.activate(candidate)
        XCTAssertEqual(try activation.store.activeTemplate().snapshot, changed)
    }
    func testLegacyTemplateIsResolvedBeforeEditingAndNewOrderCannotOverflow() throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try repository(root).open(); var legacy = try QuestionnaireSnapshot.initial()
        for i in legacy.questions.indices { legacy.questions[i].reportRole = nil }
        try store.saveQuestionnaire(id: TemplateRules.activeID, title: "Старый набор", snapshot: legacy)
        let active = try store.activeTemplate(); XCTAssertNotNil(active.snapshot.questions[1].reportRole)
        var changed = active.snapshot; changed.questions[1].options[0].reportText = "Моя фраза"
        try store.saveActiveTemplate(changed, expectedData: active.data)
        XCTAssertEqual(try store.activeTemplate().snapshot.questions[1].options[0].reportText, "Моя фраза")
        legacy.questions[0].reportOrder = Int.max
        XCTAssertLessThanOrEqual(TemplateRules.newQuestion(in: legacy).reportOrder ?? 0, 1_000_000)
    }
}
@MainActor private final class TemplateSaveFault { var fail = false }
