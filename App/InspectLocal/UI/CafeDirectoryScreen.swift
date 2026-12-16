import SwiftUI

struct CafeDirectoryScreen: View {
    let store: LocalStore
    @State private var query = ""
    @State private var archived = false
    @State private var rows: [CafeValue] = []
    @State private var selected: CafeValue?
    @State private var creating = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Picker("Показывать адреса", selection: $archived) {
                    Text("Активные").tag(false)
                    Text("Архивные").tag(true)
                }.pickerStyle(.menu).accessibilityIdentifier("directory-filter")
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.red)
                    Button("Повторить") { reload() }
                }
            } else if rows.isEmpty {
                Section {
                    Text(query.isEmpty ? (archived ? "Архив пуст" : "Адресов пока нет") : "Ничего не найдено")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(rows) { cafe in
                        Button { selected = cafe } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(cafe.address).foregroundStyle(Color.accentColor)
                                Text(cafe.name).font(.subheadline).foregroundStyle(Color.secondary)
                                if let code = cafe.internalCode {
                                    Text("БК · " + code).font(.caption).foregroundStyle(Color.secondary)
                                }
                            }.padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("cafe-row-" + cafe.id.uuidString)
                    }
                }
            }
        }
        .navigationTitle("Адреса")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Адрес, название или БК")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Добавить адрес", systemImage: "plus") { creating = true }
                    .accessibilityIdentifier("add-cafe")
            }
        }
        .onAppear { reload() }
        .onChange(of: query) { reload() }
        .onChange(of: archived) { reload() }
        .sheet(item: $selected) { cafe in
            NavigationStack { CafeDetailScreen(store: store, initial: cafe, onChanged: reload) }
        }
        .sheet(isPresented: $creating) {
            NavigationStack { CafeEditorScreen(store: store, original: nil) { _ in reload() } }
        }
        .accessibilityIdentifier("directory-screen")
    }

    private func reload() {
        do { rows = try store.cafes(query: query, archived: archived); error = nil }
        catch { self.error = "Не удалось открыть адреса. Данные не удалены." }
    }
}
