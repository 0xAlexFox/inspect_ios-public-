import SwiftUI
import UIKit

struct ReportPreviewScreen: View {
    let model: ReportWorkspace
    let onCompleted: () -> Void
    @State private var transfer = ReportTransferPresentationState()
    @FocusState private var editingText: Bool
    @State private var replacingManual = false
    @State private var confirmingCompletion = false

    var body: some View {
        Form {
            Section {
                if model.isReadOnly {
                    Text(model.displayText).textSelection(.enabled)
                } else {
                    TextEditor(text: Binding(get: { model.displayText }, set: model.updateManualText))
                        .focused($editingText).scrollContentBackground(.hidden).reportInputSurface(minHeight: 220).accessibilityIdentifier("report-text")
                }
                if model.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Итоговый текст пуст. Введите текст или используйте вариант из ответов.").foregroundStyle(.orange)
                }
            }
            if model.manualNeedsReview {
                Section {
                    Text("Ответы изменились. Ручная версия сохранена; проверьте её по новому тексту из ответов.").foregroundStyle(.orange)
                    if !model.isReadOnly { Button("Ручная версия проверена") { model.confirmManualReview() } }
                }
            }
            if model.saveError != nil { Section { ReportSaveError(model: model) } }
            if model.content.manualText != nil {
                Section {
                    DisclosureGroup("Текст из ответов") { Text(model.content.generatedText).textSelection(.enabled) }
                }
            }
            ReportTransferSection(store: model.store, text: model.displayText, flow: transfer, available: model.saveError == nil)
            if !model.isReadOnly {
                Section {
                    Button("Завершить отчёт") { confirmingCompletion = true }.accessibilityIdentifier("complete-report")
                    if let error = model.operationError { Text(error).foregroundStyle(.red).accessibilityIdentifier("completion-error") }
                }
            }
            if !model.isReadOnly {
                Section {
                    Button("Пересобрать из ответов") {
                        if model.content.manualText != nil { replacingManual = true }
                        else { _ = model.prepare() }
                    }.accessibilityIdentifier("regenerate-report")
                }
            }
        }
        .reportTransferPresentation(transfer)
        .navigationTitle("Предпросмотр").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            if editingText {
                ToolbarItem(placement: .topBarTrailing) { KeyboardDismissButton { editingText = false } }
            }
        }
        .alert("Завершить отчёт?", isPresented: $confirmingCompletion) {
            Button("Отмена", role: .cancel) {}
            Button("Завершить") { if model.complete() { onCompleted() } }.accessibilityIdentifier("confirm-complete-report")
        }
        .confirmationDialog("Заменить ручную версию?", isPresented: $replacingManual, titleVisibility: .visible) {
            Button("Отменить", role: .cancel) {}.accessibilityIdentifier("cancel-report-regeneration")
            Button("Заменить текст", role: .destructive) {
                if model.prepare() { model.useGeneratedText() }
            }.accessibilityIdentifier("confirm-report-regeneration")
        } message: { Text("Будет использован текст из текущих ответов. Ручные правки будут заменены.") }
    }
}
