import SwiftUI

struct TemplateEditorScreen: View {
    let store: LocalStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = QuestionnaireSnapshot(questions: [])
    @State private var baseline = QuestionnaireSnapshot(questions: [])
    @State private var originalData: Data?
    @State private var loaded = false
    @State private var error: String?
    @State private var saved = false
    @State private var discarding = false
    @State private var resetting = false
    private var dirty: Bool { draft != baseline }
    var body: some View {
        Group {
            if loaded {
                Form {
                    if let error { Section { Text(error).foregroundStyle(.red).accessibilityIdentifier("template-error") } }
                    if saved { Section { Text("Набор сохранён для новых посещений.").accessibilityIdentifier("template-saved") } }
                    Section {
                        Text("Изменения сначала попадают в черновик. Нажмите «Применить», чтобы использовать их для новых посещений. Начатые и завершённые посещения сохраняют свои вопросы и ответы.").font(.footnote).foregroundStyle(.secondary)
                        Button("Применить для новых посещений", action: apply).disabled(!dirty).accessibilityIdentifier("apply-template")
                    }
                    Section("Вопросы") {
                        ForEach(draft.questions) { question in
                            NavigationLink { TemplateQuestionEditor(question: question, snapshot: draft, commit: replace) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(question.title)
                                    Text(TemplateRules.kindTitle(question.kind) + (question.isRequired ? " · обязательный" : " · необязательный")).font(.caption).foregroundStyle(.secondary)
                                }
                            }.accessibilityIdentifier("template-question-" + question.id).deleteDisabled(question.kind == "employees")
                        }
                        .onMove { draft.questions.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { offsets in
                            for index in offsets.sorted(by: >) where draft.questions[index].kind != "employees" { draft.questions.remove(at: index) }
                        }
                        NavigationLink {
                            TemplateQuestionEditor(question: TemplateRules.newQuestion(in: draft), snapshot: draft, commit: replace)
                        } label: { Text("Добавить вопрос") }.accessibilityIdentifier("add-template-question")
                        Text("Перетаскивайте вопросы в режиме «Править». Порядок фраз в отчёте задаётся отдельно внутри вопроса. Специальный вопрос сотрудников сохраняется.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("Общие ответы") {
                        ForEach(draft.sharedChoices.indices, id: \.self) { index in
                            NavigationLink {
                                TemplateOptionsEditor(options: $draft.sharedChoices[index].options, employee: false, offers: draft.sharedChoices[index].id == "offers")
                            } label: { Text(draft.sharedChoices[index].id == "offers" ? "Предложения на линии и кассе" : "Общий список ответов") }
                                .accessibilityIdentifier("template-shared-" + draft.sharedChoices[index].id)
                        }
                        Text("Изменения общего списка отражаются во всех использующих его вопросах новых посещений.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Section {
                        NavigationLink("Предпросмотр набора") { TemplatePreview(snapshot: draft) }.accessibilityIdentifier("preview-template")
                        Button("Вернуть начальный набор", role: .destructive) { resetting = true }
                    }
                }
            } else if let error { ContentUnavailableView("Набор не открыт", systemImage: "exclamationmark.triangle", description: Text(error)) }
            else { ProgressView() }
        }
        .navigationTitle("Конструктор вопросов").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { if dirty { discarding = true } else { dismiss() } }.accessibilityIdentifier("close-template") }
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .interactiveDismissDisabled(dirty)
        .task {
            guard !loaded else { return }
            do { let value = try store.activeTemplate(); draft = value.snapshot; baseline = value.snapshot; originalData = value.data; loaded = true }
            catch { self.error = "Не удалось прочитать набор. Рабочие данные не изменены." }
        }
        .onChange(of: draft) { saved = false }
        .alert("Отменить изменения черновика?", isPresented: $discarding) {
            Button("Продолжить", role: .cancel) {}
            Button("Не сохранять", role: .destructive) { dismiss() }
        } message: { Text("Применённый набор и существующие посещения сохранятся.") }
        .alert("Вернуть начальный набор?", isPresented: $resetting) {
            Button("Отмена", role: .cancel) {}
            Button("Вернуть", role: .destructive) {
                do { draft = try .initial(); error = nil }
                catch { self.error = "Не удалось загрузить начальный набор." }
            }
        } message: { Text("Будет заменён только черновик. Для сохранения результата потребуется «Применить».") }
    }
    private func replace(_ question: QuestionDefinition) {
        if let index = draft.questions.firstIndex(where: { $0.id == question.id }) { draft.questions[index] = question }
        else { draft.questions.append(question) }
    }
    private func apply() {
        do {
            try store.saveActiveTemplate(draft, expectedData: originalData)
            let value = try store.activeTemplate(); originalData = value.data; baseline = draft; error = nil
            // onChange marks edits unsaved; this state is set after the explicit commit.
            saved = true
        } catch { self.error = (error as? TemplateValidationError)?.errorDescription ?? "Не удалось сохранить набор. Черновик оставлен на экране; повторите после проверки свободного места." }
    }
}

private struct TemplateQuestionEditor: View {
    @FocusState private var focusedField: String?
    @Environment(\.dismiss) private var dismiss
    @State private var question: QuestionDefinition
    let snapshot: QuestionnaireSnapshot
    let commit: (QuestionDefinition) -> Void
    @State private var order: String
    @State private var group: String
    @State private var source: String
    @State private var conditionOption: String
    @State private var error: String?
    init(question: QuestionDefinition, snapshot: QuestionnaireSnapshot, commit: @escaping (QuestionDefinition)->Void) {
        self.snapshot = snapshot; self.commit = commit
        _question = State(initialValue: question); _order = State(initialValue: String(question.reportOrder ?? 0))
        _group = State(initialValue: question.sharedChoicesID ?? "")
        _source = State(initialValue: question.visibleWhen?.questionID ?? "")
        _conditionOption = State(initialValue: question.visibleWhen?.optionID ?? "")
    }
    private var choices: Bool { question.kind == "single" || question.kind == "multiple" }
    private var sources: [QuestionDefinition] { snapshot.questions.filter { $0.id != question.id && ["single","multiple","employees"].contains($0.kind) } }
    private var conditionOptions: [AnswerOption] { snapshot.questions.first(where: { $0.id == source }).map { snapshot.options(for: $0) } ?? [] }
    var body: some View {
        Form {
            if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("question-template-error") }
            Section("Вопрос") {
                TextField("Подпись вопроса", text: $question.title, axis: .vertical).lineLimit(2...5).accessibilityIdentifier("template-question-title").focused($focusedField, equals: "title")
                if question.kind == "employees" { Text("Сотрудники · специальный вопрос") }
                else {
                    Picker("Тип", selection: $question.kind) { ForEach(TemplateRules.kinds, id: \.self) { Text(TemplateRules.kindTitle($0)).tag($0) } }
                        .accessibilityIdentifier("template-question-kind")
                }
                Toggle("Обязательный ответ", isOn: $question.isRequired)
                TextField("Порядок в тексте отчёта", text: $order).keyboardType(.numberPad).accessibilityIdentifier("template-report-order").focused($focusedField, equals: "order")
            }
            if choices {
                Section("Варианты") {
                    Picker("Список", selection: $group) {
                        Text("Собственные ответы").tag("")
                        ForEach(snapshot.sharedChoices, id: \.id) { Text($0.id == "offers" ? "Общий список предложений" : "Общий список").tag($0.id) }
                    }
                    if group.isEmpty {
                        NavigationLink("Редактировать ответы (\(question.options.count))") { TemplateOptionsEditor(options: $question.options, employee: false, offers: false) }
                    } else { Text("Общий список редактируется на главном экране конструктора.").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            if question.kind == "employees" {
                Section("Сотрудники") {
                    NavigationLink("Подписи одного/двух сотрудников") { TemplateOptionsEditor(options: $question.options, employee: false, offers: false, protected: ["one","two"]) }
                    NavigationLink("Описания сотрудников") {
                        TemplateOptionsEditor(options: Binding(get: { question.employeeDescriptions ?? [] }, set: { question.employeeDescriptions = $0 }), employee: true, offers: false, protected: ["name"])
                    }
                }
            }
            if question.kind != "employees" {
            Section("Фразы отчёта") {
                TextField("Префикс перед ответом", text: $question.reportPrefix, axis: .vertical).lineLimit(2...4).accessibilityIdentifier("template-prefix").focused($focusedField, equals: "prefix")
                TextField("Префикс для девушки", text: optional(\.reportPrefixFemale), axis: .vertical).lineLimit(2...4).focused($focusedField, equals: "female")
                TextField("Префикс для парня", text: optional(\.reportPrefixMale), axis: .vertical).lineLimit(2...4).focused($focusedField, equals: "male")
                if question.reportRole == "line_offers" || question.reportRole == "checkout_offers" {
                    TextField("Префикс для «Ничего»", text: optional(\.reportEmptyPrefix), axis: .vertical).focused($focusedField, equals: "empty")
                }
                Text("Пустые варианты по роду используют общий префикс. Пробелы и переносы в фразах сохраняются.").font(.footnote).foregroundStyle(.secondary)
            }
            }
            Section("Показывать вопрос") {
                Picker("Условие", selection: $source) {
                    Text("Всегда").tag("")
                    if !source.isEmpty && !sources.contains(where: { $0.id == source }) { Text("Удалённый вопрос — измените условие").tag(source) }
                    ForEach(sources) { Text("После ответа: " + $0.title).tag($0.id) }
                }
                if !source.isEmpty {
                    Picker("Ответ", selection: $conditionOption) {
                        Text("Выберите вариант").tag("")
                        if !conditionOption.isEmpty && !conditionOptions.contains(where: { $0.id == conditionOption }) { Text("Удалённый ответ — выберите другой").tag(conditionOption) }
                        ForEach(conditionOptions) { Text($0.label).tag($0.id) }
                    }
                }
            }
        }
        .navigationTitle("Настройка вопроса").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .interactiveDismissDisabled()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Готово", action: done).accessibilityIdentifier("save-template-question") }
            if focusedField != nil {
                ToolbarItem(placement: .topBarTrailing) { KeyboardDismissButton { focusedField = nil } }
            }
        }
        .onChange(of: source) { conditionOption = "" }
    }
    private func optional(_ key: WritableKeyPath<QuestionDefinition,String?>) -> Binding<String> {
        Binding(get: { question[keyPath: key] ?? "" }, set: { question[keyPath: key] = $0.isEmpty ? nil : $0 })
    }
    private func done() {
        guard !question.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { error = "Введите подпись вопроса."; return }
        guard let value = Int(order), (0...1_000_000).contains(value) else { error = "Порядок должен быть числом от 0 до 1 000 000."; return }
        var result = question; result.reportOrder = value
        if choices { result.sharedChoicesID = group.isEmpty ? nil : group; if !group.isEmpty { result.options = [] } }
        else if question.kind != "employees" { result.sharedChoicesID = nil; result.options = [] }
        if source.isEmpty { result.visibleWhen = nil }
        else {
            guard conditionOptions.contains(where: { $0.id == conditionOption }) else { error = "Выберите существующий ответ для условия."; return }
            result.visibleWhen = VisibilityCondition(questionID: source, optionID: conditionOption)
        }
        commit(result); dismiss()
    }
}

private struct TemplateOptionsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var options: [AnswerOption]
    let employee: Bool
    let offers: Bool
    var protected: Set<String> = []
    var body: some View {
        List {
            ForEach(options) { option in
                NavigationLink { TemplateOptionEditor(option: option, employee: employee, offers: offers, labelsOnly: protected == ["one","two"], commit: replace) } label: {
                    VStack(alignment: .leading, spacing: 4) { Text(option.label); if let text = option.reportText { Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(2) } }
                }.accessibilityIdentifier("template-option-" + option.id).deleteDisabled(protected.contains(option.id) || (offers && option.id == "none"))
            }
            .onMove { options.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { offsets in for index in offsets.sorted(by: >) where !protected.contains(options[index].id) && !(offers && options[index].id == "none") { options.remove(at: index) } }
            if protected != ["one","two"] {
                NavigationLink("Добавить вариант") {
                    TemplateOptionEditor(option: AnswerOption(id: UUID().uuidString, label: ""), employee: employee, offers: offers, commit: replace)
                }.accessibilityIdentifier("add-template-option")
            }
        }
        .navigationTitle(employee ? "Описания сотрудников" : "Варианты ответов").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Назад") { dismiss() }.accessibilityIdentifier("template-options-back") }
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .interactiveDismissDisabled()
    }
    private func replace(_ option: AnswerOption) {
        if let index = options.firstIndex(where: { $0.id == option.id }) { options[index] = option }
        else { options.append(option) }
    }
}

private struct TemplateOptionEditor: View {
    @FocusState private var focusedField: String?
    @Environment(\.dismiss) private var dismiss
    @State private var option: AnswerOption
    let employee: Bool
    let offers: Bool
    let commit: (AnswerOption)->Void
    let labelsOnly: Bool
    @State private var error: String?
    init(option: AnswerOption, employee: Bool, offers: Bool, labelsOnly: Bool = false, commit: @escaping (AnswerOption)->Void) {
        self.employee = employee; self.offers = offers; self.labelsOnly = labelsOnly; self.commit = commit
        var value = option
        if offers { if value.isExclusive == nil && value.id == "none" { value.isExclusive = true }; if value.requiresCustomText == nil && value.id == "other" { value.requiresCustomText = true } }
        _option = State(initialValue: value)
    }
    var body: some View {
        Form {
            if let error { Text(error).foregroundStyle(.red) }
            Section {
                TextField("Подпись ответа", text: $option.label, axis: .vertical).lineLimit(2...4).accessibilityIdentifier("template-option-label").focused($focusedField, equals: "label")
                if !labelsOnly {
                TextField("Фраза отчёта", text: text(\.reportText), axis: .vertical).lineLimit(2...4).accessibilityIdentifier("template-option-phrase").focused($focusedField, equals: "phrase")
                TextField("Фраза для девушки", text: text(\.reportTextFemale), axis: .vertical).lineLimit(2...4).focused($focusedField, equals: "female")
                TextField("Фраза для парня", text: text(\.reportTextMale), axis: .vertical).lineLimit(2...4).focused($focusedField, equals: "male")
                Text("Пустая общая фраза использует подпись ответа; пустая фраза по роду — общую.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if employee {
                Section {
                    Picker("Род описания", selection: text(\.gender)) { Text("Выбрать в отчёте").tag(""); Text("Девушка").tag("female"); Text("Парень").tag("male") }
                }
            } else if !labelsOnly {
                Section {
                    Toggle("Не включать в текст", isOn: flag(\.omitsReport))
                    Toggle("Исключает остальные варианты", isOn: flag(\.isExclusive)).disabled(offers && option.id == "none")
                    Toggle("Собственный текст при выборе", isOn: flag(\.requiresCustomText))
                }
            }
        }
        .navigationTitle("Настройка ответа").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .interactiveDismissDisabled()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Готово") {
                guard !option.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { error = "Введите подпись ответа."; return }
                commit(option); dismiss()
            }.accessibilityIdentifier("save-template-option") }
            if focusedField != nil {
                ToolbarItem(placement: .topBarTrailing) { KeyboardDismissButton { focusedField = nil } }
            }
        }
    }
    private func text(_ key: WritableKeyPath<AnswerOption,String?>) -> Binding<String> {
        Binding(get: { option[keyPath: key] ?? "" }, set: { option[keyPath: key] = $0.isEmpty ? nil : $0 })
    }
    private func flag(_ key: WritableKeyPath<AnswerOption,Bool?>) -> Binding<Bool> {
        Binding(get: { option[keyPath: key] ?? false }, set: { option[keyPath: key] = $0 })
    }
}

private struct TemplatePreview: View {
    let snapshot: QuestionnaireSnapshot
    var body: some View {
        List {
            ForEach(snapshot.questions) { question in
                Section(question.title) {
                    Text(TemplateRules.kindTitle(question.kind) + (question.isRequired ? " · обязательный" : ""))
                    if let condition = question.visibleWhen {
                        let source = snapshot.questions.first { $0.id == condition.questionID }
                        Text("После: " + (source?.title ?? "Удалённый вопрос") + " → " + (source.flatMap { snapshot.options(for: $0).first { $0.id == condition.optionID } }?.label ?? "Удалённый ответ")).font(.footnote)
                    }
                    ForEach(snapshot.options(for: question)) { Text($0.label) }
                    Text("Позиция фразы: \(question.reportOrder ?? 0)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }.navigationTitle("Предпросмотр").navigationBarTitleDisplayMode(.inline).interactiveDismissDisabled()
    }
}
