import XCTest
@testable import InspectLocal

@MainActor final class ReportQuestionLayoutTests: XCTestCase {
    func testNestedDownloadRetainsIndependentValidationAndHiddenAnswer() throws {
        var content = try ReportFixtures.complete()
        content.answers["app_asked"] = .choices(["yes"])
        content.answers["app_download_offer"] = nil
        XCTAssertFalse(ReportQuestionLayout.overview(in: content).contains { $0.id == "app_download_offer" })
        XCTAssertEqual(ReportQuestionLayout.children(of: "app_asked", in: content).map(\.id), ["app_download_offer"])
        XCTAssertTrue(ReportEngine.issues(in: content).contains { $0.id == "app_download_offer" })
        let grouped = ReportQuestionLayout.overviewIssues(ReportEngine.issues(in: content), in: content)
        XCTAssertEqual(grouped.map(\.id), ["app_asked"])
        content.answers["app_download_offer"] = .choices(["download"])
        content.answers["app_asked"] = .choices(["no"])
        XCTAssertTrue(ReportQuestionLayout.children(of: "app_asked", in: content).isEmpty)
        XCTAssertEqual(content.answers["app_download_offer"]?.choicesValue, ["download"])
        XCTAssertFalse(try ReportEngine.generate(content: content, address: "Адрес").contains("предложила скачать"))
    }

    func testCustomDependenciesRemainInOverviewAndMissingBuiltinParentDoesNotHideQuestion() throws {
        var content = try ReportFixtures.complete()
        content.answers["app_asked"] = .choices(["yes"])
        let custom = QuestionDefinition(id: "extra", title: "Свой вопрос", kind: "text", isRequired: false,
            visibleWhen: .init(questionID: "app_asked", optionID: "yes"))
        content.questionnaire.questions.append(custom)
        XCTAssertTrue(ReportQuestionLayout.overview(in: content).contains { $0.id == "extra" })
        XCTAssertEqual(ReportQuestionLayout.screenID(for: "extra", in: content.questionnaire), "extra")
        let index = try XCTUnwrap(content.questionnaire.questions.firstIndex { $0.id == "app_download_offer" })
        content.questionnaire.questions[index].visibleWhen = nil
        XCTAssertTrue(ReportQuestionLayout.overview(in: content).contains { $0.id == "app_download_offer" })
    }
}
