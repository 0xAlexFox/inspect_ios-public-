import SwiftUI

struct ReportScreen: View {
    let store: LocalStore
    let visit: RunVisitValue
    let readOnly: Bool
    let onCompleted: () -> Void
    @State private var model: ReportWorkspace?
    @State private var loadError: String?
    @State private var questionID: String?
    @State private var showingPreview = false
    @State private var timeQuestion: QuestionDefinition?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) { reportCards }
                .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .defaultScrollAnchor(.bottom, for: .alignment)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Отчёт").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Предпросмотр", action: prepare)
                    .disabled(model == nil || (model?.isReadOnly == true && model?.displayText.isEmpty == true))
                    .accessibilityIdentifier("prepare-report")
            }
        }
        .onAppear { if model == nil { open() } }
        .navigationDestination(item: $questionID) { id in
            if let model { QuestionEditorScreen(model: model, questionID: id) }
        }
        .navigationDestination(isPresented: $showingPreview) { if let model { ReportPreviewScreen(model: model, onCompleted: onCompleted) } }
        .sheet(item: $timeQuestion) { question in
            TimeAnswerPicker(minutes: {
                if case .time(let minutes)? = model?.content.answers[question.id] { return minutes }
                return nil
            }()) { minutes in model?.updateAnswer(id: question.id, value: .time(minutes: minutes)) }
                .presentationDetents([.medium])
        }
    }

    @ViewBuilder private var reportCards: some View {
        if let model {
            VStack(alignment: .leading, spacing: 10) {
                Text(visit.cafe.address).font(.headline)
                Text(WorkDate.title(model.date)).font(.subheadline).foregroundStyle(.secondary)
                if model.saveError != nil { ReportSaveError(model: model) }
                if model.isReadOnly && model.displayText.isEmpty {
                    Text("Текст ещё не подготовлен. Для продолжения верните точку в работу.").font(.footnote).foregroundStyle(.secondary)
                }
            }.reportCard()
            if !model.preparationIssues.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Нужно заполнить").font(.headline)
                    ForEach(ReportQuestionLayout.overviewIssues(model.preparationIssues, in: model.content)) { issue in
                        Button { editQuestion(issue.id) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(issue.title)
                                if issue.reason != "Нет полного ответа" {
                                    Text(issue.reason).font(.footnote).foregroundStyle(.secondary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8).contentShape(Rectangle())
                        }.accessibilityIdentifier("missing-" + issue.id)
                    }
                }.reportCard()
            }
            ForEach(ReportQuestionLayout.overview(in: model.content)) { question in
                let answerComplete = ReportEngine.isComplete(question, in: model.content)
                let complete = answerComplete
                    && ReportQuestionLayout.children(of: question.id, in: model.content).allSatisfy { ReportEngine.isComplete($0, in: model.content) }
                Button { editQuestion(question.id) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: complete ? "checkmark.circle.fill" : "circle")
                        VStack(alignment: .leading, spacing: 8) {
                            let number = (model.content.questionnaire.questions.firstIndex { $0.id == question.id } ?? 0) + 1
                            Text("\(number). " + question.title).font(.headline).foregroundStyle(.primary)
                            let summary = ReportEngine.summary(for: question, in: model.content)
                            if answerComplete || summary != "Нет полного ответа" {
                                Text(summary).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("question-" + question.id)
                .background(complete ? Color.reportCompletedBackground : Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16))
            }
            VStack(alignment: .leading, spacing: 8) {
                Button("Предпросмотр", action: prepare).disabled(model.isReadOnly && model.displayText.isEmpty)
                    .accessibilityIdentifier("prepare-report-bottom")
                if let error = model.operationError { Text(error).foregroundStyle(.red) }
            }.reportCard()
        } else if let loadError {
            VStack(alignment: .leading, spacing: 8) {
                Text(loadError).foregroundStyle(.red)
                Button("Повторить", action: open)
            }.reportCard()
        } else { ProgressView("Открываем отчёт…") }
    }
    private func editQuestion(_ id: String) {
        guard let model else { return }
        let target = ReportQuestionLayout.screenID(for: id, in: model.content.questionnaire)
        if !model.isReadOnly, let question = model.content.questionnaire.questions.first(where: { $0.id == target }), question.kind == "time" {
            timeQuestion = question
        } else { questionID = target }
    }
    private func open() {
        do { model = try ReportWorkspace(store: store, visit: visit, readOnly: readOnly); loadError = nil }
        catch { loadError = (error as? LocalizedError)?.errorDescription ?? "Не удалось открыть отчёт. Данные не удалены." }
    }
    private func prepare() {
        if model?.prepare() == true { showingPreview = true }
    }
}
