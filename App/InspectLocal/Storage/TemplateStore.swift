import Foundation
import SwiftData

struct TemplateState { var snapshot: QuestionnaireSnapshot; var data: Data? }

extension LocalStore {
    func activeTemplate() throws -> TemplateState {
        let id = TemplateRules.activeID
        if let row = try context.fetch(FetchDescriptor<StorageV1.Questionnaire>(predicate: #Predicate { $0.id == id })).first {
            var snapshot = try JSONDecoder().decode(QuestionnaireSnapshot.self, from: row.snapshotData)
            snapshot.questions = snapshot.questions.map(LegacyReportV1.resolved)
            try TemplateRules.validate(snapshot)
            return TemplateState(snapshot: snapshot, data: row.snapshotData)
        }
        return TemplateState(snapshot: try .initial(), data: nil)
    }
    func saveActiveTemplate(_ snapshot: QuestionnaireSnapshot, expectedData: Data?) throws {
        try TemplateRules.validate(snapshot)
        let id = TemplateRules.activeID
        let current = try context.fetch(FetchDescriptor<StorageV1.Questionnaire>(predicate: #Predicate { $0.id == id })).first
        guard current?.snapshotData == expectedData else { throw TemplateValidationError(message: "Набор уже изменился. Закройте редактор и откройте его заново; черновик не применён.") }
        try saveQuestionnaire(id: id, title: "Набор новых посещений", snapshot: snapshot)
    }
}
