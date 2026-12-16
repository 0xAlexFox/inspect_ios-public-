import SwiftUI

struct SettingsScreen: View {
    let workspace: AppWorkspace
    @State private var editingTemplate = false

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    AppearanceScreen(workspace: workspace)
                } label: {
                    Label("Оформление", systemImage: "paintpalette")
                }.accessibilityIdentifier("appearance-link")
                NavigationLink {
                    RecipientScreen(workspace: workspace)
                } label: {
                    Label("Получатель", systemImage: "phone")
                }.accessibilityIdentifier("recipient-link")
            }
            Section {
                Button { editingTemplate = true } label: { Label("Вопросы и фразы отчёта", systemImage: "list.bullet.clipboard") }.accessibilityIdentifier("questionnaire-link")
            }
            Section {
                NavigationLink {
                    StorageManagementScreen(workspace: workspace)
                } label: {
                    Label("Данные на устройстве", systemImage: "internaldrive")
                }.accessibilityIdentifier("storage-link")
            }
        }
        .navigationTitle("Настройки")
        .sheet(isPresented: $editingTemplate) { NavigationStack { TemplateEditorScreen(store: workspace.store) } }
    }
}

private struct AppearanceScreen: View {
    let workspace: AppWorkspace

    var body: some View {
        Form {
            Section {
                ForEach(AppTheme.allCases) { theme in
                    Button { workspace.setTheme(theme) } label: {
                        HStack {
                            Text(theme.title).foregroundStyle(Color.primary)
                            Spacer()
                            if workspace.preferences.theme == theme {
                                Image(systemName: "checkmark").accessibilityHidden(true)
                            }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("theme-" + theme.rawValue)
                    .accessibilityAddTraits(workspace.preferences.theme == theme ? .isSelected : [])
                }
            } header: {
                Text("Тема")
            } footer: {
                Text("Системная тема следует настройке iPhone. Выбор сохраняется на этом устройстве.")
            }
        }
        .navigationTitle("Оформление").navigationBarTitleDisplayMode(.inline)
    }
}

private struct RecipientScreen: View {
    let workspace: AppWorkspace

    var body: some View {
        Form {
            Section("Телефон получателя") {
                TextField("Номер телефона", text: Binding(
                    get: { workspace.preferences.recipient },
                    set: { workspace.setRecipient($0) }))
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .accessibilityIdentifier("recipient-field")
            }
        }
        .navigationTitle("Получатель").navigationBarTitleDisplayMode(.inline)
    }
}
