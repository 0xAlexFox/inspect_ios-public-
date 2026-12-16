import Foundation
import SwiftData

extension LocalStore {
    @discardableResult func completeReport(id: UUID, now: Date = .now) throws -> CompletedReportValue {
        let row = try editableVisit(id: id)
        guard pendingReportEdits[id] == nil else { throw CompletionError.unsavedChanges }
        let content = try visitContent(id: id)
        try CompletionError.validate(content)
        let run = try run(id: row.runID)
        guard let visit = try runVisits(runID: run.id).first(where: { $0.id == id }) else { throw RunError.missingVisit }
        guard try completedReport(id: id) == nil else { throw ReportError.readOnly }
        let record = StorageV4.CompletedReport(visit: visit, workDate: run.date, completedAt: now,
                                             text: content.manualText ?? content.generatedText)
        context.insert(record)
        row.state = VisitState.completed.rawValue; row.updatedAt = now
        try persist()
        return completedValue(record)
    }

    func completedReport(id: UUID) throws -> CompletedReportValue? {
        let query = FetchDescriptor<StorageV4.CompletedReport>(predicate: #Predicate { $0.visitID == id })
        return try context.fetch(query).first.map(completedValue)
    }

    // Search and date filtering execute in SQLite; only one bounded page is materialized.
    func completedReports(address: String = "", day: Date? = nil, limit: Int = 50) throws -> [CompletedReportValue] {
        let key = cafeSearchKey(address)
        let start = day.map(WorkDate.day) ?? .distantPast
        let end = day.flatMap { WorkDate.calendar.date(byAdding: .day, value: 1, to: WorkDate.day($0)) } ?? .distantFuture
        var query = FetchDescriptor<StorageV4.CompletedReport>(predicate: #Predicate {
            (key.isEmpty || $0.searchKey.contains(key)) && $0.workDate >= start && $0.workDate < end
        }, sortBy: [SortDescriptor(\.workDate, order: .reverse), SortDescriptor(\.completedAt, order: .reverse), SortDescriptor(\.visitID)])
        query.fetchLimit = max(1, limit)
        return try context.fetch(query).map(completedValue)
    }

    private func completedValue(_ row: StorageV4.CompletedReport) -> CompletedReportValue {
        CompletedReportValue(id: row.visitID, runID: row.runID, workDate: row.workDate, completedAt: row.completedAt,
                             cafeName: row.cafeName, address: row.address, text: row.text)
    }
}
