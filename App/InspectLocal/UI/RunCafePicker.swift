import SwiftUI

struct RunCafePicker: View {
    let store: LocalStore
    let existingIDs: Set<UUID>
    let isNewRun: Bool
    let onSave: (Date, [UUID]) throws -> Void
    @State private var date = WorkDate.day(.now)
    @State private var query = ""
    @State private var rows: [CafeValue] = []
    @State private var selected: [CafeValue] = []
    @State private var selectedExpanded = false
    @State private var editMode = EditMode.inactive
    @FocusState private var searchFocused: Bool
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var saving = false
    @State private var discard = false
    @Environment(\.dismiss) private var dismiss

    private var available: [CafeValue] {
        let ids = Set(selected.map(\.id))
        let key = cafeSearchKey(query)
        return rows.filter { !ids.contains($0.id) }.enumerated().sorted {
            let left = relevance($0.element, key), right = relevance($1.element, key)
            return left == right ? $0.offset < $1.offset : left < right
        }.map(\.element)
    }
    private var suggested: CafeValue? { cafeSearchKey(query).isEmpty ? nil : available.first }
    private var remaining: [CafeValue] {
        let matches = available
        return cafeSearchKey(query).isEmpty ? matches : Array(matches.dropFirst())
    }

    var body: some View {
        List {
            if isNewRun && !searchFocused {
                Section {
                    DatePicker("Дата выезда", selection: $date, displayedComponents: .date)
                        .accessibilityIdentifier("run-date")
                }
            }
            Section {
                DisclosureGroup(isExpanded: $selectedExpanded) {
                    if selected.isEmpty {
                        Text("Добавьте точки через поиск").foregroundStyle(.secondary)
                    } else {
                        if selected.count > 1 { EditButton().accessibilityIdentifier("reorder-selected-cafes") }
                        ForEach(selected) { cafe in
                            HStack(spacing: 12) {
                                Text(cafe.address).frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityIdentifier("selected-cafe-" + cafe.id.uuidString)
                                Button {
                                    selected.removeAll { $0.id == cafe.id }
                                    if selected.count < 2 { editMode = .inactive }
                                } label: { Image(systemName: "minus.circle.fill").font(.title3).frame(width: 44, height: 44) }
                                    .buttonStyle(.borderless).tint(.red)
                                    .accessibilityLabel("Убрать " + cafe.address)
                                    .accessibilityIdentifier("remove-selected-cafe-" + cafe.id.uuidString)
                            }
                        }.onMove { selected.move(fromOffsets: $0, toOffset: $1) }
                    }
                } label: { Text("Выбрано: \(selected.count)").accessibilityIdentifier("selected-cafes") }
            }
            if suggested == nil || !remaining.isEmpty {
                Section(suggested == nil ? "Точки" : "Другие совпадения") {
                    if let loadError {
                        Text(loadError).foregroundStyle(.red)
                        Button("Повторить", action: reload)
                    } else if available.isEmpty {
                        Text(query.isEmpty ? "Все доступные точки уже выбраны" : "Доступных точек не найдено").foregroundStyle(.secondary)
                    }
                    ForEach(remaining) { cafe in
                        Button { add(cafe) } label: { cafeLabel(cafe, prominent: false) }
                            .accessibilityIdentifier("pick-cafe-" + cafe.id.uuidString)
                    }
                }
            }
            if let saveError { Section { Text(saveError).foregroundStyle(.red) } }
        }
        .environment(\.editMode, $editMode)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { searchHeader }
        .navigationTitle(searchFocused ? "Точки" : (isNewRun ? "Новый выезд" : "Добавить точки"))
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.timeZone, WorkDate.timeZone)
        .environment(\.calendar, WorkDate.calendar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    if !selected.isEmpty || WorkDate.day(date) != WorkDate.day(.now) { discard = true }
                    else { dismiss() }
                } label: {
                    if searchFocused { Image(systemName: "xmark") }
                    else { Text("Отменить") }
                }.accessibilityLabel("Отменить")
            }
            ToolbarItem(placement: .topBarTrailing) {
                if searchFocused { KeyboardDismissButton { searchFocused = false } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово", action: save).disabled(selected.isEmpty || saving).accessibilityIdentifier("save-run-selection")
            }
        }
        .interactiveDismissDisabled(!selected.isEmpty || WorkDate.day(date) != WorkDate.day(.now))
        .confirmationDialog("Отменить выбор?", isPresented: $discard, titleVisibility: .visible) {
            Button("Не сохранять", role: .destructive) { dismiss() }
        }
        .onAppear(perform: reload)
        .onChange(of: query) { reload() }
        .onChange(of: selectedExpanded) { if selectedExpanded { searchFocused = false } else { editMode = .inactive } }
        .onChange(of: searchFocused) { if searchFocused { selectedExpanded = false; editMode = .inactive } }
    }

    private var searchHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Адрес, название или БК", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search).focused($searchFocused)
                    .accessibilityIdentifier("run-cafe-search")
                    .onSubmit { if let suggested { add(suggested) } }
                if !query.isEmpty {
                    Button { query = ""; searchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44)
                    }.accessibilityLabel("Очистить поиск").accessibilityIdentifier("clear-run-cafe-search")
                }
            }.padding(.leading, 12).padding(.trailing, 4).frame(minHeight: 48)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
            if let suggested {
                Button { add(suggested) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Лучшее совпадение").font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                        cafeLabel(suggested, prominent: true)
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.accentColor.opacity(0.3)) }
                        .contentShape(RoundedRectangle(cornerRadius: 16))
                }.buttonStyle(.plain).accessibilityIdentifier("pick-cafe-" + suggested.id.uuidString)
            }
        }.padding(.horizontal, 16).padding(.vertical, 10).background(.background)
    }
    private func cafeLabel(_ cafe: CafeValue, prominent: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(cafe.address).fontWeight(prominent ? .semibold : .regular).foregroundStyle(.primary)
                    .lineLimit(prominent ? 2 : nil)
                Text(cafe.name + (cafe.internalCode.map { " · БК " + $0 } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(prominent ? 1 : nil)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "plus.circle.fill").font(prominent ? .title : .title3).foregroundStyle(Color.accentColor)
        }.padding(.vertical, prominent ? 0 : 5).contentShape(Rectangle())
    }
    private func relevance(_ cafe: CafeValue, _ key: String) -> Int {
        guard !key.isEmpty else { return 0 }
        let fields = [cafe.internalCode ?? "", cafe.address, cafe.name].map(cafeSearchKey)
        if fields.contains(key) { return 0 }
        if fields.contains(where: { $0.hasPrefix(key) }) { return 1 }
        return 2
    }
    private func add(_ cafe: CafeValue) {
        guard !selected.contains(where: { $0.id == cafe.id }) else { return }
        selected.append(cafe)
        selectedExpanded = false; editMode = .inactive
        query = ""; searchFocused = true
        reload()
    }
    private func reload() {
        do { rows = try store.cafes(query: query).filter { !existingIDs.contains($0.id) }; loadError = nil }
        catch { rows = []; loadError = "Не удалось открыть справочник. Выбор сохранён в форме." }
    }
    private func save() {
        guard !saving else { return }
        saving = true
        do { try onSave(date, selected.map(\.id)); dismiss() }
        catch {
            saveError = (error as? LocalizedError)?.errorDescription ?? "Не удалось сохранить. Выбор остаётся в форме — повторите попытку."
            saving = false
        }
    }
}
