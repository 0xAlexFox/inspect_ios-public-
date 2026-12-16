import SwiftUI

struct TimeAnswerPicker: View {
    let onConfirmed: (Int) -> Void
    @State private var date: Date
    @Environment(\.dismiss) private var dismiss
    init(minutes: Int?, onConfirmed: @escaping (Int) -> Void) {
        self.onConfirmed = onConfirmed
        let value = minutes.map { WorkDate.day(.now).addingTimeInterval(Double($0 * 60)) } ?? .now
        _date = State(initialValue: value)
    }
    var body: some View {
        NavigationStack {
            DatePicker("Время проверки", selection: $date, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel).labelsHidden().padding()
                .accessibilityIdentifier("report-time-picker")
                .navigationTitle("Время по Москве").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("ОК") {
                            let parts = WorkDate.calendar.dateComponents([.hour, .minute], from: date)
                            onConfirmed((parts.hour ?? 0) * 60 + (parts.minute ?? 0)); dismiss()
                        }.accessibilityIdentifier("confirm-report-time")
                    }
                }
        }
        .environment(\.timeZone, WorkDate.timeZone)
        .environment(\.calendar, WorkDate.calendar)
        .environment(\.locale, Locale(identifier: "ru_RU"))
    }
}
