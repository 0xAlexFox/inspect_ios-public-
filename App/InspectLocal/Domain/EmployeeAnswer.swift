import Foundation

enum GrammaticalGender: String, CaseIterable, Sendable {
    case female, male
    var title: String { self == .female ? "Женский" : "Мужской" }
}

enum NameGenderHints {
    // A deliberately small, locally authored dictionary. Unknown/ambiguous names stay unresolved.
    private static let female = Set("авдотья агата аглая азалия алевтина александра алина алиса алла альбина анастасия ангелина анна антонина арина валентина валерия варвара василиса вера вероника виктория галина дарья диана евгения евдокия екатерина елена елизавета жанна зинаида злата зоя инна ирина карина кира кристина ксения лариса лидия лилия любовь людмила майя маргарита марина мария милана надежда наталья наталия нина оксана олеся ольга полина раиса регина светлана софия софья таисия тамара татьяна ульяна юлия яна".split(separator: " ").map(String.init))
    private static let male = Set("александр алексей анатолий андрей антон аркадий арсений артем артемий артур богдан борис вадим валентин валерий василий виктор виталий владимир владислав вячеслав геннадий георгий герман глеб григорий даниил данил денис дмитрий евгений егор иван игорь илья кирилл константин лев леонид макар максим марк матвей михаил никита николай олег павел петр платон роман ростислав руслан семен сергей станислав степан тимофей тимур федор филипп эдуард юрий ярослав".split(separator: " ").map(String.init))

    static func suggestion(for name: String) -> GrammaticalGender? {
        let key = cafeSearchKey(name).split(separator: " ").first.map(String.init) ?? ""
        if female.contains(key) && !male.contains(key) { return .female }
        if male.contains(key) && !female.contains(key) { return .male }
        return nil
    }
}

struct EmployeePerson: Equatable, Sendable {
    var descriptionID = ""
    var name = ""
    var gender: GrammaticalGender?
    var genderIsManual = false

    init() {}
    init(value: AnswerValue?) {
        let fields = value?.fieldsValue ?? [:]
        descriptionID = fields["description"]?.textValue ?? ""
        name = fields["name"]?.textValue ?? ""
        gender = fields["gender"]?.textValue.flatMap(GrammaticalGender.init(rawValue:))
        genderIsManual = fields["genderSource"]?.textValue == "manual"
    }
    var value: AnswerValue {
        var fields: [String: AnswerValue] = ["description": .text(descriptionID), "name": .text(name),
            "genderSource": .text(genderIsManual ? "manual" : "hint")]
        if let gender { fields["gender"] = .text(gender.rawValue) }
        return .fields(fields)
    }
    mutating func changeName(_ value: String) {
        name = value
        if !genderIsManual { gender = NameGenderHints.suggestion(for: value) }
    }
    mutating func chooseGender(_ value: GrammaticalGender) { gender = value; genderIsManual = true }
    mutating func useHint() { genderIsManual = false; gender = NameGenderHints.suggestion(for: name) }

    func selectedDescription(in question: QuestionDefinition) -> AnswerOption? {
        question.employeeDescriptions?.first { $0.id == descriptionID }
    }
    func resolvedGender(in question: QuestionDefinition) -> GrammaticalGender? {
        if descriptionID == "name" { return gender }
        guard let option = selectedDescription(in: question) else { return nil }
        if let gender = option.gender.flatMap(GrammaticalGender.init(rawValue:)) { return gender }
        // Frozen compatibility rules for stage-3 snapshots, which predate gender metadata.
        if ["girl_unreadable", "girl_no_badge", "woman_unreadable"].contains(option.id) { return .female }
        if ["boy_unreadable", "boy_no_badge", "man_unreadable"].contains(option.id) { return .male }
        return nil
    }
    func isComplete(in question: QuestionDefinition) -> Bool {
        guard selectedDescription(in: question) != nil, resolvedGender(in: question) != nil else { return false }
        return descriptionID != "name" || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    func reportText(in question: QuestionDefinition) -> String {
        descriptionID == "name" ? name.trimmingCharacters(in: .whitespacesAndNewlines)
            : (selectedDescription(in: question)?.reportText ?? selectedDescription(in: question)?.label ?? "")
    }
}

struct EmployeeAnswer: Equatable, Sendable {
    var mode = ""
    var line = EmployeePerson()
    var checkout = EmployeePerson()
    init(value: AnswerValue?) {
        let fields = value?.fieldsValue ?? [:]
        mode = fields["mode"]?.textValue ?? ""
        line = EmployeePerson(value: fields["line"])
        checkout = EmployeePerson(value: fields["checkout"])
    }
    var value: AnswerValue { .fields(["mode": .text(mode), "line": line.value, "checkout": checkout.value]) }
    var checkoutPerson: EmployeePerson { mode == "two" ? checkout : line }
    func isComplete(in question: QuestionDefinition) -> Bool {
        (mode == "one" || mode == "two") && line.isComplete(in: question)
            && (mode != "two" || checkout.isComplete(in: question))
    }
}

extension AnswerValue {
    var textValue: String? { if case .text(let value) = self { value } else { nil } }
    var fieldsValue: [String: AnswerValue]? { if case .fields(let value) = self { value } else { nil } }
    var choicesValue: [String]? {
        switch self {
        case .choices(let values): values
        case .fields(let fields): fields["selection"]?.choicesValue
        default: nil
        }
    }
}
