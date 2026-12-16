import SwiftUI

struct StorageRecoveryScreen: View {
    let repository: StorageRepository?
    let retry: () -> Void
    let recovered: (ActivatedStore) -> Void
    @State private var importing = false
    @State private var candidate: PreparedRestore?
    @State private var operation: String?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var clearing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Не удалось открыть данные", systemImage: "externaldrive.badge.exclamationmark").font(.headline)
                    Text("Исходные файлы не удалены. Проверьте свободное место и повторите открытие либо выберите резервную копию в Файлах. Повреждённый архив не заменит текущие данные.")
                }
                Section {
                    Button("Повторить", action: retry).disabled(operation != nil)
                    Button("Восстановить из Файлов") { importing = true }.disabled(repository == nil || operation != nil)
                    Button("Очистить временный кэш") { clearing = true }.disabled(repository == nil || operation != nil)
                }
                if let operation { Section { ProgressView(operation); Button("Отменить операцию") { task?.cancel() } } }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Восстановление данных")
        }
        .sheet(isPresented: $importing) {
            BackupFilePicker(picked: { importing = false; inspect($0) }, cancelled: { importing = false }).ignoresSafeArea()
        }
        .sheet(item: Binding(get: { candidate }, set: { next in
            if next == nil, let candidate { repository?.discard(candidate) }
            candidate = next
        })) { prepared in
            RestorePreview(summary: prepared.summary, busy: operation, error: error, confirm: { activate(prepared) }, cancel: {
                if operation != nil { task?.cancel() }
                else { repository?.discard(prepared); candidate = nil }
            }).interactiveDismissDisabled(operation != nil)
        }
        .alert("Очистить временный кэш?", isPresented: $clearing) {
            Button("Отмена", role: .cancel) {}
            Button("Очистить", role: .destructive) {
                do { try repository?.clearCache(); error = nil }
                catch { self.error = "Не удалось очистить кэш. Исходные файлы базы сохранены." }
            }
        } message: { Text("Рабочая база и предыдущие версии сохранятся.") }
    }
    private func run(_ label: String, action: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        operation = label; error = nil
        task = Task { @MainActor in
            do { await Task.yield(); try await action() }
            catch is CancellationError { error = "Операция отменена. Данные не заменены." }
            catch { self.error = (error as? LocalizedError)?.errorDescription ?? "Восстановление не выполнено. Исходные файлы сохранены." }
            operation = nil; task = nil
        }
    }
    private func inspect(_ source: URL) {
        guard let repository else { return }
        run("Проверяем копию…") {
            let local = repository.cache.appendingPathComponent(UUID().uuidString + ".inspectbackup")
            defer { try? FileManager.default.removeItem(at: local) }
            try await Task.detached(priority: .utility) { try BackupFiles.copyPicked(source, to: local) }.value
            try Task.checkCancellation()
            candidate = try await repository.prepareRestore(from: local, recovering: true)
        }
    }
    private func activate(_ prepared: PreparedRestore) {
        guard let repository else { return }
        run("Восстанавливаем данные…") {
            let activation = try await repository.activate(prepared)
            candidate = nil; recovered(activation)
        }
    }
}
