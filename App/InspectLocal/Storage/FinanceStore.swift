import Foundation
import SwiftData

extension LocalStore {
    func financeEntry(_ id: UUID) throws -> FinanceEntryValue? {
        try financeRecord(id).map { FinanceEntryValue(operation: try FinanceOperation.decode($0.data), version: $0.version) }
    }
    func financeRecord(_ id: UUID) throws -> StorageV5.FinanceEntry? {
        try context.fetch(FetchDescriptor<StorageV5.FinanceEntry>(predicate: #Predicate { $0.id == id })).first
    }
    func financePage(range: FinanceRange, limit: Int = 50, offset: Int = 0) throws -> [FinanceEntryValue] {
        let start = range.start, end = range.end, opening = FinanceKind.opening.rawValue
        var query = FetchDescriptor<StorageV5.FinanceEntry>(predicate: #Predicate {
            $0.date >= start && $0.date < end && $0.kind != opening
        }, sortBy: [SortDescriptor(\.date, order: .reverse), SortDescriptor(\.id)])
        query.fetchLimit = max(1, limit); query.fetchOffset = max(0, offset)
        return try context.fetch(query).map { FinanceEntryValue(operation: try FinanceOperation.decode($0.data), version: $0.version) }
    }
    func financeHistory(_ id: UUID, limit: Int = 50) throws -> [FinanceRevisionValue] {
        var query = FetchDescriptor<StorageV5.FinanceRevision>(predicate: #Predicate { $0.operationID == id }, sortBy: [SortDescriptor(\.version, order: .reverse)])
        query.fetchLimit = max(1, limit)
        return try context.fetch(query).map(\.value)
    }
    // Bounded read contexts, revision check and cooperative cancellation between pages.
    func scanFinanceEntries(sortBy: [SortDescriptor<StorageV5.FinanceEntry>] = [SortDescriptor(\.id)], _ action: (FinanceOperation) throws -> Void) async throws {
        let expected = revision
        var offset = 0
        while true {
            try Task.checkCancellation()
            guard revision == expected else { throw FinanceError.changed }
            let page = ModelContext(container); page.autosaveEnabled = false
            var query = FetchDescriptor<StorageV5.FinanceEntry>(sortBy: sortBy)
            query.fetchOffset = offset; query.fetchLimit = 64
            let rows = try page.fetch(query)
            for row in rows { try action(FinanceOperation.decode(row.data)) }
            if rows.count < 64 { break }
            offset += rows.count; await Task.yield()
        }
    }
    func financeReport(range: FinanceRange, replacing: FinanceOperation? = nil) async throws -> FinanceReport {
        var accumulator = FinanceAccumulator()
        try await scanFinanceEntries { op in
            if op.id != replacing?.id { accumulator.add(op, range: range) }
        }
        if let replacing { accumulator.add(replacing, range: range) }
        return try accumulator.report()
    }
    func saveFinance(_ operation: FinanceOperation, expectedVersion: Int?, reason: String) async throws {
        try requireSaved(); try operation.validate(); try validateFinanceLinks(operation)
        let existing = try financeRecord(operation.id)
        guard existing?.version == expectedVersion, (existing?.version ?? 0) < Int.max else { throw FinanceError.changed }
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2000 else { throw FinanceError.reason }
        let data = try JSONEncoder().encode(operation), expected = revision
        _ = try await financeReport(range: FinanceRange(from: .now, through: .now), replacing: operation)
        try Task.checkCancellation()
        guard expected == revision else { throw FinanceError.changed }
        try requireSaved(); try validateFinanceLinks(operation)
        let version = (existing?.version ?? 0) + 1
        let event = FinanceRevisionValue(id: UUID(), operationID: operation.id, version: version, data: data, reason: trimmed, recordedAt: .now)
        if let existing {
            existing.data = data; existing.version = version; existing.date = operation.date; existing.kind = operation.kind.rawValue
        } else { context.insert(StorageV5.FinanceEntry(operation: operation, version: version, data: data)) }
        context.insert(StorageV5.FinanceRevision(event, operation: operation))
        try persist()
    }
    func validateFinanceLinks(_ op: FinanceOperation) throws {
        if let id = op.runID {
            guard try context.fetchCount(FetchDescriptor<StorageV3.InspectionRun>(predicate: #Predicate { $0.id == id })) == 1 else { throw FinanceError.link }
        }
        if let id = op.visitID {
            guard let runID = op.runID else { throw FinanceError.link }
            guard try context.fetchCount(FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.id == id && $0.runID == runID })) == 1 else { throw FinanceError.link }
        }
    }
    func hasFinance(runID: UUID) throws -> Bool {
        try context.fetchCount(FetchDescriptor<StorageV5.FinanceRevision>(predicate: #Predicate { $0.runID == runID })) > 0
    }
    func hasFinance(visitID: UUID) throws -> Bool {
        try context.fetchCount(FetchDescriptor<StorageV5.FinanceRevision>(predicate: #Predicate { $0.visitID == visitID })) > 0
    }
    func financeRunChoices(search: String = "", limit: Int = 50) async throws -> [InspectionRunValue] {
        let search = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if search.isEmpty { return try runs(limit: limit) }
        if let id = UUID(uuidString: search) {
            let rows = try context.fetch(FetchDescriptor<StorageV3.InspectionRun>(predicate: #Predicate { $0.id == id }))
            return try rows.map { try run(id: $0.id) }
        }
        for format in ["yyyy-MM-dd", "dd.MM.yyyy"] {
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = WorkDate.timeZone
            formatter.dateFormat = format; formatter.isLenient = false
            if let date = formatter.date(from: search), formatter.string(from: date) == search {
                let start = WorkDate.day(date), end = WorkDate.calendar.date(byAdding: .day, value: 1, to: start)!
                var query = FetchDescriptor<StorageV3.InspectionRun>(predicate: #Predicate { $0.date >= start && $0.date < end },
                    sortBy: [SortDescriptor(\.date, order: .reverse), SortDescriptor(\.id)])
                query.fetchLimit = max(1, limit)
                return try context.fetch(query).map { try run(id: $0.id) }
            }
        }
        let expected = revision
        var matches: Set<UUID> = [], offset = 0
        // Matching visits can contain large report snapshots. Release each bounded read context.
        while true {
            try Task.checkCancellation(); guard revision == expected else { throw FinanceError.changed }
            let page = ModelContext(container); page.autosaveEnabled = false
            var query = FetchDescriptor<StorageV1.Visit>(predicate: #Predicate {
                $0.address.localizedStandardContains(search) || $0.cafeName.localizedStandardContains(search)
            }, sortBy: [SortDescriptor(\.id)])
            query.fetchOffset = offset; query.fetchLimit = 64
            let rows = try page.fetch(query); matches.formUnion(rows.map(\.runID))
            if rows.count < 64 { break }
            offset += rows.count; await Task.yield()
        }
        guard !matches.isEmpty else { return [] }
        var result: [InspectionRunValue] = []; offset = 0
        while true {
            try Task.checkCancellation(); guard revision == expected else { throw FinanceError.changed }
            let page = ModelContext(container); page.autosaveEnabled = false
            var query = FetchDescriptor<StorageV3.InspectionRun>(sortBy: [SortDescriptor(\.date, order: .reverse), SortDescriptor(\.id)])
            query.fetchOffset = offset; query.fetchLimit = 64
            let rows = try page.fetch(query)
            for row in rows where matches.contains(row.id) {
                result.append(try run(id: row.id))
                if result.count >= max(1,limit) { return result }
            }
            if rows.count < 64 { break }
            offset += rows.count; await Task.yield()
        }
        return result
    }

    func validateFinanceGraph() async throws {
        try await backupRows(FetchDescriptor<StorageV5.FinanceEntry>(sortBy: [SortDescriptor(\.id)])) { row in
            let op = try FinanceOperation.decode(row.data)
            try op.validate(); try self.validateFinanceLinks(op)
            guard op.id == row.id, op.date == row.date, op.kind.rawValue == row.kind, row.version >= 1 else { throw BackupError.invalidGraph }
            let id = row.id, version = row.version
            let count = try self.context.fetchCount(FetchDescriptor<StorageV5.FinanceRevision>(predicate: #Predicate { $0.operationID == id }))
            let last = try self.context.fetch(FetchDescriptor<StorageV5.FinanceRevision>(predicate: #Predicate { $0.operationID == id && $0.version == version })).first
            guard count == version, last?.data == row.data else { throw BackupError.invalidGraph }
        }
        try await backupRows(FetchDescriptor<StorageV5.FinanceRevision>(sortBy: [SortDescriptor(\.key)])) { row in
            let op = try FinanceOperation.decode(row.data)
            try op.validate(); try self.validateFinanceLinks(op)
            guard let current = try self.financeRecord(row.operationID), row.version >= 1, row.version <= current.version,
                  row.operationID == op.id, row.runID == op.runID, row.visitID == op.visitID,
                  row.key == row.operationID.uuidString + ":" + String(row.version), validBackupDate(row.recordedAt),
                  !row.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, row.reason.count <= 2000 else { throw BackupError.invalidGraph }
        }
        _ = try await financeReport(range: FinanceRange(from: .now, through: .now))
    }
}
