import Foundation
import SwiftData

struct HistorySelection: Equatable, Sendable {
    var start: Date
    var end: Date
    var runIDs: Set<UUID>
    var visits: Int
    var reports: Int
    var protectedRuns: Int
    var revision: UInt64
}

extension LocalStore {
    func historySelection(from start: Date, through lastDay: Date) throws -> HistorySelection {
        let first = WorkDate.day(start)
        guard let end = WorkDate.calendar.date(byAdding: .day, value: 1, to: WorkDate.day(lastDay)), first < end else { throw BackupError.staleSelection }
        let rows = try context.fetch(FetchDescriptor<StorageV3.InspectionRun>(predicate: #Predicate { $0.date >= first && $0.date < end }))
        var ids: Set<UUID> = [], visits = 0, reports = 0, protected = 0
        for run in rows {
            let id = run.id
            guard run.state == RunState.completed.rawValue, try !hasFinance(runID: id) else { protected += 1; continue }
            let outside = try context.fetchCount(FetchDescriptor<StorageV4.CompletedReport>(predicate: #Predicate {
                $0.runID == id && ($0.workDate < first || $0.workDate >= end)
            }))
            guard outside == 0 else { protected += 1; continue }
            ids.insert(id)
            visits += try context.fetchCount(FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.runID == id }))
            reports += try context.fetchCount(FetchDescriptor<StorageV4.CompletedReport>(predicate: #Predicate { $0.runID == id }))
        }
        return HistorySelection(start: first, end: end, runIDs: ids, visits: visits, reports: reports, protectedRuns: protected, revision: revision)
    }
}

extension StorageRepository {
    func prepareCleanup(store: LocalStore, selection: HistorySelection) async throws -> PreparedRestore {
        try store.requireSaved()
        let last = selection.end.addingTimeInterval(-1)
        guard !selection.runIDs.isEmpty,
              try store.historySelection(from: selection.start, through: last) == selection else { throw BackupError.staleSelection }
        let file = try await export(store)
        defer { try? FileManager.default.removeItem(at: file) }
        let candidate = try await prepareRestore(from: file, excludingRuns: selection.runIDs)
        guard store.revision == selection.revision else { discard(candidate); throw BackupError.staleSelection }
        return candidate
    }
}
