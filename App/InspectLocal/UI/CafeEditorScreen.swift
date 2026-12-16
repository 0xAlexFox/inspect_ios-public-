import SwiftUI

struct CafeEditorScreen: View {
    let store: LocalStore
    let original: CafeValue?
    let onSaved: (CafeValue) -> Void
    @State private var draft: CafeDraft
    @State private var error: String?
    @State private var discard = false
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss

    init(store: LocalStore, original: CafeValue?, onSaved: @escaping (CafeValue) -> Void) {
        self.store = store; self.original = original; self.onSaved = onSaved
        _draft = State(initialValue: original.map(CafeDraft.init) ?? CafeDraft())
    }
    private var changed: Bool { draft != (original.map(CafeDraft.init) ?? CafeDraft()) }

    var body: some View {
        Form {
            Section("Кафе") {
                TextField("Название", text: $draft.name).autocorrectionDisabled().accessibilityIdentifier("cafe-name")
                TextField("Полный адрес", text: $draft.address, axis: .vertical)
                    .autocorrectionDisabled().accessibilityIdentifier("cafe-address")
                TextField("БК, если известен", text: $draft.internalCode).autocorrectionDisabled().accessibilityIdentifier("cafe-code")
            }
            Section {
                TextField("Широта", text: $draft.latitude).keyboardType(.numbersAndPunctuation)
                    .accessibilityIdentifier("cafe-latitude")
                TextField("Долгота", text: $draft.longitude).keyboardType(.numbersAndPunctuation)
                    .accessibilityIdentifier("cafe-longitude")
                TextField("Ссылка Яндекс Карт", text: $draft.mapURL, axis: .vertical)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("cafe-map-url")
                if draft.needsRouteReview(original: original) {
                    Toggle("Координаты и ссылка проверены", isOn: $draft.routeReviewed)
                        .accessibilityIdentifier("cafe-route-reviewed")
                }
            } header: { Text("Маршрут") } footer: {
                Text("Координаты указываются вручную. При изменении адреса проверьте точку на карте. Можно сохранить адрес без маршрута.")
            }
            if let error { Section { Text(error).foregroundStyle(.red).accessibilityIdentifier("cafe-save-error") } }
        }
        .navigationTitle(original == nil ? "Новое кафе" : "Изменить кафе")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Отменить") { if changed { discard = true } else { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить", action: save).disabled(saving).accessibilityIdentifier("save-cafe")
            }
        }
        .interactiveDismissDisabled(changed)
        .onChange(of: draft.routeFingerprint) { draft.routeReviewed = false }
        .confirmationDialog("Отменить изменения?", isPresented: $discard, titleVisibility: .visible) {
            Button("Не сохранять", role: .destructive) { dismiss() }
        } message: { Text("Введённые изменения не будут сохранены.") }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        do {
            let result = try store.saveCafe(id: original?.id, draft: draft)
            onSaved(result); dismiss()
        } catch {
            self.error = (error as? CafeError)?.localizedDescription ?? "Не удалось сохранить адрес. Введённые данные остаются в форме — повторите попытку."
            saving = false
        }
    }
}
