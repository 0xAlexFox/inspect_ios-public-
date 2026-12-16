import SwiftUI

struct ChecksScreen: View {
    let store: LocalStore
    @State private var rows: [InspectionRunValue] = []
    @State private var limit = 50
    @State private var creating = false
    @State private var createdID: UUID?
    @State private var openingID: UUID?
    @State private var error: String?

    var body: some View {
        List {
            Section { Text(WorkDate.title(.now)) }
            Section {
                NavigationLink("Архив отчётов") { ReportArchiveScreen(store: store) }.accessibilityIdentifier("open-report-archive")
            }
            Section("Выезды") {
                if rows.isEmpty && error == nil {
                    Text("Выездов пока нет").foregroundStyle(.secondary)
                }
                ForEach(rows) { run in
                    NavigationLink {
                        RunDetailScreen(store: store, runID: run.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(WorkDate.title(run.date)).foregroundStyle(Color.accentColor)
                            Text("Выезд · " + run.id.uuidString.prefix(6)).font(.caption).foregroundStyle(.secondary)
                            Text("Точек: \(run.visitCount) · " + (run.state == .active ? "В работе" : "Завершён"))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.padding(.vertical, 6)
                    }.accessibilityIdentifier("run-row-" + run.id.uuidString)
                }
                if rows.count == limit {
                    Button("Показать более ранние") { limit += 50; reload() }
                }
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.red)
                    Button("Повторить", action: reload)
                }
            }
        }
        .navigationTitle("Проверки")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Новый выезд", systemImage: "plus") { creating = true }
                    .accessibilityIdentifier("add-run")
            }
        }
        .onAppear(perform: reload)
        .sheet(isPresented: $creating, onDismiss: {
            reload()
            if let id = createdID { openingID = id; createdID = nil }
        }) {
            NavigationStack {
                RunCafePicker(store: store, existingIDs: [], isNewRun: true) { date, ids in
                    createdID = try store.createRun(date: date, cafeIDs: ids, questionnaire: store.activeTemplate().snapshot)
                }
            }
        }
        .navigationDestination(item: $openingID) { id in RunDetailScreen(store: store, runID: id) }
        .accessibilityIdentifier("checks-screen")
    }

    private func reload() {
        do { rows = try store.runs(limit: limit); error = nil }
        catch { self.error = "Не удалось открыть выезды. Данные не удалены." }
    }
}
