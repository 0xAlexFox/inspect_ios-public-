import SwiftUI

private enum FinancePeriod: String, CaseIterable, Identifiable { case day = "День", month = "Месяц", period = "Период"; var id: String { rawValue } }

struct FinanceScreen: View {
    let workspace: AppWorkspace
    @State private var period = FinancePeriod.day
    @State private var start = WorkDate.day(.now)
    @State private var end = WorkDate.day(.now)
    @State private var report: FinanceReport?
    @State private var entries: [FinanceEntryValue] = []
    @State private var limit = 50
    @State private var refresh = UUID()
    @State private var editing: FinanceEntryValue?
    @State private var error: String?
    private var store: LocalStore { workspace.store }
    private var query: String { period.rawValue + String(start.timeIntervalSince1970) + String(end.timeIntervalSince1970) + String(limit) + refresh.uuidString }
    private func range() throws -> FinanceRange {
        if period == .month {
            guard let month = WorkDate.calendar.dateInterval(of: .month, for: start) else { throw FinanceError.invalid }
            return try FinanceRange(from: month.start, through: month.end.addingTimeInterval(-1))
        }
        return try FinanceRange(from: start, through: period == .day ? start : end)
    }
    var body: some View {
        List {
            if let error { Section { Text(error).foregroundStyle(.red); Button("Повторить") { refresh = UUID() } } }
            Section("Итог по всем операциям") {
                if let report {
                    FinanceBalanceRows(value: report.all)
                    if let debt = try? report.all.debt {
                        Text(debt > 0 ? "Работодатель должен работнику" : debt < 0 ? "Работник должен работодателю" : "Взаимный долг закрыт").font(.headline)
                        Text(Money.title(debt < 0 ? -Decimal(debt) : Decimal(debt))).font(.title2).accessibilityIdentifier("finance-debt")
                    }
                    Text("Включает все сохранённые операции, в том числе будущие. Начислений за отчёт автоматически нет.").font(.footnote).foregroundStyle(.secondary)
                } else if error == nil { ProgressView() }
            }
            Section {
                Button("Добавить операцию") { editing = FinanceEntryValue(operation: FinanceOperation(), version: 0) }.accessibilityIdentifier("add-finance")
                Button("Начальные остатки") {
                    do { editing = try store.financeEntry(FinanceOperation.openingID) ?? FinanceEntryValue(operation: FinanceOperation(id: FinanceOperation.openingID, kind: .opening), version: 0) }
                    catch { self.error = "Не удалось прочитать начальные остатки." }
                }.accessibilityIdentifier("opening-finance")
            }
            Section("Журнал финансов") {
                Picker("Период", selection: $period) { ForEach(FinancePeriod.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                DatePicker(period == .period ? "С" : "Дата", selection: $start, displayedComponents: .date)
                if period == .period { DatePicker("По", selection: $end, displayedComponents: .date) }
                if let report {
                    DisclosureGroup("Отчёт периода") {
                        Text("На начало").font(.headline); FinanceBalanceRows(value: report.before)
                        Text("Изменение").font(.headline); FinanceBalanceRows(value: report.movement)
                        Text("На конец").font(.headline); FinanceBalanceRows(value: report.closing)
                        Text("Действующих операций: \(report.operations), отменённых: \(report.cancelled).")
                    }.accessibilityIdentifier("finance-period-report")
                }
                Button("Экспорт Excel (.xlsx)") { export(.xlsx) }.accessibilityIdentifier("export-finance-xlsx").disabled(workspace.hasStorageWork)
                Button("Экспорт CSV") { export(.csv) }.accessibilityIdentifier("export-finance-csv").disabled(workspace.hasStorageWork)
            }
            Section("Операции периода") {
                if entries.isEmpty && error == nil { Text("Операций пока нет").foregroundStyle(.secondary) }
                ForEach(entries) { entry in
                    NavigationLink { FinanceDetailScreen(workspace: workspace, id: entry.id) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.operation.kind.title)
                            Text(Money.title(entry.operation.amount)).font(.headline)
                            Text(WorkDate.title(entry.operation.date)).font(.caption).foregroundStyle(.secondary)
                            if entry.operation.cancelled { Text("Отменена").foregroundStyle(.orange) }
                            if !entry.operation.note.isEmpty { Text(entry.operation.note).lineLimit(2).font(.caption).foregroundStyle(.secondary) }
                        }.padding(.vertical, 4)
                    }.accessibilityIdentifier("finance-row-" + entry.id.uuidString)
                }
                if entries.count == limit { Button("Показать ещё") { limit += 50 } }
            }
        }
        .navigationTitle("Финансы").accessibilityIdentifier("finance-screen")
        .environment(\.timeZone, WorkDate.timeZone).environment(\.locale, Locale(identifier: "ru_RU"))
        .task(id: query) { await load() }
        .sheet(item: $editing, onDismiss: { refresh = UUID() }) { entry in
            NavigationStack { FinanceEditorScreen(store: store, entry: entry) }
        }

    }
    private func load() async {
        do {
            let range = try range(), value = try await store.financeReport(range: range)
            try Task.checkCancellation()
            report = value; entries = try store.financePage(range: range, limit: limit); error = nil
        } catch is CancellationError {} catch {
            report = nil; entries = []; self.error = (error as? LocalizedError)?.errorDescription ?? "Не удалось прочитать финансы. Повторите попытку."
        }
    }
    private func export(_ format: FinanceExportFormat) {
        do {
            let requested = try range()
            workspace.startFileExport("Формируем финансовый отчёт…", readyTitle: "Финансовый отчёт готов", noticeIdentifier: "finance-notice") {
                try workspace.requireSaved()
                return try await store.exportFinance(range: requested, format: format)
            }
        } catch { self.error = "Укажите корректный период экспорта." }
    }

}

