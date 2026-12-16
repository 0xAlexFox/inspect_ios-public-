import XCTest
@testable import InspectLocal

@MainActor final class ReportEngineTests: XCTestCase {
    func testScreenshotExampleProducesExactTextAndExcludesHiddenDownloadAnswer() async throws {
        var content = try ReportFixtures.complete()
        content.answers["app_download_offer"] = .choices(["download_points"])
        let text = try ReportEngine.generate(content: content, address: "Тестовый адрес")
        XCTAssertEqual(text, "Тестовый адрес.\nДевушка(бейдж не смог прочитать), на линии есть приветствие, приложение не спросила, ничего дополнительно не предложила, про скидку не сказала, 19:18")
        XCTAssertEqual(ReportEngine.visibleQuestions(in: content).count, 7)
        XCTAssertNotNil(content.answers["app_download_offer"], "Hidden input is retained, not rendered or required")
    }

    func testTwoEmployeesUseEachPersonsGenderAndKeepCustomOffer() async throws {
        var content = try ReportFixtures.complete()
        var employees = EmployeeAnswer(value: nil); employees.mode = "two"
        employees.line.descriptionID = "name"; employees.line.changeName("Анна")
        employees.checkout.descriptionID = "name"; employees.checkout.changeName("Иван")
        content.answers["employee_mode"] = employees.value
        content.answers["app_asked"] = .choices(["yes"])
        content.answers["app_download_offer"] = .choices(["download_points"])
        content.answers["line_offers"] = .fields(["selection": .choices(["tea", "other"]), "custom": .text("булочку")])
        content.answers["discount_mentioned"] = .choices(["omit"])
        content.answers["inspection_time"] = .time(minutes: 0)
        let text = try ReportEngine.generate(content: content, address: "Адрес")
        XCTAssertEqual(text, "Адрес.\nАнна/Иван, на линии есть приветствие, приложение спросил, предложил скачать и накапливать баллы, предложила на линии: чай/булочку, на кассе ничего дополнительно не предложил, 00:00")
        XCTAssertFalse(text.contains("скидк"))
    }

    func testNoneIsExclusiveAndOtherRequiresNonblankTextWithoutLosingDraft() async throws {
        var content = try ReportFixtures.complete()
        let q = try XCTUnwrap(content.questionnaire.questions.first { $0.id == "line_offers" })
        content.answers[q.id] = ReportEngine.selecting("tea", for: q, in: content)
        XCTAssertEqual(content.answers[q.id]?.choicesValue, ["tea"])
        content.answers[q.id] = ReportEngine.selecting("other", for: q, in: content)
        XCTAssertNotNil(ReportEngine.issue(for: q, in: content))
        content.answers[q.id] = .fields(["selection": .choices(["tea", "other"]), "custom": .text("свой вариант")])
        XCTAssertNil(ReportEngine.issue(for: q, in: content))
        content.answers[q.id] = ReportEngine.selecting("none", for: q, in: content)
        XCTAssertEqual(content.answers[q.id]?.choicesValue, ["none"])
        XCTAssertEqual(content.answers[q.id]?.fieldsValue?["custom"]?.textValue, "свой вариант")
        content.answers[q.id] = .choices(["none", "tea"])
        XCTAssertNotNil(ReportEngine.issue(for: q, in: content))
        content.answers[q.id] = .choices(["tea", "tea"])
        XCTAssertNotNil(ReportEngine.issue(for: q, in: content))
        content.answers[q.id] = .choices(["not-in-snapshot"])
        XCTAssertNotNil(ReportEngine.issue(for: q, in: content))
    }

    func testNestedVisibilityCannotLeakStoredAnswersFromHiddenParent() async throws {
        let yes = AnswerOption(id: "yes", label: "Да"), no = AnswerOption(id: "no", label: "Нет")
        let snapshot = QuestionnaireSnapshot(questions: [
            QuestionDefinition(id: "a", title: "A", kind: "single", options: [yes, no]),
            QuestionDefinition(id: "b", title: "B", kind: "single", options: [yes, no], visibleWhen: .init(questionID: "a", optionID: "yes")),
            QuestionDefinition(id: "c", title: "C", kind: "text", visibleWhen: .init(questionID: "b", optionID: "yes"))
        ])
        var content = VisitContent(questionnaire: snapshot)
        content.answers = ["a": .choices(["no"]), "b": .choices(["yes"]), "c": .text("Скрытый текст")]
        XCTAssertEqual(ReportEngine.visibleQuestions(in: content).map(\.id), ["a"])
        XCTAssertTrue(ReportEngine.issues(in: content).isEmpty)
        XCTAssertFalse(try ReportEngine.generate(content: content, address: "Адрес").contains("Скрытый"))
        content.answers["a"] = .choices(["yes"])
        XCTAssertEqual(ReportEngine.visibleQuestions(in: content).map(\.id), ["a", "b", "c"])
    }

