import SwiftUI

@main struct InspectLocalApp: App {
    var body: some Scene {
        WindowGroup { StartupScreen().modifier(UITestTypeSize()) }
    }
}

struct StartupScreen: View {
    @State private var workspace: AppWorkspace?
    @State private var startupFailed = false
    @State private var repository: StorageRepository?

    var body: some View {
        Group {
            if let workspace {
                InspectShell(workspace: workspace).id(workspace.generation)
                    .preferredColorScheme(workspace.preferences.theme.colorScheme)
            } else if startupFailed {
                StorageRecoveryScreen(repository: repository, retry: open) { activated in
                    workspace = AppWorkspace(activated: activated, repository: repository)
                    startupFailed = false
                }
            } else {
                ProgressView("Открываем данные…")
            }
        }
        .tint(Color("AccentColor"))
        .task { if workspace == nil && !startupFailed { open() } }
    }

    private func open() {
        do {
            let directories = try LocalStore.applicationDirectories()
            let repository = try StorageRepository(root: directories.database, cache: directories.cache)
            self.repository = repository
            let store = try repository.open()
            workspace = try AppWorkspace(store: store, repository: repository)
            startupFailed = false
        } catch {
            startupFailed = true
        }
    }
}

extension AppTheme {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

private struct UITestTypeSize: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui-test-scope") && ProcessInfo.processInfo.arguments.contains("-ui-test-large-type") {
            content.dynamicTypeSize(.accessibility3)
        } else { content }
        #else
        content
        #endif
    }
}
