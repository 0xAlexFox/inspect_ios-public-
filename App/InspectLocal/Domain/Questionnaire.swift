import Foundation

struct AnswerOption: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var label: String
    var reportText: String?
    var reportTextFemale: String?
    var reportTextMale: String?
    var gender: String?
    var isExclusive: Bool?
    var requiresCustomText: Bool?
    var omitsReport: Bool?
}

struct SharedChoices: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var options: [AnswerOption]
}

struct VisibilityCondition: Codable, Equatable, Sendable {
    var questionID: String
    var optionID: String
}

struct QuestionDefinition: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    // Stored as an extensible value, not an enum of the initial eight questions.
    var kind: String
    var isRequired: Bool = true
    var options: [AnswerOption] = []
    var sharedChoicesID: String?
    var visibleWhen: VisibilityCondition?
    var reportPrefix: String = ""
    var employeeDescriptions: [AnswerOption]?
    var reportOrder: Int?
    var reportRole: String?
    var reportPrefixFemale: String?
    var reportPrefixMale: String?
    var reportEmptyPrefix: String?
}

struct QuestionnaireSnapshot: Codable, Equatable, Sendable {
    var formatVersion = 1
    var questions: [QuestionDefinition]
    var sharedChoices: [SharedChoices] = []

    func validate() throws {
        guard formatVersion == 1 else { throw QuestionnaireError.unsupportedVersion }
        try requireUnique(questions.map(\.id))
        try requireUnique(sharedChoices.map(\.id))
        for group in sharedChoices { try requireUnique(group.options.map(\.id)) }
        let byID = Dictionary(uniqueKeysWithValues: questions.map { ($0.id, $0) })
        for question in questions {
            guard !question.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !question.kind.isEmpty else { throw QuestionnaireError.invalidDefinition }
            try requireUnique(question.options.map(\.id))
            if let descriptions = question.employeeDescriptions { try requireUnique(descriptions.map(\.id)) }
            if let groupID = question.sharedChoicesID {
                guard sharedChoices.contains(where: { $0.id == groupID }), question.options.isEmpty
                else { throw QuestionnaireError.invalidReference }
            }
            if let condition = question.visibleWhen {
                guard let source = byID[condition.questionID], source.id != question.id,
                      options(for: source).contains(where: { $0.id == condition.optionID })
                else { throw QuestionnaireError.invalidReference }
            }
            var visited: Set<String> = [question.id]
            var dependency = question.visibleWhen?.questionID
            while let id = dependency {
                guard visited.insert(id).inserted else { throw QuestionnaireError.cyclicVisibility }
                dependency = byID[id]?.visibleWhen?.questionID
            }
        }
    }

    func options(for question: QuestionDefinition) -> [AnswerOption] {
        if let id = question.sharedChoicesID {
            return sharedChoices.first(where: { $0.id == id })?.options ?? []
        }
        return question.options
    }

    private func requireUnique(_ ids: [String]) throws {
        guard ids.allSatisfy({ !$0.isEmpty }), Set(ids).count == ids.count
        else { throw QuestionnaireError.duplicateOrEmptyID }
    }
}

enum QuestionnaireError: Error {
    case unsupportedVersion, invalidDefinition, invalidReference, duplicateOrEmptyID, cyclicVisibility
}

indirect enum AnswerValue: Codable, Equatable, Sendable {
    case text(String)
    case choices([String])
    case time(minutes: Int)
    case fields([String: AnswerValue])
}

struct VisitContent: Codable, Equatable, Sendable {
    var formatVersion = 1
    var questionnaire: QuestionnaireSnapshot
    var answers: [String: AnswerValue] = [:]
    var generatedText = ""
    var manualText: String?
    var manualNeedsReview: Bool?

    func validate() throws {
        guard formatVersion == 1 else { throw QuestionnaireError.unsupportedVersion }
        try questionnaire.validate()
        let known = Set(questionnaire.questions.map(\.id))
        guard Set(answers.keys).isSubset(of: known) else { throw QuestionnaireError.invalidReference }
    }
}
