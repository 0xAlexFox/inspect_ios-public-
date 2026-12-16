import Foundation

struct TemplateValidationError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum TemplateRules {
    static let activeID = UUID(uuidString: "A0C4F238-3E55-4DC1-9144-40D4C552EEA1")!
    static let kinds = ["single","multiple","text","time"]
    static func validate(_ snapshot: QuestionnaireSnapshot) throws {
        func reject(_ message: String) throws { throw TemplateValidationError(message: message) }
        guard snapshot.questions.filter({ $0.kind == "employees" }).count == 1 else {
            return try reject("Сохраните один специальный вопрос о сотрудниках.")
        }
        if let offers = snapshot.sharedChoices.first(where: { $0.id == "offers" }) {
            guard let none = offers.options.first(where: { $0.id == "none" }), none.isExclusive != false else {
                return try reject("В общем списке сохраните исключающий ответ «Ничего».")
            }
        }
        for q in snapshot.questions {
            guard kinds.contains(q.kind) || q.kind == "employees" else { return try reject("Неизвестный тип вопроса «\(q.title)».") }
            guard !q.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, q.title.count <= 2000 else { return try reject("Введите подпись вопроса (до 2 000 символов).") }
            if let order = q.reportOrder, !(0...1_000_000).contains(order) { return try reject("Порядок фразы должен быть от 0 до 1 000 000.") }
            let options = snapshot.options(for: q)
            if q.kind == "single" || q.kind == "multiple" {
                guard !options.isEmpty else { return try reject("Добавьте варианты ответа для вопроса «\(q.title)».") }
            }
            if options.filter({ $0.requiresCustomText == true }).count > 1 {
                return try reject("В вопросе «\(q.title)» оставьте один вариант для собственного текста.")
            }
            if q.kind == "employees" {
                guard Set(q.options.map(\.id)) == ["one","two"], q.sharedChoicesID == nil,
                      q.employeeDescriptions?.contains(where: { $0.id == "name" }) == true else {
                    return try reject("В вопросе сотрудников нужны режимы одного/двух сотрудников и вариант ввода имени.")
                }
            }
            for option in options + (q.employeeDescriptions ?? []) {
                guard !option.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, option.label.count <= 2000 else {
                    return try reject("Введите непустые подписи вариантов (до 2 000 символов).")
                }
            }
            if let condition = q.visibleWhen {
                guard let source = snapshot.questions.first(where: { $0.id == condition.questionID }), source.id != q.id,
                      snapshot.options(for: source).contains(where: { $0.id == condition.optionID }) else {
                    return try reject("Исправьте условие вопроса «\(q.title)»: исходный вопрос или вариант удалён.")
                }
            }
        }
        do { try snapshot.validate(); try snapshot.validateBackupBounds() }
        catch { throw TemplateValidationError(message: "Проверьте уникальность вариантов и условия видимости: циклы и слишком глубокие зависимости недопустимы.") }
    }
    static func newQuestion(in snapshot: QuestionnaireSnapshot) -> QuestionDefinition {
        QuestionDefinition(id: UUID().uuidString, title: "", kind: "single",
            options: [AnswerOption(id: UUID().uuidString, label: "Да"), AnswerOption(id: UUID().uuidString, label: "Нет")],
            reportOrder: min(999_990, max(0, snapshot.questions.compactMap(\.reportOrder).max() ?? 0)) + 10, reportRole: "custom")
    }
    static func kindTitle(_ kind: String) -> String {
        switch kind { case "single": "Один вариант"; case "multiple": "Несколько вариантов"; case "text": "Свободный текст"; case "time": "Время"; default: "Сотрудники" }
    }
}
