import SwiftUI

struct ReportAnswerButton: View {
    let title: String
    let selected: Bool
    let identifier: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44).padding(10)
                .foregroundStyle(.primary)
                .background(Color.accentColor.opacity(selected ? 0.25 : 0.05), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: selected ? 2 : 1))
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension Color {
    static var reportCompletedBackground: Color { Color.accentColor.opacity(0.14) }
}

struct ReportSaveError: View {
    let model: ReportWorkspace
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = model.saveError {
                Text(error).foregroundStyle(.red).accessibilityIdentifier("report-save-error")
                if !model.isReadOnly {
                    Button("Повторить сохранение") { model.save() }.accessibilityIdentifier("retry-report-save")
                }
            }
        }.font(.footnote)
    }
}

struct EmployeeAnswerEditor: View {
    let model: ReportWorkspace
    let question: QuestionDefinition
    let focus: FocusState<String?>.Binding
    @Environment(\.dynamicTypeSize) private var typeSize
    private var employee: EmployeeAnswer { EmployeeAnswer(value: model.content.answers[question.id]) }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
            ForEach(question.options) { option in
                ReportAnswerButton(title: option.label, selected: employee.mode == option.id,
                    identifier: "answer-" + question.id + "-" + option.id) {
                    var value = employee; value.mode = option.id; update(value)
                }
            }
        }
        if !employee.mode.isEmpty {
            EmployeePersonEditor(question: question, person: employee.line, key: "line", focus: focus,
                title: employee.mode == "two" ? "Кто обслуживал на линии?" : "Кто обслуживал?") { person in
                var value = employee; value.line = person; update(value)
            }
            if employee.mode == "two" {
                EmployeePersonEditor(question: question, person: employee.checkout, key: "checkout", focus: focus, title: "Кто обслуживал на кассе?") { person in
                    var value = employee; value.checkout = person; update(value)
                }
            }
        }
    }
    private func update(_ value: EmployeeAnswer) { model.updateAnswer(id: question.id, value: value.value) }
}

private struct EmployeePersonEditor: View {
    let question: QuestionDefinition
    let person: EmployeePerson
    let key: String
    let focus: FocusState<String?>.Binding
    let title: String
    let onChanged: (EmployeePerson) -> Void
    @State private var showingGender = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Picker(title, selection: Binding(get: { person.descriptionID }, set: { id in
                var value = person; value.descriptionID = id; onChanged(value)
                if id == "name" {
                    Task { @MainActor in
                        await Task.yield()
                        focus.wrappedValue = key
                    }
                } else if focus.wrappedValue == key { focus.wrappedValue = nil }
            })) {
                Text("Выберите ответ").tag("")
                ForEach(question.employeeDescriptions ?? []) { option in
                    Text(option.label).tag(option.id)
                }
            }.pickerStyle(.menu).labelsHidden().accessibilityIdentifier("employee-" + key + "-description")
            if person.descriptionID == "name" {
                TextField("Имя сотрудника", text: Binding(get: { person.name }, set: {
                    var value = person; value.changeName($0); onChanged(value)
                })).focused(focus, equals: key).autocorrectionDisabled().textInputAutocapitalization(.words)
                    .accessibilityIdentifier("employee-" + key + "-name")
                .reportInputSurface(minHeight: 52)
                DisclosureGroup(isExpanded: $showingGender) {
                    HStack(spacing: 12) {
                        ForEach(GrammaticalGender.allCases, id: \.rawValue) { gender in
                            ReportAnswerButton(title: gender.title, selected: person.gender == gender,
                                identifier: "employee-" + key + "-gender-" + gender.rawValue) {
                                var value = person; value.chooseGender(gender); onChanged(value)
                            }
                        }
                    }
                    if person.genderIsManual {
                        Button("Использовать подсказку по имени") { var value = person; value.useHint(); onChanged(value) }
                    }
                    Text(person.genderIsManual ? "Род выбран вручную. Подсказка его не заменит."
                        : "Подсказка по локальному справочнику; её можно исправить.")
                        .font(.footnote).foregroundStyle(.secondary)
                } label: {
                    Text("Род: " + (person.gender?.title ?? "уточнить"))
                        .font(.subheadline).accessibilityIdentifier("employee-" + key + "-gender-disclosure")
                }
                if person.gender == nil {
                    Text("Имя неизвестно или неоднозначно. Уточните род для текста.")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
        }
    }
}

extension View {
    func reportCard(background: Color = Color(uiColor: .secondarySystemGroupedBackground)) -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: 16))
    }

    func reportInputSurface(minHeight: CGFloat = 100) -> some View {
        frame(minHeight: minHeight, alignment: .topLeading)
            .padding(12)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor.opacity(0.5)) }
    }
}
