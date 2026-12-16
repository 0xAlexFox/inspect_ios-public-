import SwiftUI

struct FinanceEditorScreen: View {
    let store: LocalStore
    let entry: FinanceEntryValue
    @Environment(\.dismiss) private var dismiss
    @State private var kind: FinanceKind
    @State private var date: Date
    @State private var amount: String
    @State private var work: String
    @State private var reimbursement: String
    @State private var advance: String
    @State private var openingP: String
    @State private var openingW: String
    @State private var runID: UUID?
    @State private var visitID: UUID?
    @State private var note: String
    @State private var reason = ""
    private enum Field: Hashable { case openingP, openingW, amount, work, reimbursement, advance, note, reason }
    @FocusState private var focusedField: Field?
    @State private var recent: [InspectionRunValue] = []
    @State private var selectedRunTitle = ""
    @State private var visits: [RunVisitValue] = []
    @State private var error: String?
    @State private var saving = false
    @State private var task: Task<Void,Never>?
    init(store: LocalStore, entry: FinanceEntryValue) {
        self.store = store; self.entry = entry
        let op = entry.operation
        _kind = State(initialValue: op.kind); _date = State(initialValue: op.date)
        _amount = State(initialValue: entry.version == 0 ? "" : Money.input(op.amount))
        _work = State(initialValue: Money.input(op.work)); _reimbursement = State(initialValue: Money.input(op.reimbursement))
        _advance = State(initialValue: Money.input(op.advance)); _openingP = State(initialValue: Money.input(op.openingP)); _openingW = State(initialValue: Money.input(op.openingW))
        _runID = State(initialValue: op.runID); _visitID = State(initialValue: op.visitID); _note = State(initialValue: op.note)
    }
    var body: some View {
        Form {
            if let error { Section { Text(error).foregroundStyle(.red).accessibilityIdentifier("finance-editor-error") } }
            if saving { Section { ProgressView("Сохраняем запись…"); Button("Отменить сохранение") { task?.cancel() } } }
            Group {
                if kind == .opening {
                    Section("Начальные остатки") {
                        Text("Остатки относятся к началу всего журнала. Их можно исправлять после начала работы; каждое исправление сохраняется в истории.").font(.footnote).foregroundStyle(.secondary)
                        TextField("P · Подотчёт, ₽", text: $openingP).keyboardType(.numbersAndPunctuation).focused($focusedField, equals: .openingP).accessibilityIdentifier("finance-opening-p")
                        TextField("W · Начислено, ₽", text: $openingW).keyboardType(.numbersAndPunctuation).focused($focusedField, equals: .openingW).accessibilityIdentifier("finance-opening-w")
                    }
                } else {
                    Section("Операция") {
                        Picker("Тип", selection: $kind) {
                            ForEach(FinanceKind.allCases.filter { $0 != .opening }) { Text($0.title).tag($0) }
                        }.disabled(entry.version > 0).accessibilityIdentifier("finance-kind")
                        DatePicker("Дата по Москве", selection: $date, displayedComponents: .date)
                        TextField("Сумма, ₽", text: $amount).keyboardType(.decimalPad).focused($focusedField, equals: .amount).accessibilityIdentifier("finance-amount")
                        if kind == .payment {
                            TextField("За работу, ₽", text: $work).keyboardType(.decimalPad).focused($focusedField, equals: .work).accessibilityIdentifier("finance-work")
                            TextField("Возмещение покупок, ₽", text: $reimbursement).keyboardType(.decimalPad).focused($focusedField, equals: .reimbursement).accessibilityIdentifier("finance-reimbursement")
                            TextField("Аванс на покупки, ₽", text: $advance).keyboardType(.decimalPad).focused($focusedField, equals: .advance).accessibilityIdentifier("finance-advance")
                            Text("Три части должны в сумме равняться полученной выплате.").font(.footnote).foregroundStyle(.secondary)
                        }
                        if entry.operation.cancelled { Text("Операция будет отменена и перестанет влиять на остатки.").foregroundStyle(.orange) }
                    }
                    if kind.needsRun {
                        Section("Выезд") {
                            if runID != nil {
                                Text(selectedRunTitle)
                                    .accessibilityIdentifier("finance-selected-run")
                            } else { Text("Выберите выезд").foregroundStyle(.secondary) }
                            ForEach(recent) { run in
                                Button {
                                    runID = run.id
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading) { Text(WorkDate.title(run.date)); Text("Выезд · " + run.id.uuidString.prefix(6) + " · точек: \(run.visitCount)").font(.caption) }
                                        Spacer(); if runID == run.id { Image(systemName: "checkmark") }
                                    }
                                }.accessibilityIdentifier("finance-pick-run-" + run.id.uuidString)
                            }
                            NavigationLink("Полный список и поиск") { FinanceRunPicker(store: store, selected: $runID) }
                                .accessibilityIdentifier("finance-all-runs")
                            if kind == .expense, runID != nil {
                                Picker("Точка (необязательно)", selection: $visitID) {
                                    Text("Без точки").tag(UUID?.none)
                                    ForEach(visits) { Text($0.cafe.address).tag(Optional($0.id)) }
                                }
                            }
                        }
                    }
                }
                Section {
                    TextField("Комментарий", text: $note, axis: .vertical).lineLimit(2...5).focused($focusedField, equals: .note).accessibilityIdentifier("finance-note")
                    if entry.version > 0 {
                        TextField("Причина исправления / отмены", text: $reason, axis: .vertical).lineLimit(2...4).focused($focusedField, equals: .reason).accessibilityIdentifier("finance-reason")
                    }
                }
                Section {
                    Button(entry.version == 0 ? "Добавить" : "Сохранить изменение", action: save).accessibilityIdentifier("save-finance")
                }
            }.disabled(saving)
        }
        .navigationTitle(kind == .opening ? "Начальные остатки" : entry.version == 0 ? "Новая операция" : "Исправление")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.timeZone, WorkDate.timeZone).environment(\.locale, Locale(identifier: "ru_RU"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { task?.cancel(); if !saving { dismiss() } } }
            if focusedField != nil {
                ToolbarItem(placement: .topBarTrailing) { KeyboardDismissButton { focusedField = nil } }
            }
        }
        .interactiveDismissDisabled(saving)
        .onAppear { do { recent = try store.runs(limit: 5); try loadVisits() } catch { self.error = "Не удалось прочитать выезды." } }
        .onChange(of: runID) { visitID = nil; do { try loadVisits() } catch { self.error = "Не удалось прочитать точки выезда." } }
        .onChange(of: kind) { runID = nil; visitID = nil }
    }
    private func loadVisits() throws {
        visits = try runID.map { try store.runVisits(runID: $0) } ?? []
        selectedRunTitle = try runID.map { let run = try store.run(id: $0); return WorkDate.title(run.date) + " · " + run.id.uuidString.prefix(6) } ?? ""
    }
    private func save() {
        guard !saving else { return }
        do {
            var op = entry.operation; op.kind = kind; op.date = WorkDate.day(date); op.note = note
            if kind == .opening {
                op.openingP = try Money.parse(openingP, signed: true); op.openingW = try Money.parse(openingW, signed: true)
            } else {
                op.amount = try Money.parse(amount); op.runID = kind.needsRun ? runID : nil; op.visitID = kind == .expense ? visitID : nil
                if kind == .payment {
                    op.work = try Money.parse(work.isEmpty ? "0" : work)
                    op.reimbursement = try Money.parse(reimbursement.isEmpty ? "0" : reimbursement)
                    op.advance = try Money.parse(advance.isEmpty ? "0" : advance)
                }
            }
            try op.validate()
            saving = true; error = nil
            task = Task { @MainActor in
                do {
                    try await store.saveFinance(op, expectedVersion: entry.version == 0 ? nil : entry.version, reason: entry.version == 0 ? "Создание записи" : reason)
                    saving = false; task = nil; dismiss()
                } catch {
                    saving = false; task = nil
                    self.error = error is CancellationError ? "Сохранение отменено." : (error as? LocalizedError)?.errorDescription ?? "Не удалось сохранить запись. Введённые данные оставлены на экране."
                }
            }
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? "Проверьте введённые данные." }
    }
}

