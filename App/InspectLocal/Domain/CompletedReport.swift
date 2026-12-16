import Foundation

struct CompletedReportValue: Identifiable, Equatable, Sendable {
    var id: UUID
    var runID: UUID
    var workDate: Date
    var completedAt: Date
    var cafeName: String
    var address: String
    var text: String
}

enum CompletionError: LocalizedError {
    case emptyText, reviewRequired, unsavedChanges
    var errorDescription: String? {
        switch self {
        case .emptyText: "Подготовьте непустой итоговый текст."
        case .reviewRequired: "Ответы изменились. Проверьте ручную версию и подтвердите её актуальность."
        case .unsavedChanges: "Сначала сохраните изменения. При ошибке записи завершение недоступно."
        }
    }
    static func validate(_ content: VisitContent) throws {
        try content.validate()
        let issues = ReportEngine.issues(in: content)
        guard issues.isEmpty else { throw ReportError.incomplete(issues) }
        guard !(content.manualText ?? content.generatedText).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw Self.emptyText }
        guard content.manualNeedsReview != true else { throw Self.reviewRequired }
    }
}
