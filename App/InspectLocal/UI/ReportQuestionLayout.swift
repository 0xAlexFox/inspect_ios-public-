import Foundation

// Presentation only: stored questions, conditions and answers remain independent.
enum ReportQuestionLayout {
    static func parentID(for question: QuestionDefinition, in snapshot: QuestionnaireSnapshot) -> String? {
        guard question.kind == "single", question.id == "app_download_offer",
              let condition = question.visibleWhen,
              let parent = snapshot.questions.first(where: { $0.id == condition.questionID }),
              parent.kind == "single", parent.id == "app_asked" else { return nil }
        return parent.id
    }

    static func screenID(for id: String, in snapshot: QuestionnaireSnapshot) -> String {
        guard let question = snapshot.questions.first(where: { $0.id == id }) else { return id }
        return parentID(for: question, in: snapshot) ?? id
    }

    static func overview(in content: VisitContent) -> [QuestionDefinition] {
        ReportEngine.visibleQuestions(in: content).filter { parentID(for: $0, in: content.questionnaire) == nil }
    }

    static func children(of id: String, in content: VisitContent) -> [QuestionDefinition] {
        ReportEngine.visibleQuestions(in: content).filter { parentID(for: $0, in: content.questionnaire) == id }
    }

    static func overviewIssues(_ issues: [ReportIssue], in content: VisitContent) -> [ReportIssue] {
        var seen = Set<String>()
        return issues.compactMap { issue in
            let id = screenID(for: issue.id, in: content.questionnaire)
            guard seen.insert(id).inserted else { return nil }
            guard id != issue.id, let parent = content.questionnaire.questions.first(where: { $0.id == id }) else { return issue }
            return ReportIssue(id: id, title: parent.title, reason: "Уточните ответ внутри вопроса")
        }
    }
}
