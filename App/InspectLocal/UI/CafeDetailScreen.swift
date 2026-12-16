import SwiftUI
import UIKit

struct CafeDetailScreen: View {
    let store: LocalStore
    let onChanged: () -> Void
    @State private var cafe: CafeValue
    @State private var editing = false
    @State private var confirmingArchive = false
    @State private var error: String?
    @State private var copied = false
    @State private var launcher = MapRouteLauncher()
    @Environment(\.dismiss) private var dismiss

    init(store: LocalStore, initial: CafeValue, onChanged: @escaping () -> Void) {
        self.store = store; self.onChanged = onChanged
        _cafe = State(initialValue: initial)
    }

    var body: some View {
        Form {
            Section("Адрес") {
                Text(cafe.address).textSelection(.enabled)
                Button("Скопировать адрес", systemImage: "doc.on.doc") { copyAddress() }
                    .accessibilityIdentifier("copy-cafe-address")
                Text(cafe.name)
                LabeledContent("БК", value: cafe.internalCode ?? "Не указан")
                if cafe.isArchived { Text("Адрес в архиве").foregroundStyle(.secondary) }
            }
            Section {
                Button("Построить маршрут", systemImage: "map") {
                    Task { await launcher.open(cafe) }
                }
                .disabled(launcher.isOpening)
                .accessibilityIdentifier("cafe-route")
                Button("Скопировать полный адрес", systemImage: "doc.on.doc") { copyAddress() }
                if let message = launcher.message { Text(message).font(.footnote) }
                if copied { Text("Адрес скопирован").font(.footnote) }
            } header: {
                Text("Маршрут")
            } footer: {
                Text("Яндекс Карты · общественный транспорт · от текущего местоположения. Если приложение недоступно, откроется веб-версия.")
            }
            Section {
                Button("Изменить адрес") { editing = true }.accessibilityIdentifier("edit-cafe")
                if cafe.isArchived {
                    Button("Восстановить адрес") { archive(false) }.accessibilityIdentifier("restore-cafe")
                } else {
                    Button("Архивировать адрес") { confirmingArchive = true }.accessibilityIdentifier("archive-cafe")
                }
            }
            Section {
                DisclosureGroup("Координаты и ссылка") {
                    if let point = CafeRoute.point(for: cafe) {
                        Text("\(point.latitude), \(point.longitude)").textSelection(.enabled)
                        if cafe.latitude == nil { Text("Координаты взяты из ссылки").font(.footnote).foregroundStyle(.secondary) }
                    } else { Text("Координаты не указаны").foregroundStyle(.secondary) }
                    if let link = cafe.mapURL { Text(link).textSelection(.enabled).font(.footnote) }
                }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .navigationTitle("Кафе").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        .confirmationDialog("Архивировать адрес?", isPresented: $confirmingArchive, titleVisibility: .visible) {
            Button("Архивировать", role: .destructive) { archive(true) }
        } message: { Text("Адрес останется в архиве. Сохранённые отчёты не изменятся.") }
        .sheet(isPresented: $editing) {
            NavigationStack {
                CafeEditorScreen(store: store, original: cafe) { value in
                    cafe = value; error = nil; copied = false; launcher = MapRouteLauncher(); onChanged()
                }
            }
        }
    }

    private func archive(_ value: Bool) {
        do { cafe = try store.setCafeArchived(id: cafe.id, archived: value); error = nil; onChanged() }
        catch { self.error = "Не удалось сохранить изменение. Повторите попытку." }
    }

    private func copyAddress() {
        UIPasteboard.general.string = cafe.address
        copied = true
    }
}
