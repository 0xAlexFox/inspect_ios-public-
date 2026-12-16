import Foundation

struct BackupHeader: Codable, Equatable, Sendable {
    var product = "InspectLocal"
    var format = 1
    var schema = 5
    var createdAt = Date.now
}
struct BackupFooter: Codable, Sendable { var records: Int; var sha256: String }
struct BackupPreferences: Codable, Sendable { var theme: String; var recipient: String }
struct BackupQuestionnaire: Codable, Sendable { var id: UUID; var title: String; var data: Data; var updatedAt: Date }
struct BackupCafe: Codable, Sendable { var value: CafeValue; var updatedAt: Date }
struct BackupReceipt: Codable, Sendable { var sourceTag: String; var count: Int; var importedAt: Date }
struct BackupRun: Codable, Sendable { var id: UUID; var date: Date; var state: String; var updatedAt: Date }
struct BackupVisit: Codable, Sendable {
    var id: UUID; var runID: UUID; var cafeID: UUID; var cafeName: String; var address: String
    var position: Int; var state: String; var content: Data; var updatedAt: Date
}
struct BackupLocation: Codable, Sendable { var visitID: UUID; var data: Data }
struct BackupCompletion: Codable, Sendable {
    var visitID: UUID; var runID: UUID; var workDate: Date; var completedAt: Date
    var cafeName: String; var address: String; var text: String
}

struct BackupFinanceEntry: Codable, Sendable { var id: UUID; var version: Int; var data: Data }

enum BackupRecord: Codable, Sendable {
    case header(BackupHeader), preferences(BackupPreferences), questionnaire(BackupQuestionnaire)
    case cafe(BackupCafe), receipt(BackupReceipt), run(BackupRun), visit(BackupVisit)
    case location(BackupLocation), completion(BackupCompletion), footer(BackupFooter)
    case financeEntry(BackupFinanceEntry), financeRevision(FinanceRevisionValue)
}

struct BackupSummary: Equatable, Sendable {
    var createdAt: Date
    var cafes: Int
    var runs: Int
    var visits: Int
    var reports: Int
    var financeOperations: Int = 0
    var financeRevisions: Int = 0
}

enum BackupError: LocalizedError {
    case invalidArchive, unsupportedVersion, invalidGraph, duplicateRecord, unsavedChanges
    case insufficientSpace, missingStore, retiredStore, noPrevious, staleSelection, dataChanged, archiveTooLarge
    var errorDescription: String? {
        switch self {
        case .invalidArchive: "Файл повреждён или не является резервной копией Inspect. Текущие данные не изменены."
        case .archiveTooLarge: "Копия превышает поддерживаемый размер: до 2 ГБ на файл и до 32 МиБ на запись. Рабочие данные сохранены."
        case .unsupportedVersion: "Версия резервной копии не поддерживается этим приложением. Текущие данные не изменены."
        case .invalidGraph: "В данных обнаружены нарушенные связи или некорректные записи. Текущие данные не заменены."
        case .duplicateRecord: "В архиве обнаружены повторяющиеся записи. Текущие данные не изменены."
        case .unsavedChanges: "Есть несохранённые изменения. Повторите их сохранение перед работой с резервной копией или очисткой."
        case .insufficientSpace: "На iPhone недостаточно свободного места для безопасной подготовки. Освободите место и повторите; текущие данные сохранены."
        case .missingStore: "Не удалось найти выбранную рабочую базу. Файлы не удалены; восстановите проверенную резервную копию."
        case .retiredStore: "Данные были переключены. Откройте экран заново."
        case .noPrevious: "Предыдущая версия данных недоступна. Текущая база не изменена."
        case .dataChanged: "Данные изменились во время подготовки. Повторите операцию; рабочая база не заменена."
        case .staleSelection: "Состав выбранного периода изменился. Обновите предварительный просмотр очистки."
        }
    }
}