    func testMoreThanEightGenericQuestionsUseSnapshotOrderAndPhrases() async throws {
        var questions = (0..<12).map { QuestionDefinition(id: "q\($0)", title: "Вопрос \($0)", kind: "text", reportPrefix: "Фраза \($0): ") }
        questions[11].reportOrder = -1
        questions.append(QuestionDefinition(id: "optional", title: "Необязательный", kind: "text", isRequired: false, reportPrefix: "Не выводить: "))
        var content = VisitContent(questionnaire: QuestionnaireSnapshot(questions: questions))
        for index in 0..<12 { content.answers["q\(index)"] = .text("Ответ \(index)") }
        content.answers["optional"] = .text("   ")
        XCTAssertFalse(ReportEngine.isComplete(questions[12], in: content))
        let text = try ReportEngine.generate(content: content, address: "Адрес.")
        XCTAssertTrue(text.hasPrefix("Адрес.\nФраза 11: Ответ 11, Фраза 0: Ответ 0"))
        XCTAssertFalse(text.contains("Не выводить"))
        XCTAssertTrue(text.contains("Фраза 10: Ответ 10"))
        content.answers["q9"] = nil
        XCTAssertEqual(ReportEngine.issues(in: content).map(\.id), ["q9"])
        XCTAssertThrowsError(try ReportEngine.generate(content: content, address: "Адрес"))
    }

    func testUnsupportedKindsAndInvalidTimesNeverPassAsComplete() async throws {
        var content = try ReportFixtures.complete()
        let time = try XCTUnwrap(content.questionnaire.questions.last)
        for value in [-1, 1440] {
            content.answers[time.id] = .time(minutes: value)
            XCTAssertNotNil(ReportEngine.issue(for: time, in: content))
        }
        content.answers[time.id] = .time(minutes: 1439)
        XCTAssertNil(ReportEngine.issue(for: time, in: content))
        content.questionnaire.questions.append(QuestionDefinition(id: "future", title: "Неизвестный", kind: "new-kind"))
        content.answers["future"] = .text("Нельзя молча пропустить")
        XCTAssertTrue(ReportEngine.issues(in: content).contains { $0.id == "future" })
        XCTAssertThrowsError(try ReportEngine.generate(content: content, address: "Адрес"))
    }

    func testNameHintAmbiguityAndManualOverrideAreExplicit() async throws {
        XCTAssertEqual(NameGenderHints.suggestion(for: "  АННА Иванова "), .female)
        XCTAssertEqual(NameGenderHints.suggestion(for: "Фёдор"), .male)
        XCTAssertNil(NameGenderHints.suggestion(for: "Саша"))
        XCTAssertNil(NameGenderHints.suggestion(for: "Женя"))
        XCTAssertNil(NameGenderHints.suggestion(for: "Неизвестное"))
        var person = EmployeePerson(); person.descriptionID = "name"; person.changeName("Анна")
        XCTAssertEqual(person.gender, .female)
        person.chooseGender(.male); person.changeName("Мария")
        XCTAssertEqual(person.gender, .male)
        person.useHint(); XCTAssertEqual(person.gender, .female)
        let q = try XCTUnwrap(QuestionnaireSnapshot.initial().questions.first)
        person.changeName("Саша")
        XCTAssertFalse(person.isComplete(in: q))
        person.chooseGender(.female)
        XCTAssertTrue(person.isComplete(in: q))
        XCTAssertEqual(EmployeePerson(value: person.value), person)
    }

    func testStageThreeSnapshotsRenderWithoutRewritingStoredDefinitions() async throws {
        var content = try ReportFixtures.complete()
        content.questionnaire.questions = content.questionnaire.questions.map { source in
            var q = source; q.reportRole = nil; q.reportOrder = nil
            q.reportPrefixFemale = nil; q.reportPrefixMale = nil; q.reportEmptyPrefix = nil
            q.options = q.options.map { source in var o = source; o.reportTextFemale = nil; o.reportTextMale = nil; o.omitsReport = nil; return o }
            q.employeeDescriptions = q.employeeDescriptions?.map { source in var o = source; o.gender = nil; return o }
            return q
        }
        content.questionnaire.sharedChoices = content.questionnaire.sharedChoices.map { source in
            var group = source
            group.options = group.options.map { source in
                var o = source; o.isExclusive = nil; o.requiresCustomText = nil
                if o.id == "none" { o.reportText = nil; o.reportTextFemale = nil; o.reportTextMale = nil }
                return o
            }
            return group
        }
        let before = content.questionnaire
        XCTAssertTrue(try ReportEngine.generate(content: content, address: "Адрес").contains("приложение не спросила"))
        XCTAssertEqual(content.questionnaire, before)
        // Old JSON contains none of the newly added optional fields.
        let raw = Data(#"{"formatVersion":1,"questionnaire":{"formatVersion":1,"questions":[],"sharedChoices":[]},"answers":{},"generatedText":"старый текст"}"#.utf8)
        let decoded = try JSONDecoder().decode(VisitContent.self, from: raw)
        XCTAssertNil(decoded.manualNeedsReview)
        XCTAssertEqual(decoded.generatedText, "старый текст")
    }
}

enum ReportFixtures {
    static func complete() throws -> VisitContent {
        var content = VisitContent(questionnaire: try .initial())
        var employee = EmployeeAnswer(value: nil); employee.mode = "one"; employee.line.descriptionID = "girl_unreadable"
        content.answers = ["employee_mode": employee.value, "line_greeting": .choices(["yes"]),
            "line_offers": .choices(["none"]), "checkout_offers": .choices(["none"]),
            "app_asked": .choices(["no"]), "discount_mentioned": .choices(["no"]),
            "inspection_time": .time(minutes: 19 * 60 + 18)]
        return content
    }
}
