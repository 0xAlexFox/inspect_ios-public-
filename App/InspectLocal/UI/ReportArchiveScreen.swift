import SwiftUI

struct ReportArchiveScreen: View {
    let store: LocalStore
    @State private var rows: [CompletedReportValue] = []
    @State private var address = ""
    @State private var filterDay = false
    @State private var day = Date.now
    @State private var limit = 50
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Toggle("За определённый день", isOn: $filterDay).accessibilityIdentifier("archive-filter-day")
                if filterDay {
                    DatePicker("Дата выезда", selection: $day, displayedComponents: .date)
                        .environment(\.timeZone, WorkDate.timeZone).environment(\.locale, Locale(identifier: "ru_RU"))
                }
            }
            Section("Завершённые отчёты") {
                if rows.isEmpty && error == nil { Text("Отчёты не найдены").foregroundStyle(.secondary) }
                ForEach(rows) { row in
                    NavigationLink { ArchivedReportScreen(store: store, report: row) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(row.address).font(.headline)
                            Text(WorkDate.title(row.workDate)).foregroundStyle(.secondary)
                            Text(row.cafeName).font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 5)
                    }.accessibilityIdentifier("archive-report-" + row.id.uuidString)
                }
                if rows.count == limit { Button("Показать более ранние") { limit += 50; reload() } }
            }
            if let error { Section { Text(error).foregroundStyle(.red); Button("Повторить", action: reload) } }
        }
        .navigationTitle("Архив отчётов")
        .searchable(text: $address, placement: .navigationBarDrawer(displayMode: .always), prompt: "Адрес")
        .task(id: address) {
            do { try await Task.sleep(for: .milliseconds(250)); guard !Task.isCancelled else { return }; reset() }
            catch { /* A new search superseded this one. */ }
        }
        .onChange(of: filterDay) { reset() }.onChange(of: day) { reset() }
        .onAppear(perform: reload).accessibilityIdentifier("report-archive")
    }
    private func reset() { limit = 50; reload() }
    private func reload() {
        do { rows = try store.completedReports(address: address, day: filterDay ? day : nil, limit: limit); error = nil }
        catch { self.error = "Не удалось открыть архив. Сохранённые отчёты не удалены." }
    }
}

private struct ArchivedReportScreen: View {
    @State private var transfer = ReportTransferPresentationState()
    let store: LocalStore
    let report: CompletedReportValue
    @State private var visit: RunVisitValue?
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                Text(report.address).font(.headline)
                Text(WorkDate.title(report.workDate)).foregroundStyle(.secondary)
                Label("Отчёт завершён", systemImage: "checkmark.seal.fill").foregroundStyle(Color.accentColor)
            }
            Section("Сохранённый текст") { Text(report.text).textSelection(.enabled).accessibilityIdentifier("archived-report-text") }
            ReportTransferSection(store: store, text: report.text, flow: transfer)
            if let visit { Section { NavigationLink("Посмотреть ответы") { ReportScreen(store: store, visit: visit, readOnly: true, onCompleted: {}) } } }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .reportTransferPresentation(transfer)
        .navigationTitle("Сохранённый отчёт").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            do { visit = try store.runVisits(runID: report.runID).first { $0.id == report.id } }
            catch { self.error = "Ответы недоступны. Сохранённый текст показан выше." }
        }
    }
}
