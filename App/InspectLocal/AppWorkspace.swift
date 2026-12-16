import Foundation
import Observation

struct PreparedFileExport: Identifiable {
    var id = UUID()
    var url: URL
    var preparedAt = Date.now
    var title: String
    var noticeIdentifier: String
}

@Observable @MainActor final class AppWorkspace {
    private(set) var store: LocalStore
    let repository: StorageRepository?
    private(set) var generation = UUID()
    private(set) var fileExport: PreparedFileExport?
    private(set) var exportPickerPresented = false
    private(set) var exportNotice: String?
    private(set) var exportNoticeIdentifier = "storage-notice"
    private(set) var storageExclusive = false
    var hasStorageWork: Bool { storageOperation != nil || fileExport != nil }
    private(set) var storageOperation: String?
    private(set) var storageError: String?
    private(set) var storageUsage: StorageUsage?
    private var storageTask: Task<Void, Never>?
    private(set) var preferences: PreferencesValue
    private(set) var saveError: String?

    init(store: LocalStore, repository: StorageRepository? = nil) throws {
        self.store = store; self.repository = repository
        preferences = try store.preferences()
    }

    init(activated: ActivatedStore, repository: StorageRepository?) {
        store = activated.store; preferences = activated.preferences; self.repository = repository
    }

    func requireSaved() throws {
        guard saveError == nil else { throw BackupError.unsavedChanges }
        try store.requireSaved()
    }
    func startStorage(_ title: String, exclusive: Bool = true, action: @escaping @MainActor () async throws -> Void) {
        guard storageTask == nil, fileExport == nil else { return }
        storageOperation = title; storageExclusive = exclusive; storageError = nil; exportNotice = nil
        storageTask = Task { @MainActor in
            do {
                await Task.yield()
                try await action()
            } catch is CancellationError {
                storageError = "Операция отменена. Рабочие данные не заменены."
            } catch {
                storageError = (error as? LocalizedError)?.errorDescription ?? "Не удалось выполнить операцию. Текущие данные не заменены. Повторите после проверки свободного места."
            }
            storageOperation = nil; storageExclusive = false; storageTask = nil
            await refreshStorageUsage()
        }
    }
    func startFileExport(_ title: String, readyTitle: String, noticeIdentifier: String,
                         produce: @escaping @MainActor () async throws -> URL) {
        startStorage(title, exclusive: false) {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-ui-test-scope") && ProcessInfo.processInfo.arguments.contains("-ui-test-export-delay") {
                try await Task.sleep(for: .seconds(8))
            }
            #endif
            let url = try await produce()
            if Task.isCancelled { try? FileManager.default.removeItem(at: url); throw CancellationError() }
            self.fileExport = PreparedFileExport(url: url, title: readyTitle, noticeIdentifier: noticeIdentifier)
        }
    }
    func showFileExport() {
        guard let fileExport else { return }
        do {
            let values = try fileExport.url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadNoSuchFile) }
            exportPickerPresented = true
        } catch {
            self.fileExport = nil
            storageError = "Временный файл уже недоступен. Подготовьте экспорт повторно; рабочие данные сохранены."
        }
    }
    // Sheet dismissal is not a document-picker result: UIKit may report the
    // copied destination after dismissing. Keep the source until that result
    // or an explicit discard from the ready-file banner.
    func dismissFilePicker() { exportPickerPresented = false }

    func finishFileExport(saved: Bool) {
        guard let fileExport else { return }
        try? FileManager.default.removeItem(at: fileExport.url)
        exportNoticeIdentifier = fileExport.noticeIdentifier
        self.fileExport = nil; exportPickerPresented = false
        exportNotice = saved ? "Файл сохранён в выбранное место в Файлах." : "Сохранение файла отменено. Рабочие данные сохранены."
        Task { await refreshStorageUsage() }
    }
    func dismissExportNotice() { exportNotice = nil }
    func dismissStorageError() { storageError = nil }
    func cancelStorage() { storageTask?.cancel() }
    func use(_ activated: ActivatedStore) {
        store.isRetired = true
        store = activated.store; preferences = activated.preferences; saveError = nil
        generation = UUID()
    }
    func refreshStorageUsage() async {
        guard storageOperation == nil, let repository else { return }
        let expected = generation
        do {
            let usage = try await repository.usage(store)
            if generation == expected && !Task.isCancelled { storageUsage = usage }
        }
        catch { /* The storage screen provides an explicit retry and error message. */ }
    }

    func setTheme(_ theme: AppTheme) {
        preferences.theme = theme
        save()
    }

    func setRecipient(_ recipient: String) {
        preferences.recipient = recipient
        save()
    }

    func save() {
        do {
            try store.savePreferences(preferences)
            saveError = nil
        } catch {
            saveError = "Не удалось сохранить изменения. Проверьте свободное место и повторите попытку."
        }
    }
}
