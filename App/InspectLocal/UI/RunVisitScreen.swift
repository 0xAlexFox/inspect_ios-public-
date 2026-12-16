import SwiftUI
import UIKit

struct RunVisitScreen: View {
    let store: LocalStore
    let isRunActive: Bool
    let onReportCompleted: () -> Void
    @State private var visit: RunVisitValue
    @State private var launcher = MapRouteLauncher()
    @State private var copied = false
    @State private var error: String?
    private var isReportReadOnly: Bool { !isRunActive || visit.state == .skipped || visit.state == .completed }
    init(store: LocalStore, visit: RunVisitValue, isRunActive: Bool, onReportCompleted: @escaping () -> Void) {
        self.store = store; self.isRunActive = isRunActive; self.onReportCompleted = onReportCompleted
        _visit = State(initialValue: visit)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(visit.cafe.address).font(.headline).textSelection(.enabled)
                    Text(visit.cafe.name)
                    Label(visit.state.title, systemImage: visit.state.symbol)
                }.reportCard()

                NavigationLink {
                    ReportScreen(store: store, visit: visit, readOnly: isReportReadOnly, onCompleted: onReportCompleted)
                } label: {
                    HStack {
                        Label(isReportReadOnly ? "Просмотреть отчёт" : "Заполнить отчёт", systemImage: "doc.text")
                            .font(.headline)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
                    }
                    .frame(minHeight: 24)
                    .reportCard(background: isReportReadOnly ? Color(uiColor: .secondarySystemGroupedBackground) : .reportCompletedBackground)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("open-visit-report")

                VStack(alignment: .leading, spacing: 0) {
                    Text("Маршрут").font(.headline)
                    Button("Построить маршрут", systemImage: "map") { Task { await launcher.open(visit.cafe) } }
                        .disabled(launcher.isOpening).accessibilityIdentifier("visit-route").frame(minHeight: 44)
                    Divider()
                    Button("Скопировать полный адрес", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = visit.cafe.address; copied = true
                    }.accessibilityIdentifier("copy-visit-address").frame(minHeight: 44)
                    if copied { Text("Адрес скопирован").font(.footnote) }
                    if let message = launcher.message { Text(message).font(.footnote) }
                }.reportCard()
                if isRunActive && visit.state != .completed {
                    VStack(alignment: .leading, spacing: 4) {
                        Button(visit.state == .skipped ? "Вернуть в работу" : "Пропустить точку") {
                            do {
                                try store.skipRunVisit(runID: visit.runID, visitID: visit.id, skip: visit.state != .skipped)
                                if let updated = try store.runVisits(runID: visit.runID).first(where: { $0.id == visit.id }) { visit = updated }
                                error = nil
                            } catch { self.error = (error as? LocalizedError)?.errorDescription ?? "Не удалось сохранить. Повторите попытку." }
                        }.accessibilityIdentifier("toggle-visit-skip").frame(minHeight: 44)
                        Text("Пропуск сохраняет точку и уже введённые ответы. После повторного открытия выезда её можно вернуть в работу.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.reportCard()
                }
                if let error { Text(error).foregroundStyle(.red).reportCard() }
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Точка").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            do {
                if let value = try store.runVisits(runID: visit.runID).first(where: { $0.id == visit.id }) { visit = value }
            } catch { self.error = "Не удалось обновить состояние точки. Данные не удалены." }
        }
    }
}
