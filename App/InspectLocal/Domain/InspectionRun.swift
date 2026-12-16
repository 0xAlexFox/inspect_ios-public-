import Foundation

enum WorkDate {
    static let timeZone = TimeZone(identifier: "Europe/Moscow")!
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = timeZone
        return value
    }
    static func day(_ date: Date) -> Date { calendar.startOfDay(for: date) }
    static func title(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .omitted,
            locale: Locale(identifier: "ru_RU"), calendar: calendar, timeZone: timeZone))
    }
}

enum RunState: String, Sendable { case active, completed }
enum VisitState: String, Sendable {
    case planned, draft, skipped, completed
    var title: String {
        switch self {
        case .planned: "Не начато"
        case .draft: "Черновик"
        case .skipped: "Пропущено"
        case .completed: "Завершено"
        }
    }
    var symbol: String {
        switch self {
        case .planned: "circle"
        case .draft: "pencil.circle"
        case .skipped: "minus.circle"
        case .completed: "checkmark.circle.fill"
        }
    }
}

struct InspectionRunValue: Identifiable, Sendable {
    let id: UUID
    var date: Date
    var state: RunState
    var visitCount: Int
}

struct RunVisitValue: Identifiable, Sendable {
    let id: UUID
    let runID: UUID
    let cafe: CafeValue
    var position: Int
    var state: VisitState
}

enum RunError: LocalizedError {
    case missingRun, missingVisit, invalidSelection, archivedCafe, closedRun
    case invalidOrder, protectedVisit, incompleteDrafts, invalidState
    var errorDescription: String? {
        switch self {
        case .missingRun: "Выезд не найден."
        case .missingVisit: "Точка выезда не найдена."
        case .invalidSelection: "Выберите хотя бы одну точку без повторов."
        case .archivedCafe: "Архивную точку нельзя добавить в выезд. Обновите выбор."
        case .closedRun: "Сначала откройте выезд заново."
        case .invalidOrder: "Состав выезда изменился. Обновите список и повторите действие."
        case .protectedVisit: "Удалить можно только нетронутую точку. Начатые и завершённые отчёты сохраняются."
        case .incompleteDrafts: "В выезде есть неполные отчёты. Завершите или явно пропустите их."
        case .invalidState: "Состояние записи не распознано. Данные сохранены без изменений."
        }
    }
}
