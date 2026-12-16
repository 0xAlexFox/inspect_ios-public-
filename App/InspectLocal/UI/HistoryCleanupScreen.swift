import SwiftUI

struct HistoryCleanupScreen: View {
    let workspace: AppWorkspace
    @State private var start = WorkDate.day(.now)
    @State private var end = WorkDate.day(.now)
    @State private var selection: HistorySelection?
    @State private var error: String?
    @State private var confirming = false
    var body: some View {
        Form {
            Section("Период включительно") {
                DatePicker("С", selection: $start, displayedComponents: .date)
                DatePicker("По", selection: $end, displayedComponents: .date)
                Button("Показать, что будет удалено", action: preview).accessibilityIdentifier("preview-history-cleanup")
            }
            Section {
                Text("Удаляются целиком только завершённые выезды в выбранном периоде: точки, ответы и сохранённые тексты. Активные выезды, выезды с отчётами за другие даты и любые выезды с финансовыми связями, включая историю правок и отмен, сохраняются. Адреса, шаблоны вопросов и настройки остаются.")
                Text("Сначала сохраните нужную резервную копию в Файлах. Перед изменением Inspect сохранит предыдущую базу на этом устройстве. Для освобождения её места потребуется отдельно удалить предыдущие копии после проверки результата.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let selection {
                Section("Будет удалено") {
                    LabeledContent("Выездов", value: String(selection.runIDs.count))
                    LabeledContent("Посещений", value: String(selection.visits))
                    LabeledContent("Завершённых отчётов", value: String(selection.reports))
                    LabeledContent("Выездов сохранится", value: String(selection.protectedRuns))
                    Button("Удалить выбранную историю", role: .destructive) { confirming = true }
                        .disabled(selection.runIDs.isEmpty || workspace.hasStorageWork).accessibilityIdentifier("delete-history")
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            if let error = workspace.storageError { Text(error).foregroundStyle(.red) }
        }
        .environment(\.timeZone, WorkDate.timeZone).environment(\.locale, Locale(identifier: "ru_RU"))
        .navigationTitle("Очистка истории").navigationBarTitleDisplayMode(.inline)
        .onChange(of: start) { selection = nil }.onChange(of: end) { selection = nil }
        .alert("Удалить выбранную историю?", isPresented: $confirming) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive, action: cleanup).accessibilityIdentifier("confirm-delete-history")
        } message: {
            Text("Выездов: \(selection?.runIDs.count ?? 0), посещений: \(selection?.visits ?? 0), отчётов: \(selection?.reports ?? 0). Текущие файлы останутся как предыдущая версия базы до отдельного удаления копий.")
        }
    }
    private func preview() {
        do { selection = try workspace.store.historySelection(from: start, through: end); error = nil }
        catch { selection = nil; self.error = "Не удалось проверить период. Укажите корректные даты и повторите." }
    }
    private func cleanup() {
        guard let repository = workspace.repository, let selection else { return }
        workspace.startStorage("Подготавливаем очищенную историю…") {
            try workspace.requireSaved()
            let candidate = try await repository.prepareCleanup(store: workspace.store, selection: selection)
            do { workspace.use(try await repository.activate(candidate)) }
            catch { repository.discard(candidate); throw error }
        }
    }
}
