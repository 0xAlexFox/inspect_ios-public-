import Foundation

enum FinanceError: LocalizedError {
    case amount, split, link, changed, overflow, invalid, reason, protected, exportLimit
    var errorDescription: String? {
        switch self {
        case .exportLimit: "Отчёт превышает предел формата таблицы. Выберите меньший период; финансовые данные сохранены."
        case .amount: "Введите сумму в рублях, не более двух знаков после запятой. Сумма операции должна быть положительной."
        case .split: "Сумма частей выплаты должна совпадать с общей суммой; части не могут быть отрицательными."
        case .link: "Выберите выезд; точка должна принадлежать этому выезду."
        case .changed: "Данные изменились. Откройте запись заново."
        case .overflow: "Итог выходит за поддерживаемый диапазон сумм. Данные не изменены."
        case .invalid: "Некорректная финансовая запись. Данные не изменены."
        case .reason: "Укажите причину исправления или отмены."
        case .protected: "Запись связана с финансами или историей исправлений и не может быть удалена."
        }
    }
}

enum Money {
    static func parse(_ text: String, signed: Bool = false) throws -> Int64 {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00a0}", with: "").replacingOccurrences(of: "\u{202f}", with: "")
        let pattern = signed ? "^[+-]?[0-9]+([.,][0-9]{1,2})?$" : "^[0-9]+([.,][0-9]{1,2})?$"
        guard value.range(of: pattern, options: .regularExpression) != nil else { throw FinanceError.amount }
        let negative = value.hasPrefix("-")
        let unsigned = value.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
        let parts = unsigned.replacingOccurrences(of: ",", with: ".").split(separator: ".")
        let digits = String(parts[0]) + (parts.count == 2 ? String(parts[1]).padding(toLength: 2, withPad: "0", startingAt: 0) : "00")
        guard let cents = Int64((negative ? "-" : "") + digits) else { throw FinanceError.overflow }
        return cents
    }
    static func input(_ cents: Int64) -> String { NSDecimalNumber(decimal: Decimal(cents) / 100).stringValue }
    static func title(_ cents: Int64) -> String { title(Decimal(cents)) }
    static func title(_ cents: Decimal) -> String {
        let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "ru_RU")
        formatter.numberStyle = .currency; formatter.currencyCode = "RUB"
        return formatter.string(from: NSDecimalNumber(decimal: cents / 100)) ?? NSDecimalNumber(decimal: cents / 100).stringValue
    }
    static func integer(_ value: Decimal) throws -> Int64 {
        let result = NSDecimalNumber(decimal: value).int64Value
        guard Decimal(result) == value else { throw FinanceError.overflow }
        return result
    }
}

enum FinanceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case advance, expense, accrual, payment, returned, opening
    var id: String { rawValue }
    var title: String {
        switch self {
        case .advance: "Получены проверочные деньги"
        case .expense: "Расход на покупку"
        case .accrual: "Начислено за работу"
        case .payment: "Получена выплата"
        case .returned: "Возвращён остаток"
        case .opening: "Начальные остатки"
        }
    }
    var needsRun: Bool { self == .expense || self == .accrual }
}

struct FinanceOperation: Codable, Equatable, Identifiable, Sendable {
    static let openingID = UUID(uuidString: "B67048D4-8FDC-4000-8000-000000000001")!
    var id = UUID()
    var kind: FinanceKind = .advance
    var date = WorkDate.day(.now)
    var amount: Int64 = 0
    var work: Int64 = 0
    var reimbursement: Int64 = 0
    var advance: Int64 = 0
    var openingP: Int64 = 0
    var openingW: Int64 = 0
    var runID: UUID?
    var visitID: UUID?
    var note = ""
    var cancelled = false
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 65536 else { throw FinanceError.invalid }
        return try JSONDecoder().decode(Self.self, from: data)
    }
    func validate() throws {
        guard validBackupDate(date), date == WorkDate.day(date), note.count <= 4000 else { throw FinanceError.invalid }
        if kind == .opening {
            guard id == Self.openingID, !cancelled, runID == nil, visitID == nil,
                  amount == 0, work == 0, reimbursement == 0, advance == 0 else { throw FinanceError.invalid }
        } else {
            guard id != Self.openingID, amount > 0, openingP == 0, openingW == 0 else { throw FinanceError.amount }
            if kind == .payment {
                guard work >= 0, reimbursement >= 0, advance >= 0,
                      Decimal(work) + Decimal(reimbursement) + Decimal(advance) == Decimal(amount) else { throw FinanceError.split }
            } else if work != 0 || reimbursement != 0 || advance != 0 { throw FinanceError.invalid }
            if kind.needsRun && runID == nil { throw FinanceError.link }
            if visitID != nil && (runID == nil || kind != .expense) { throw FinanceError.link }
        }
    }
    var delta: (p: Decimal, w: Decimal) {
        guard !cancelled else { return (0, 0) }
        switch kind {
        case .advance: return (Decimal(amount), 0)
        case .expense, .returned: return (-Decimal(amount), 0)
        case .accrual: return (0, Decimal(amount))
        case .payment: return (Decimal(reimbursement) + Decimal(advance), -Decimal(work))
        case .opening: return (Decimal(openingP), Decimal(openingW))
        }
    }
}

struct FinanceBalance: Equatable, Sendable {
    var p: Int64 = 0
    var w: Int64 = 0
    var debt: Int64 { get throws { try Money.integer(Decimal(w) - Decimal(p)) } }
    static func from(_ p: Decimal, _ w: Decimal) throws -> Self {
        let value = Self(p: try Money.integer(p), w: try Money.integer(w)); _ = try value.debt; return value
    }
}

struct FinanceRange: Equatable, Sendable {
    var start: Date
    var end: Date // exclusive Moscow day boundary
    init(from: Date, through: Date) throws {
        guard validBackupDate(from), validBackupDate(through) else { throw FinanceError.invalid }
        start = WorkDate.day(from)
        guard let next = WorkDate.calendar.date(byAdding: .day, value: 1, to: WorkDate.day(through)), next > start else { throw FinanceError.invalid }
        end = next
    }
}
struct FinanceReport: Equatable, Sendable {
    var all = FinanceBalance()
    var before = FinanceBalance()
    var movement = FinanceBalance()
    var closing = FinanceBalance()
    var operations = 0
    var cancelled = 0
}
struct FinanceAccumulator {
    var allP: Decimal = 0, allW: Decimal = 0, beforeP: Decimal = 0, beforeW: Decimal = 0, changeP: Decimal = 0, changeW: Decimal = 0
    var operations = 0, cancelled = 0
    mutating func add(_ op: FinanceOperation, range: FinanceRange) {
        let delta = op.delta
        allP += delta.p; allW += delta.w
        if op.kind == .opening || op.date < range.start { beforeP += delta.p; beforeW += delta.w }
        else if op.date < range.end {
            if op.cancelled { cancelled += 1 } else { operations += 1 }
            changeP += delta.p; changeW += delta.w
        }
    }
    func report() throws -> FinanceReport {
        try FinanceReport(all: .from(allP, allW), before: .from(beforeP, beforeW), movement: .from(changeP, changeW),
            closing: .from(beforeP + changeP, beforeW + changeW), operations: operations, cancelled: cancelled)
    }
}
struct FinanceEntryValue: Identifiable, Sendable { var operation: FinanceOperation; var version: Int; var id: UUID { operation.id } }
struct FinanceRevisionValue: Codable, Identifiable, Sendable {
    var id: UUID
    var operationID: UUID
    var version: Int
    var data: Data
    var reason: String
    var recordedAt: Date
}
