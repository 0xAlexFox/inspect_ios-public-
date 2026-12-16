import Foundation

struct ReportMessageDraft: Identifiable, Equatable {
    let id = UUID()
    let recipient: String
    let text: String
    init(recipient: String, text: String) throws {
        let trimmed = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "+0123456789 ()-\u{00a0}")
        let number = trimmed.filter { $0.isASCII && ($0.isNumber || $0 == "+") }
        let digits = number.filter(\.isNumber)
        guard trimmed.unicodeScalars.allSatisfy(allowed.contains), (3...15).contains(digits.count),
              !number.dropFirst().contains("+"), !number.isEmpty else { throw MessageDraftError.invalidRecipient }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CompletionError.emptyText }
        self.recipient = number; self.text = text
    }
}

enum MessageDraftError: LocalizedError {
    case invalidRecipient
    var errorDescription: String? { "Укажите номер получателя в настройках: цифры и, при необходимости, + в начале." }
}
