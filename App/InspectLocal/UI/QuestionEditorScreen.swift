import SwiftUI

struct QuestionEditorScreen: View {
    let model: ReportWorkspace
    let questionID: String
    @FocusState private var focusedField: String?
    @State private var choosingTime = false
    @State private var showingOffers = false
    @Environment(\.dismiss) private var dismiss

    private var question: QuestionDefinition? { model.content.questionnaire.questions.first { $0.id == questionID } }
    private var number: Int { (model.content.questionnaire.questions.firstIndex { $0.id == questionID } ?? 0) + 1 }
    private func isOfferQuestion(_ question: QuestionDefinition) -> Bool {
        question.kind == "multiple" && ["line_offers", "checkout_offers"].contains(LegacyReportV1.resolved(question).reportRole ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let question {
                    questionCard(question)
                    ForEach(ReportQuestionLayout.children(of: questionID, in: model.content)) { child in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(child.title).font(.headline)
                            choices(child).disabled(model.isReadOnly)
                        }.reportCard()
                    }
                    if model.saveError != nil { ReportSaveError(model: model).reportCard() }
                    if !model.isReadOnly {
                        Button("Очистить ответ", role: .destructive) {
                            focusedField = nil
                            model.updateAnswer(id: questionID, value: nil)
                        }
                        .frame(minHeight: 44)
                        .disabled(model.content.answers[questionID] == nil)
                    }
                }
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .defaultScrollAnchor(.bottom, for: .alignment)
        .background(Color(uiColor: .systemGroupedBackground))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let question, isOfferQuestion(question), !model.isReadOnly {
                offerChoicesButton(question)
                    .reportCard()
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Вопрос \(number)").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if focusedField != nil {
                ToolbarItem(placement: .topBarTrailing) { KeyboardDismissButton { focusedField = nil } }
            }
        }
        .onAppear(perform: focusEntry)
        .onChange(of: showingOffers) { if !showingOffers { focusEntry() } }
        .navigationDestination(isPresented: $showingOffers) {
            if let question { OfferChoicesScreen(model: model, question: question) }
        }
        .sheet(isPresented: $choosingTime, onDismiss: {
            if question?.kind == "time" { dismiss() }
        }) {
            TimeAnswerPicker(minutes: timeMinutes) { minutes in
                model.updateAnswer(id: questionID, value: .time(minutes: minutes))
            }.presentationDetents([.medium])
        }
    }

    private func questionCard(_ question: QuestionDefinition) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(question.title).font(.headline)
            Group {
                switch question.kind {
                case "employees": EmployeeAnswerEditor(model: model, question: question, focus: $focusedField)
                case "single": choices(question)
                case "multiple":
                    if isOfferQuestion(question) {
                        offerEntry(question)
                        if model.isReadOnly { offerChoicesButton(question) }
                    } else { choices(question) }
                case "text":
                    TextField("Ваш ответ", text: Binding(get: { model.content.answers[questionID]?.textValue ?? "" }, set: {
                        model.updateAnswer(id: questionID, value: .text($0))
                    }), axis: .vertical).lineLimit(3...10).focused($focusedField, equals: "text")
                        .reportInputSurface().accessibilityIdentifier("text-answer-" + questionID)
                case "time":
                    Text(timeMinutes.map(ReportEngine.timeText) ?? "Время не выбрано")
                    if !model.isReadOnly {
                        Button("Выбрать время") { choosingTime = true }.accessibilityIdentifier("choose-report-time")
                    }
                default: Text("Этот тип вопроса пока не поддерживается.").foregroundStyle(.red)
                }
            }.disabled(model.isReadOnly)
        }.reportCard()
    }

    private func focusEntry() {
        guard let question, !model.isReadOnly else { return }
        if question.kind == "time" { choosingTime = true }
        else if isOfferQuestion(question) {
            Task { @MainActor in await Task.yield(); focusedField = "custom-" + question.id }
        }
    }
    private var timeMinutes: Int? {
        if case .time(let minutes)? = model.content.answers[questionID] { minutes } else { nil }
    }
    private func select(_ option: AnswerOption, for question: QuestionDefinition) {
        model.updateAnswer(id: question.id, value: ReportEngine.selecting(option.id, for: question, in: model.content))
        if option.requiresCustomText == true { focusedField = "custom-" + question.id }
        else if option.isExclusive == true { focusedField = nil }
    }
    @ViewBuilder private func choices(_ question: QuestionDefinition) -> some View {
        let options = ReportEngine.options(for: question, in: model.content.questionnaire)
        ReportOptionGrid(model: model, question: question, options: options) { select($0, for: question) }
        if options.contains(where: { model.content.answers[question.id]?.choicesValue?.contains($0.id) == true && $0.requiresCustomText == true }) {
            customInput(question, compact: false)
        }
    }
    @ViewBuilder private func offerEntry(_ question: QuestionDefinition) -> some View {
        let options = ReportEngine.options(for: question, in: model.content.questionnaire)
        let primary = options.filter { $0.isExclusive == true || $0.requiresCustomText == true }
        ReportOptionGrid(model: model, question: question, options: primary) { select($0, for: question) }
        if options.contains(where: { $0.requiresCustomText == true }) { customInput(question, compact: true) }
    }
    private func offerChoicesButton(_ question: QuestionDefinition) -> some View {
        let selected = ReportEngine.options(for: question, in: model.content.questionnaire).filter {
            $0.isExclusive != true && $0.requiresCustomText != true && model.content.answers[question.id]?.choicesValue?.contains($0.id) == true
        }
        return Button {
            focusedField = nil; showingOffers = true
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Предложения")
                    Text(selected.isEmpty ? "Выбрать из списка" : selected.map(\.label).joined(separator: ", "))
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("open-offer-choices-" + question.id)
    }
    private func customInput(_ question: QuestionDefinition, compact: Bool) -> some View {
        ReportCustomAnswerInput(model: model, question: question, focus: $focusedField, compact: compact).id(question.id)
    }
}

