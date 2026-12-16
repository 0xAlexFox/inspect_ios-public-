import SwiftUI

struct InspectShell: View {
    let workspace: AppWorkspace
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            storageNotices
            TabView {
                Tab("Проверки", systemImage: "checkmark.square.fill") {
                    NavigationStack { ChecksScreen(store: workspace.store) }
                }
                Tab("Адреса", systemImage: "mappin.and.ellipse") {
                    NavigationStack { CafeDirectoryScreen(store: workspace.store) }
                }
                Tab("Финансы", systemImage: "rublesign.circle.fill") {
                    NavigationStack { FinanceScreen(workspace: workspace) }
                }
                Tab("Настройки", systemImage: "gearshape.fill") {
                    NavigationStack { SettingsScreen(workspace: workspace) }
                }
            }
        }
        .overlay {
            if let operation = workspace.storageOperation, workspace.storageExclusive {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ProgressView(operation)
                        Button("Отменить операцию") { workspace.cancelStorage() }
                    }.padding(28).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
            }
        }
        .sheet(isPresented: Binding(get: { workspace.exportPickerPresented }, set: { if !$0 { workspace.dismissFilePicker() } })) {
            if let file = workspace.fileExport {
                BackupFilePicker(exporting: file.url, picked: { _ in workspace.finishFileExport(saved: true) }, cancelled: { workspace.finishFileExport(saved: false) }).ignoresSafeArea()
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await workspace.refreshStorageUsage()
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
            }
        }
    }

    private var storageNotices: some View {
        VStack(spacing: 0) {
            if let operation = workspace.storageOperation, !workspace.storageExclusive {
                HStack { ProgressView(); Text(operation).font(.callout); Spacer(); Button("Отменить") { workspace.cancelStorage() }.accessibilityIdentifier("cancel-background-export") }
                    .padding().background(.regularMaterial)
            }
            if let file = workspace.fileExport {
                VStack(alignment: .leading, spacing: 8) {
                    Text(file.title).font(.callout)
                    Text("Подготовлено: " + file.preparedAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: WorkDate.timeZone))).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Сохранить в Файлы") { workspace.showFileExport() }.accessibilityIdentifier("save-prepared-export")
                        Spacer(); Button("Отменить") { workspace.finishFileExport(saved: false) }.accessibilityIdentifier("discard-prepared-export")
                    }
                }.padding().frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial)
            }
            if let notice = workspace.exportNotice {
                HStack { Text(notice).font(.footnote).accessibilityIdentifier(workspace.exportNoticeIdentifier); Spacer(); Button("Скрыть") { workspace.dismissExportNotice() } }
                    .padding().background(.regularMaterial)
            }
            if let error = workspace.storageError {
                HStack { Text(error).font(.callout).accessibilityIdentifier("storage-operation-error"); Spacer(); Button("Скрыть") { workspace.dismissStorageError() } }
                    .padding().background(.regularMaterial)
            }
            if workspace.storageUsage?.needsAttention == true {
                Text("Данные Inspect приближаются к 1 ГБ. Настройки → Данные на устройстве: сохраните копию и освободите место.")
                    .font(.footnote).padding().frame(maxWidth: .infinity).background(.regularMaterial)
            }
            if let error = workspace.saveError {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error).font(.callout)
                    Button("Повторить сохранение") { workspace.save() }
                }
                .padding().frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial)
                .accessibilityIdentifier("save-error")
            }
        }
    }
}
