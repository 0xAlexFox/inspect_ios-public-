import Foundation

struct ReportIssue: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var reason: String
}

enum ReportError: LocalizedError {
    case incomplete([ReportIssue]), readOnly, skipped, unknownQuestion
    var errorDescription: String? {
        switch self {
        case .incomplete(let issues): "Проверьте ответы: " + issues.map(\.title).joined(separator: "; ")
        case .readOnly: "Отчёт доступен только для просмотра."
        case .skipped: "Сначала верните пропущенную точку в работу."
        case .unknownQuestion: "Вопрос не найден в сохранённом опроснике."
        }
    }
}

enum ReportEngine {
    static func visibleQuestions(in content: VisitContent) -> [QuestionDefinition] {
        let byID = Dictionary(content.questionnaire.questions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func visible(_ question: QuestionDefinition, visited: Set<String>) -> Bool {
            guard !visited.contains(question.id) else { return false }
            guard let condition = question.visibleWhen else { return true }
            guard let source = byID[condition.questionID], visible(source, visited: visited.union([question.id])) else { return false }
            if source.kind == "employees" { return EmployeeAnswer(value: content.answers[source.id]).mode == condition.optionID }
            return content.answers[source.id]?.choicesValue?.contains(condition.optionID) == true
        }
        return content.questionnaire.questions.filter { visible($0, visited: []) }
    }

    static func options(for source: QuestionDefinition, in snapshot: QuestionnaireSnapshot) -> [AnswerOption] {
        let q = LegacyReportV1.resolved(source)
        return snapshot.options(for: q).map { source in
            var option = source
            if q.reportRole == "line_offers" || q.reportRole == "checkout_offers" {
                if option.isExclusive == nil && option.id == "none" { option.isExclusive = true }
                if option.requiresCustomText == nil && option.id == "other" { option.requiresCustomText = true }
                if option.id == "none", option.reportText == nil, option.reportTextFemale == nil, option.reportTextMale == nil {
                    option.reportTextFemale = "ничего дополнительно не предложила"
                    option.reportTextMale = "ничего дополнительно не предложил"
                    option.reportText = "дополнительных предложений нет"
                }
            }
            return option
        }
    }

    static func issue(for question: QuestionDefinition, in content: VisitContent) -> ReportIssue? {
        let reason = invalidReason(for: question, in: content)
        return reason.map { ReportIssue(id: question.id, title: question.title, reason: $0) }
    }

    static func issues(in content: VisitContent) -> [ReportIssue] {
        visibleQuestions(in: content).compactMap { issue(for: $0, in: content) }
    }

    static func isComplete(_ q: QuestionDefinition, in content: VisitContent) -> Bool {
        guard let answer = content.answers[q.id], issue(for: q, in: content) == nil else { return false }
        switch q.kind {
        case "text": return !(answer.textValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case "single", "multiple": return !(answer.choicesValue ?? []).isEmpty
        case "time", "employees": return true
        default: return false
        }
    }

    private static func invalidReason(for q: QuestionDefinition, in content: VisitContent) -> String? {
        guard let answer = content.answers[q.id] else { return q.isRequired ? "Нет полного ответа" : nil }
        let missing: String? = q.isRequired ? "Нет полного ответа" : nil
        switch q.kind {
        case "text":
            guard let text = answer.textValue else { return "Ожидается текст" }
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? missing : nil
        case "time":
            guard case .time(let minutes) = answer else { return "Выберите время" }
            return (0..<1440).contains(minutes) ? nil : "Время должно быть от 00:00 до 23:59"
        case "employees":
            return EmployeeAnswer(value: answer).isComplete(in: q) ? nil : "Укажите сотрудников, а для имени — грамматический род"
        case "single", "multiple":
            guard let ids = answer.choicesValue else { return "Выберите ответ" }
            if ids.isEmpty { return missing }
            let choices = options(for: q, in: content.questionnaire)
            guard Set(ids).count == ids.count, Set(ids).isSubset(of: Set(choices.map(\.id))),
                  q.kind != "single" || ids.count == 1 else { return "Проверьте выбранные варианты" }
            if choices.contains(where: { ids.contains($0.id) && $0.isExclusive == true }) && ids.count != 1 {
                return "Этот вариант нельзя сочетать с другими"
            }
            if choices.contains(where: { ids.contains($0.id) && $0.requiresCustomText == true }),
               (answer.fieldsValue?["custom"]?.textValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "Заполните собственный вариант"
            }
            return nil
        default: return "Этот тип вопроса пока не поддерживается"
        }
    }

    static func summary(for q: QuestionDefinition, in content: VisitContent) -> String {
        guard let answer = content.answers[q.id] else { return q.isRequired ? "Нет полного ответа" : "Необязательно" }
        if let problem = issue(for: q, in: content) { return problem.reason }
        switch answer {
        case .text(let text): return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Необязательно" : String(text.prefix(140))
        case .time(let minutes): return timeText(minutes)
        default:
            if q.kind == "employees" {
                let employee = EmployeeAnswer(value: answer)
                return employee.line.reportText(in: q) + (employee.mode == "two" ? " / " + employee.checkout.reportText(in: q) : "")
            }
            let ids = answer.choicesValue ?? []
            if ids.isEmpty { return "Необязательно" }
            return options(for: q, in: content.questionnaire).filter { ids.contains($0.id) }.map {
                $0.requiresCustomText == true ? (answer.fieldsValue?["custom"]?.textValue ?? "") : $0.label
            }.joined(separator: " / ")
        }
    }

    static func selecting(_ optionID: String, for q: QuestionDefinition, in content: VisitContent) -> AnswerValue {
        if q.kind == "single" {
            if let custom = content.answers[q.id]?.fieldsValue?["custom"] {
                return .fields(["selection": .choices([optionID]), "custom": custom])
            }
            return .choices([optionID])
        }
        let all = options(for: q, in: content.questionnaire)
        var ids = content.answers[q.id]?.choicesValue ?? []
        if ids.contains(optionID) { ids.removeAll { $0 == optionID } }
        else if all.first(where: { $0.id == optionID })?.isExclusive == true { ids = [optionID] }
        else {
            ids.removeAll { id in all.first(where: { $0.id == id })?.isExclusive == true }
            ids.append(optionID)
        }
        let ordered = all.map(\.id).filter { ids.contains($0) }
        let custom = content.answers[q.id]?.fieldsValue?["custom"]?.textValue ?? ""
        return .fields(["selection": .choices(ordered), "custom": .text(custom)])
    }

    static func generate(content: VisitContent, address: String) throws -> String {
        try content.validate()
        let problems = issues(in: content)
        guard problems.isEmpty else { throw ReportError.incomplete(problems) }
        let visible = visibleQuestions(in: content)
        let questions = visible.enumerated().sorted {
            let a = LegacyReportV1.resolved($0.element).reportOrder ?? $0.offset
            let b = LegacyReportV1.resolved($1.element).reportOrder ?? $1.offset
            return a == b ? $0.offset < $1.offset : a < b
        }.map { LegacyReportV1.resolved($0.element) }
        let employeeQuestion = questions.first { $0.kind == "employees" }
        let employee = EmployeeAnswer(value: employeeQuestion.flatMap { content.answers[$0.id] })
        let lineGender = employeeQuestion.flatMap { employee.line.resolvedGender(in: $0) }
        let checkoutGender = employeeQuestion.flatMap { employee.checkoutPerson.resolvedGender(in: $0) }
        let noneOnBoth = ["line_offers", "checkout_offers"].allSatisfy { role in
            guard let q = questions.first(where: { $0.reportRole == role }),
                  let ids = content.answers[q.id]?.choicesValue else { return false }
            return ids == ["none"]
        }
        var blocks: [String] = []
        for q in questions {
            guard let answer = content.answers[q.id] else { continue }
            let gender = q.reportRole == "line_offers" || q.reportRole == "line" ? lineGender : checkoutGender
            let prefix = gender == .female ? (q.reportPrefixFemale ?? q.reportPrefix) : gender == .male ? (q.reportPrefixMale ?? q.reportPrefix) : q.reportPrefix
            let block: String
            switch q.kind {
            case "employees":
                block = employee.line.reportText(in: q) + (employee.mode == "two" ? "/" + employee.checkout.reportText(in: q) : "")
            case "text":
                let text = (answer.textValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                block = text.isEmpty ? "" : prefix + text
            case "time":
                if case .time(let minutes) = answer { block = prefix + timeText(minutes) } else { block = "" }
            case "single", "multiple":
                let ids = answer.choicesValue ?? []
                if ids.isEmpty { continue }
                if (q.reportRole == "line_offers" || q.reportRole == "checkout_offers") && ids == ["none"] {
                    let none = options(for: q, in: content.questionnaire).first { $0.id == "none" }
                    let text = none.map { optionText($0, gender: gender) } ?? ""
                    if noneOnBoth && employee.mode == "one" {
                        block = q.reportRole == "line_offers" ? text : ""
                    } else {
                        block = (q.reportEmptyPrefix ?? "") + text
                    }
                } else {
                    let texts = options(for: q, in: content.questionnaire).filter { ids.contains($0.id) }.compactMap { option -> String? in
                        if option.omitsReport == true { return nil }
                        if option.requiresCustomText == true { return answer.fieldsValue?["custom"]?.textValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        return optionText(option, gender: gender)
                    }.filter { !$0.isEmpty }
                    block = texts.isEmpty ? "" : prefix + texts.joined(separator: "/")
                }
            default: block = ""
            }
            if !block.isEmpty { blocks.append(block) }
        }
        let header = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return header + (header.hasSuffix(".") ? "\n" : ".\n") + blocks.joined(separator: ", ")
    }

    static func timeText(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
    private static func optionText(_ option: AnswerOption, gender: GrammaticalGender?) -> String {
        if gender == .female, let text = option.reportTextFemale { return text }
        if gender == .male, let text = option.reportTextMale { return text }
        return option.reportText ?? option.label
    }
}
