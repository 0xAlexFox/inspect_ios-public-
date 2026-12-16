import Foundation

extension QuestionnaireSnapshot {
    static func initial() throws -> Self {
        guard let url = Bundle.main.url(forResource: "questionnaire-seed", withExtension: "json")
        else { throw LocalStoreError.missingQuestionnaire }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try value.validate()
        return value
    }
}
