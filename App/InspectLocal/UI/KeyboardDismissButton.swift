import SwiftUI

struct KeyboardDismissButton: View {
    let dismiss: () -> Void
    var body: some View {
        Button("Скрыть клавиатуру", systemImage: "keyboard.chevron.compact.down", action: dismiss)
            .labelStyle(.iconOnly)
    }
}
