import SwiftUI
import UIKit
import MessageUI
import Observation

struct SharedReport: Identifiable { let id = UUID(); let text: String }

@Observable @MainActor final class ReportTransferPresentationState {
    var shared: SharedReport?
    var message: ReportMessageDraft?
    var notice: String?
    var voiceHelp = false
}

struct ReportTransferSection: View {
    let store: LocalStore
    let text: String
    let flow: ReportTransferPresentationState
    var available = true

    var body: some View {
        Section("Передача") {
            Button("Поделиться", systemImage: "square.and.arrow.up") { flow.shared = SharedReport(text: text) }
                .accessibilityIdentifier("share-report").disabled(!canTransfer)
            Button("Отправить контакту", systemImage: "message") { compose() }
                .accessibilityIdentifier("message-report").disabled(!canTransfer)
            if let notice = flow.notice { Text(notice).font(.footnote).accessibilityIdentifier("transfer-notice") }
        }
        Section("Диктофон") {
            Button("Открыть Диктофон", systemImage: "waveform") {
                UIApplication.shared.open(URL(string: "shortcuts://run-shortcut?name=Recorder")!, options: [:]) { opened in
                    Task { @MainActor in if !opened { flow.voiceHelp = true } }
                }
            }.accessibilityIdentifier("open-voice-memos").disabled(!available)
            Button("Как выбрать запись и вернуться") { flow.voiceHelp = true }.accessibilityIdentifier("voice-memos-help")
        }
    }
    private var canTransfer: Bool { available && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func compose() {
        do {
            let draft = try ReportMessageDraft(recipient: store.preferences().recipient, text: text)
            guard MFMessageComposeViewController.canSendText() else {
                flow.notice = "«Сообщения» недоступны на этом устройстве. Используйте «Поделиться»; текст сохранён."; return
            }
            flow.message = draft; flow.notice = nil
        } catch { flow.notice = (error as? LocalizedError)?.errorDescription ?? "Не удалось прочитать настройки получателя. Повторите попытку." }
    }
}

// Present from the stable screen, not from a lazily recycled Form section.
extension View {
    func reportTransferPresentation(_ flow: ReportTransferPresentationState) -> some View {
        modifier(ReportTransferPresenter(flow: flow))
    }
}
private struct ReportTransferPresenter: ViewModifier {
    @Bindable var flow: ReportTransferPresentationState
    func body(content: Content) -> some View {
        content
            .sheet(item: $flow.shared) { value in ReportShareSheet(text: value.text) }
            .fullScreenCover(item: $flow.message) { draft in
                ReportMessageComposer(draft: draft) { result in
                    flow.message = nil
                    switch result {
                    case .sent, .cancelled: flow.notice = nil
                    default: flow.notice = "Не удалось отправить сообщение. Текст отчёта сохранён; можно повторить или поделиться им."
                    }
                }.ignoresSafeArea()
            }
            .alert("Диктофон", isPresented: $flow.voiceHelp) {
                Button("Понятно", role: .cancel) {}
            } message: {
                Text("Для перехода нужна команда с точным именем «Recorder» в приложении «Команды», открывающая Диктофон. Если переход не сработал, проверьте имя команды или откройте «Диктофон» через поиск iPhone. Выберите и передайте запись там, затем вернитесь в Inspect через переключатель приложений. Аудио в Inspect не сохраняется.")
            }
    }
}

private struct ReportShareSheet: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct ReportMessageComposer: UIViewControllerRepresentable {
    let draft: ReportMessageDraft
    let onFinish: (MessageComposeResult) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }
    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let controller = MFMessageComposeViewController()
        controller.recipients = [draft.recipient]; controller.body = draft.text
        controller.messageComposeDelegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}
    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let onFinish: (MessageComposeResult) -> Void
        init(onFinish: @escaping (MessageComposeResult) -> Void) { self.onFinish = onFinish }
        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            onFinish(result)
        }
    }
}
