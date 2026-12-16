import SwiftUI

private enum StorageConfirmation: String, Identifiable { case cache, retained, undo; var id: String { rawValue } }

struct StorageManagementScreen: View {
    let workspace: AppWorkspace
    @State private var usage: StorageUsage?
    @State private var measurementFailed = false
    @State private var importing = false
    @State private var prepared: PreparedRestore?
    @State private var confirmation: StorageConfirmation?
    @State private var previous = false

    private var repository: StorageRepository? { workspace.repository }
    var body: some View {
        Form {
            Section("На устройстве") {
                if let usage {
                    LabeledContent("Рабочие данные", value: formatted(usage.databaseBytes))
                    LabeledContent("Предыдущие и служебные", value: formatted(usage.retainedBytes))
                    LabeledContent("Кэш", value: formatted(usage.cacheBytes))
                    LabeledContent("Всего", value: formatted(usage.totalBytes))
                    Text("Ориентир — 1 ГБ. Предупреждение появляется с 900 МБ; история автоматически не удаляется.").font(.footnote).foregroundStyle(.secondary)
                    if usage.needsAttention { Text("Сохраните резервную копию и освободите место.").foregroundStyle(.orange) }
                } else if measurementFailed { Text("Не удалось определить размер данных.").foregroundStyle(.red) }
                else { ProgressView() }
                Button("Обновить размер") { Task { await readUsage() } }.accessibilityIdentifier("refresh-storage-usage")
            }
            Section("Резервная копия") {
                Button("Сохранить копию в Файлы", systemImage: "square.and.arrow.up", action: export).accessibilityIdentifier("export-backup").disabled(workspace.hasStorageWork)
                Button("Восстановить из Файлов", systemImage: "square.and.arrow.down") { importing = true }.accessibilityIdentifier("import-backup").disabled(workspace.hasStorageWork)
                Text("Копия включает адреса, выезды, ответы, завершённые тексты, опросники, финансы с историей правок и настройки. Файл не защищён паролем; выберите подходящее место хранения. Кэш и аудио не включаются.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Освободить место") {
                NavigationLink("Удалить историю за период") { HistoryCleanupScreen(workspace: workspace) }
                    .accessibilityIdentifier("history-cleanup")
                Button("Очистить кэш") { confirmation = .cache }.accessibilityIdentifier("clear-cache").disabled(workspace.hasStorageWork)
                Text("Удаляет только временные файлы. Рабочая история и предыдущая версия базы сохраняются.").font(.footnote).foregroundStyle(.secondary)
                if previous {
                    Button("Вернуться к предыдущим данным") { confirmation = .undo }.accessibilityIdentifier("undo-restore").disabled(workspace.hasStorageWork)
                }
                if (usage?.retainedBytes ?? 0) > 4096 {
                    Button("Удалить предыдущие копии", role: .destructive) { confirmation = .retained }.accessibilityIdentifier("discard-retained").disabled(workspace.hasStorageWork)
                    Text("Предыдущая база сохраняется после восстановления или очистки для возврата. Её размер учитывается в общем объёме; удаление копий освободит место и уберёт возможность возврата.").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Данные на устройстве").navigationBarTitleDisplayMode(.inline)
        .task { await readUsage() }
        .onChange(of: workspace.fileExport?.id) { if workspace.fileExport == nil { Task { await readUsage() } } }
        .sheet(isPresented: $importing) {
            BackupFilePicker(picked: { importing = false; inspect($0) }, cancelled: { importing = false }).ignoresSafeArea()
        }
        .sheet(item: Binding(get: { prepared }, set: { next in
            if next == nil, let old = prepared { repository?.discard(old) }
            prepared = next
        })) { candidate in
            RestorePreview(summary: candidate.summary, busy: workspace.storageOperation, error: workspace.storageError,
                confirm: { activate(candidate) }, cancel: {
                    if workspace.storageOperation != nil { workspace.cancelStorage() }
                    else { repository?.discard(candidate); prepared = nil }
                })
                .interactiveDismissDisabled(workspace.storageOperation != nil)
        }
        .alert(item: $confirmation) { kind in
            switch kind {
            case .cache:
                Alert(title: Text("Очистить кэш?"), message: Text("Отчёты и настройки сохранятся."), primaryButton: .destructive(Text("Очистить"), action: clearCache), secondaryButton: .cancel())
            case .retained:
                Alert(title: Text("Удалить предыдущие копии?"), message: Text("Текущая база сохранится. Вернуться к прежним данным после удаления копий будет нельзя. Убедитесь, что нужная резервная копия сохранена в Файлах."), primaryButton: .destructive(Text("Удалить копии"), action: discardRetained), secondaryButton: .cancel())
            case .undo:
                Alert(title: Text("Вернуться к предыдущим данным?"), message: Text("Рабочие экраны закроются. Текущая версия базы сохранится как предыдущая; изменения двух версий не объединяются."), primaryButton: .default(Text("Вернуться"), action: undo), secondaryButton: .cancel())
            }
        }
    }
    private func formatted(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal) }
    private func readUsage() async {
        guard let repository else { measurementFailed = true; return }
        do { usage = try await repository.usage(workspace.store); previous = try repository.previousAvailable(); measurementFailed = false }
        catch { measurementFailed = true }
    }
    private func export() {
        guard let repository else { return }
        workspace.startFileExport("Подготавливаем резервную копию…", readyTitle: "Резервная копия готова", noticeIdentifier: "storage-notice") {
            try workspace.requireSaved()
            return try await repository.export(workspace.store)
        }
    }
    private func inspect(_ source: URL) {
        guard let repository else { return }
        workspace.startStorage("Проверяем резервную копию…") {
            try workspace.requireSaved()
            let local = repository.cache.appendingPathComponent(UUID().uuidString + ".inspectbackup")
            defer { try? FileManager.default.removeItem(at: local) }
            try await Task.detached(priority: .utility) { try BackupFiles.copyPicked(source, to: local) }.value
            try Task.checkCancellation()
            prepared = try await repository.prepareRestore(from: local)
        }
    }
    private func activate(_ candidate: PreparedRestore) {
        guard let repository else { return }
        workspace.startStorage("Восстанавливаем данные…") {
            try workspace.requireSaved()
            let activated = try await repository.activate(candidate)
            prepared = nil; workspace.use(activated)
        }
    }
    private func clearCache() {
        workspace.startStorage("Очищаем кэш…") { try repository?.clearCache(); await readUsage() }
    }
    private func discardRetained() {
        workspace.startStorage("Удаляем предыдущие копии…") { try workspace.requireSaved(); try repository?.discardRetainedCopies(); await readUsage() }
    }
    private func undo() {
        guard let repository else { return }
        workspace.startStorage("Возвращаем предыдущие данные…") {
            try workspace.requireSaved(); workspace.use(try await repository.undo())
        }
    }
}

struct RestorePreview: View {
    let summary: BackupSummary
    var busy: String? = nil
    var error: String? = nil
    let confirm: () -> Void
    let cancel: () -> Void
    var body: some View {
        NavigationStack {
            Form {
                if let busy { Section { ProgressView(busy); Button("Отменить операцию", action: cancel) } }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                Section("Проверенная копия") {
                    Text("Создана: " + summary.createdAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Адресов", value: String(summary.cafes))
                        .accessibilityIdentifier("restore-cafe-count").accessibilityValue(String(summary.cafes))
                    LabeledContent("Выездов", value: String(summary.runs))
                    LabeledContent("Посещений", value: String(summary.visits))
                    LabeledContent("Завершённых отчётов", value: String(summary.reports))
                    LabeledContent("Финансовых записей", value: String(summary.financeOperations))
                    LabeledContent("Версий финансовых записей", value: String(summary.financeRevisions))
                }
                Section {
                    Text("Восстановление заменит адреса, выезды, отчёты, финансы с историей правок и настройки этой копией. Данные не объединяются. Текущие файлы останутся на устройстве для возврата; для подготовки требуется дополнительное место.")
                    Button("Заменить данные этой копией", action: confirm).accessibilityIdentifier("confirm-restore").disabled(busy != nil)
                }
            }
            .navigationTitle("Восстановление").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена", action: cancel) } }
        }
    }
}
