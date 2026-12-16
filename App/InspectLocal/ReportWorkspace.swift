import Foundation
import Observation

@Observable @MainActor final class ReportWorkspace {
    let store: LocalStore
    let visit: RunVisitValue
    private let runDate: Date
    private(set) var isReadOnly: Bool
    private(set) var completion: CompletedReportValue?
    private(set) var content: VisitContent
    private(set) var saveError: String?
    private(set) var preparationIssues: [ReportIssue] = []
    private(set) var operationError: String?

    init(store: LocalStore, visit: RunVisitValue, readOnly: Bool = false) throws {
        self.store = store; self.visit = visit
        let run = try store.run(id: visit.runID)
        runDate = run.date
        completion = try store.completedReport(id: visit.id)
        let currentVisit = try store.runVisits(runID: run.id).first { $0.id == visit.id }
        guard let currentVisit else { throw RunError.missingVisit }
        isReadOnly = readOnly || run.state != .active || currentVisit.state == .completed || currentVisit.state == .skipped
        let saved = try store.visitContent(id: visit.id)
        content = currentVisit.state == .completed ? saved : (store.pendingReportEdits[visit.id] ?? saved)
        try content.validate()
        if !isReadOnly { try store.beginVisitReport(id: visit.id) }
        if store.pendingReportEdits[visit.id] != nil {
            saveError = "Есть несохранённые изменения. Введённые данные доступны в этой сессии; повторите сохранение."
        }
    }

    var date: Date { completion?.workDate ?? runDate }

    @discardableResult func complete() -> Bool {
        guard !isReadOnly else { return false }
        do {
            guard saveError == nil else { throw CompletionError.unsavedChanges }
            completion = try store.completeReport(id: visit.id)
            isReadOnly = true; operationError = nil
            return true
        } catch {
            operationError = (error as? LocalizedError)?.errorDescription ?? "Не удалось завершить отчёт. Текст сохранён; повторите попытку."
            return false
        }
    }

    var visibleQuestions: [QuestionDefinition] { ReportEngine.visibleQuestions(in: content) }
    var displayText: String { completion?.text ?? content.manualText ?? content.generatedText }
    var manualNeedsReview: Bool { content.manualNeedsReview == true }

    func updateAnswer(id: String, value: AnswerValue?) {
        guard !isReadOnly, content.questionnaire.questions.contains(where: { $0.id == id }) else { return }
        guard content.answers[id] != value else { return }
        content.answers[id] = value
        content.generatedText = ""
        if content.manualText != nil { content.manualNeedsReview = true }
        operationError = nil
        if !preparationIssues.isEmpty { preparationIssues = ReportEngine.issues(in: content) }
        save()
    }

    func prepare() -> Bool {
        guard !isReadOnly else { return !displayText.isEmpty }
        do {
            let generated = try ReportEngine.generate(content: content, address: visit.cafe.address)
            content.generatedText = generated
            preparationIssues = []; operationError = nil
            save()
            return true
        } catch ReportError.incomplete(let issues) {
            preparationIssues = issues; operationError = nil
        } catch {
            operationError = "Не удалось подготовить текст. Сохранённые ответы не изменены."
        }
        return false
    }

    func updateManualText(_ text: String) {
        guard !isReadOnly, text != displayText else { return }
        content.manualText = text
        operationError = nil
        content.manualNeedsReview = false
        save()
    }

    func confirmManualReview() {
        guard !isReadOnly, content.manualText != nil else { return }
        operationError = nil
        content.manualNeedsReview = false
        save()
    }

    func useGeneratedText() {
        guard !isReadOnly, !content.generatedText.isEmpty else { return }
        content.manualText = nil; content.manualNeedsReview = false
        save()
    }

    func save() {
        guard !isReadOnly else { return }
        store.pendingReportEdits[visit.id] = content
        do {
            try store.saveVisitContent(id: visit.id, answers: content.answers, generatedText: content.generatedText,
                manualText: content.manualText, manualNeedsReview: content.manualNeedsReview)
            store.pendingReportEdits.removeValue(forKey: visit.id)
            saveError = nil
        } catch {
            saveError = (error as? ReportError)?.errorDescription ?? (error as? RunError)?.errorDescription
                ?? "Не удалось сохранить изменения. Введённые данные остаются доступны в этой сессии. Проверьте свободное место и повторите попытку."
        }
    }
}