private struct FinanceRunPicker: View {
    let store: LocalStore
    @Binding var selected: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var rows: [InspectionRunValue] = []
    @State private var limit = 50
    @State private var error: String?
    var body: some View {
        List {
            Section { Text("Поиск по адресу, названию точки или дате: ГГГГ-ММ-ДД / ДД.ММ.ГГГГ.").font(.footnote) }
            if let error { Text(error).foregroundStyle(.red) }
            ForEach(rows) { run in
                Button { selected = run.id; dismiss() } label: {
                    VStack(alignment: .leading) { Text(WorkDate.title(run.date)); Text("Выезд · " + run.id.uuidString.prefix(6) + " · точек: \(run.visitCount)").font(.caption) }
                }.accessibilityIdentifier("finance-search-run-" + run.id.uuidString)
            }
            if rows.isEmpty && error == nil { Text("Выезды не найдены") }
            if rows.count == limit { Button("Показать ещё") { limit += 50 } }
        }.navigationTitle("Выбор выезда").searchable(text: $search, prompt: "Дата или адрес")
        .task(id: search + String(limit)) {
            do { try await Task.sleep(for: .milliseconds(150)); rows = try await store.financeRunChoices(search: search, limit: limit); error = nil }
            catch is CancellationError {} catch { self.error = "Не удалось найти выезды." }
        }
    }
}
