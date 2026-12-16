import SwiftUI

struct RunDetailScreen: View {
    let store: LocalStore
    let runID: UUID
    @State private var run: InspectionRunValue?
    @State private var visits: [RunVisitValue] = []
    @State private var error: String?
    @State private var adding = false
    @State private var changingDate = false
    @State private var date = Date.now
    @State private var finish = false
    @State private var selectedVisitID: UUID?
    @State private var deleting = false
    @State private var removing: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let run {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(WorkDate.title(run.date)).font(.subheadline)
                        Text("Выезд · " + runID.uuidString.prefix(6)).font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Text("Точек: \(visits.count)").accessibilityIdentifier("run-point-count")
                            Spacer()
                            Text(run.state == .active ? "В работе" : "Завершён").foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 5)
                }
                Section {
                    ForEach(visits) { visit in
                        Button { selectedVisitID = visit.id } label: {
                            HStack(spacing: 14) {
                                Image(systemName: visit.state.symbol)
                                    .foregroundStyle(visit.state == .completed ? Color.green : Color.secondary)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(visit.cafe.address)
                                    Text(visit.state.title).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(
                            RoundedRectangle(cornerRadius: 22)
                                .fill(visit.state == .completed ? Color.green.opacity(0.15) : Color(uiColor: .secondarySystemGroupedBackground))
                                .padding(.vertical, 5)
                        )
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("visit-row-" + visit.id.uuidString)
                        .swipeActions(allowsFullSwipe: false) {
                            if run.state == .active && visit.state == .planned {
                                Button("Убрать") { removing = visit.id }
                                    .tint(.red)
                            }
                        }
                    }
                    .onMove { source, destination in
                        var ids = visits.map(\.id); ids.move(fromOffsets: source, toOffset: destination)
                        perform { try store.reorderRun(runID: runID, visitIDs: ids) }
                    }
                    .moveDisabled(run.state != .active)
                } footer: {
                    if visits.isEmpty { Text("В выезде нет точек. Добавьте их кнопкой «+».") }
                }
                Section {
                    if run.state == .active {
                        Button("Изменить дату") { date = run.date; changingDate = true }
                        Button("Отметить выезд законченным") { finish = true }.accessibilityIdentifier("finish-run")
                        Button("Удалить выезд", role: .destructive) { deleting = true }.accessibilityIdentifier("delete-run")
                    } else {
                        Button("Открыть выезд заново") { perform { try store.reopenRun(runID: runID) } }
                            .accessibilityIdentifier("reopen-run")
                    }
                }
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.red).accessibilityIdentifier("run-error")
                    Button("Обновить", action: reload)
                }
            }
        }
        .navigationTitle("Выезд").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if run?.state == .active {
                ToolbarItem(placement: .topBarTrailing) { EditButton().accessibilityIdentifier("reorder-run") }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Добавить точки", systemImage: "plus") { adding = true }.accessibilityIdentifier("add-run-cafes")
                }
            }
        }
        .onAppear(perform: reload)
        .sheet(isPresented: $adding, onDismiss: reload) {
            NavigationStack {
                RunCafePicker(store: store, existingIDs: Set(visits.map { $0.cafe.id }), isNewRun: false) { _, ids in
                    try store.addRunCafes(runID: runID, cafeIDs: ids, questionnaire: store.activeTemplate().snapshot)
                }
            }
        }
        .sheet(isPresented: $changingDate) {
            NavigationStack {
                Form {
                    DatePicker("Дата выезда", selection: $date, displayedComponents: .date)
                    if let error { Text(error).foregroundStyle(.red) }
                }
                .environment(\.timeZone, WorkDate.timeZone)
                .environment(\.calendar, WorkDate.calendar)
                .navigationTitle("Дата выезда").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Отменить") { changingDate = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") {
                            do { try store.changeRunDate(runID: runID, date: date); changingDate = false; reload() }
                            catch { self.error = message(error) }
                        }
                    }
                }
            }.interactiveDismissDisabled()
        }
        .navigationDestination(item: $selectedVisitID) { id in
            if let run, let visit = visits.first(where: { $0.id == id }) {
                RunVisitScreen(store: store, visit: visit, isRunActive: run.state == .active) {
                    selectedVisitID = nil
                    reload()
                }
            }
        }
        .alert("Завершить выезд?", isPresented: $finish) {
            Button("Отмена", role: .cancel) {}
            Button("Завершить выезд") { perform { try store.finishRun(runID: runID) } }
        } message: { Text("Нетронутые точки будут отмечены пропущенными. Начатые отчёты нужно завершить или явно пропустить; введённые данные сохранятся.") }
        .alert("Убрать точку из выезда?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { id in
            Button("Отменить", role: .cancel) { removing = nil }
            Button("Убрать", role: .destructive) {
                perform { try store.removeRunVisit(runID: runID, visitID: id) }
                removing = nil
            }
        }
        .confirmationDialog("Удалить выезд?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                do { try store.deleteUntouchedRun(runID: runID); dismiss() }
                catch { self.error = message(error) }
            }
        } message: { Text("Можно удалить только выезд с нетронутыми точками. Начатые и завершённые отчёты не удаляются.") }
    }
    private func reload() {
        do { run = try store.run(id: runID); visits = try store.runVisits(runID: runID); error = nil }
        catch { self.error = message(error) }
    }
    private func perform(_ operation: () throws -> Void) {
        do { try operation(); reload() }
        catch { self.error = message(error) }
    }
    private func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "Не удалось сохранить изменение. Данные не удалены — повторите попытку."
    }
}