private struct ReportCustomAnswerInput: View {
    let model: ReportWorkspace
    let question: QuestionDefinition
    let focus: FocusState<String?>.Binding
    let compact: Bool
    @State private var draft: String

    init(model: ReportWorkspace, question: QuestionDefinition, focus: FocusState<String?>.Binding, compact: Bool) {
        self.model = model; self.question = question; self.focus = focus; self.compact = compact
        _draft = State(initialValue: model.content.answers[question.id]?.fieldsValue?["custom"]?.textValue ?? "")
    }
    var body: some View {
        TextField("Собственное предложение", text: Binding(get: { draft }, set: { text in
            draft = text; saveDraft(text)
        }), axis: .vertical)
            .lineLimit(compact ? 2...2 : 3...6).textInputAutocapitalization(.never).autocorrectionDisabled()
            .focused(focus, equals: "custom-" + question.id).reportInputSurface(minHeight: compact ? 0 : 100)
            .accessibilityIdentifier("custom-answer-" + question.id)
            .onChange(of: model.content.answers[question.id]?.fieldsValue?["custom"]?.textValue ?? "") { _, saved in
                if focus.wrappedValue != "custom-" + question.id, saved != draft { draft = saved }
            }
    }
    private func saveDraft(_ text: String) {
        var answer = model.content.answers[question.id]
        // Opening/focusing an empty field does not create or replace an answer.
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let other = ReportEngine.options(for: question, in: model.content.questionnaire).first(where: { $0.requiresCustomText == true }),
           answer?.choicesValue?.contains(other.id) != true {
            answer = ReportEngine.selecting(other.id, for: question, in: model.content)
        }
        var fields = answer?.fieldsValue ?? ["selection": .choices(answer?.choicesValue ?? [])]
        fields["custom"] = .text(text)
        model.updateAnswer(id: question.id, value: .fields(fields))
    }
}

struct ReportOptionGrid: View {
    let model: ReportWorkspace
    let question: QuestionDefinition
    let options: [AnswerOption]
    let onSelect: (AnswerOption) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
            ForEach(options) { option in
                ReportAnswerButton(title: option.label, selected: model.content.answers[question.id]?.choicesValue?.contains(option.id) == true,
                    identifier: "answer-" + question.id + "-" + option.id) { onSelect(option) }
            }
        }.padding(.vertical, 5)
    }
}

private struct OfferChoicesScreen: View {
    let model: ReportWorkspace
    let question: QuestionDefinition
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(question.title).font(.headline)
                    let options = ReportEngine.options(for: question, in: model.content.questionnaire)
                        .filter { $0.isExclusive != true && $0.requiresCustomText != true }
                    ReportOptionGrid(model: model, question: question, options: options) { option in
                        model.updateAnswer(id: question.id, value: ReportEngine.selecting(option.id, for: question, in: model.content))
                    }.disabled(model.isReadOnly)
                }.reportCard()
                if model.saveError != nil { ReportSaveError(model: model).reportCard() }
                Button("Вернуться к ответу") { dismiss() }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("return-from-offer-choices")
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .defaultScrollAnchor(.bottom, for: .alignment)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Предложения").navigationBarTitleDisplayMode(.inline)
    }
}