struct FinanceBalanceRows: View {
    let value: FinanceBalance
    var body: some View {
        LabeledContent("P · Подотчёт", value: Money.title(value.p))
        LabeledContent("W · Начислено к выплате", value: Money.title(value.w))
    }
}

struct FinanceDetailScreen: View {
    let workspace: AppWorkspace
    let id: UUID
    @State private var entry: FinanceEntryValue?
    @State private var history: [FinanceRevisionValue] = []
    @State private var runTitles: [UUID:String] = [:]
    @State private var pointTitles: [UUID:String] = [:]
    @State private var limit = 50
    @State private var editing: FinanceEntryValue?
    @State private var error: String?
    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            if let entry {
                Section {
                    Text(entry.operation.kind.title).font(.headline)
                    if entry.operation.kind == .opening { FinanceBalanceRows(value: FinanceBalance(p: entry.operation.openingP, w: entry.operation.openingW)) }
                    else { Text(Money.title(entry.operation.amount)); Text(WorkDate.title(entry.operation.date)) }
                    if entry.operation.kind == .payment {
                        LabeledContent("За работу", value: Money.title(entry.operation.work))
                        LabeledContent("Возмещение", value: Money.title(entry.operation.reimbursement))
                        LabeledContent("Аванс", value: Money.title(entry.operation.advance))
                    }
                    Text(entry.operation.cancelled ? "Отменена — в расчёте не участвует" : "Действует")
                    if let runID = entry.operation.runID {
                        NavigationLink(runTitles[runID] ?? "Выезд") { RunDetailScreen(store: workspace.store, runID: runID) }
                    }
                    if let point = entry.operation.visitID { Text(pointTitles[point] ?? "Точка недоступна") }
                    if !entry.operation.note.isEmpty { Text(entry.operation.note) }
                    Button("Редактировать") { editing = entry }.accessibilityIdentifier("edit-finance")
                    if entry.operation.kind != .opening {
                        Button(entry.operation.cancelled ? "Возобновить операцию" : "Отменить операцию") {
                            var value = entry; value.operation.cancelled.toggle(); editing = value
                        }.accessibilityIdentifier("cancel-finance")
                    }
                }
                Section("История исправлений") {
                    ForEach(history) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Версия \(row.version) · " + row.recordedAt.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: Locale(identifier: "ru_RU"), calendar: WorkDate.calendar, timeZone: WorkDate.timeZone))).font(.caption)
                            Text(row.reason)
                            if let op = try? JSONDecoder().decode(FinanceOperation.self, from: row.data) {
                                Text(op.kind.title + " · " + (op.kind == .opening ? "P \(Money.title(op.openingP)), W \(Money.title(op.openingW))" : Money.title(op.amount)))
                                Text(op.cancelled ? "Отменена" : "Действует").foregroundStyle(.secondary)
                                Text(WorkDate.title(op.date)).font(.caption)
                                if op.kind == .payment { Text("Работа: " + Money.title(op.work) + "; возмещение: " + Money.title(op.reimbursement) + "; аванс: " + Money.title(op.advance)).font(.caption) }
                                if let runID = op.runID { Text(runTitles[runID] ?? "Выезд недоступен").font(.caption) }
                                if let visitID = op.visitID { Text(pointTitles[visitID] ?? "Точка недоступна").font(.caption) }
                                if !op.note.isEmpty { Text(op.note).font(.caption) }
                            }
                        }.padding(.vertical, 4)
                    }
                    if history.count == limit { Button("Более ранние исправления") { limit += 50; load() } }
                }
            }
        }.navigationTitle("Финансовая запись").navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .sheet(item: $editing, onDismiss: load) { entry in NavigationStack { FinanceEditorScreen(store: workspace.store, entry: entry) } }
    }
    private func load() {
        do {
            entry = try workspace.store.financeEntry(id); history = try workspace.store.financeHistory(id, limit: limit)
            let operations = try history.map { try FinanceOperation.decode($0.data) } + [entry?.operation].compactMap { $0 }
            var runTitles: [UUID:String] = [:], pointTitles: [UUID:String] = [:]
            for operation in operations {
                if let runID = operation.runID, runTitles[runID] == nil {
                    let run = try workspace.store.run(id: runID)
                    runTitles[runID] = WorkDate.title(run.date) + " · " + runID.uuidString.prefix(6)
                    for point in try workspace.store.runVisits(runID: runID) { pointTitles[point.id] = point.cafe.address }
                }
            }
            self.runTitles = runTitles; self.pointTitles = pointTitles; error = nil
        }
        catch { self.error = "Не удалось прочитать финансовую запись." }
    }
}
