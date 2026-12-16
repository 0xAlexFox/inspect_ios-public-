import Foundation
import SwiftData

extension LocalStore {
    func runs(limit: Int = 50) throws -> [InspectionRunValue] {
        var query = FetchDescriptor<StorageV3.InspectionRun>(sortBy: [SortDescriptor(\.date, order: .reverse), SortDescriptor(\.id)])
        query.fetchLimit = max(1, limit)
        return try context.fetch(query).map { try runValue($0) }
    }

    func run(id: UUID) throws -> InspectionRunValue { try runValue(runRecord(id)) }

    @discardableResult func createRun(date: Date, cafeIDs: [UUID], questionnaire: QuestionnaireSnapshot) throws -> UUID {
        let cafes = try selectedCafes(cafeIDs)
        try questionnaire.validate()
        let content = try JSONEncoder().encode(VisitContent(questionnaire: questionnaire))
        let run = StorageV3.InspectionRun(id: UUID(), date: date)
        // Encode all values before inserting, so even encoding/validation failures leave no partial mutation.
        let locations = try cafes.map { try JSONEncoder().encode($0) }
        context.insert(run)
        for (index, cafe) in cafes.enumerated() {
            insertVisit(runID: run.id, cafe: cafe, position: index, content: content, location: locations[index])
        }
        try persist()
        return run.id
    }

    func addRunCafes(runID: UUID, cafeIDs: [UUID], questionnaire: QuestionnaireSnapshot) throws {
        let run = try editableRun(runID)
        let existing = try visitRecords(runID)
        let cafes = try selectedCafes(cafeIDs)
        guard Set(existing.map(\.cafeID)).isDisjoint(with: cafeIDs) else { throw RunError.invalidSelection }
        try questionnaire.validate()
        let content = try JSONEncoder().encode(VisitContent(questionnaire: questionnaire))
        let locations = try cafes.map { try JSONEncoder().encode($0) }
        let start = (existing.map(\.position).max() ?? -1) + 1
        for (index, cafe) in cafes.enumerated() {
            insertVisit(runID: runID, cafe: cafe, position: start + index, content: content, location: locations[index])
        }
        run.updatedAt = .now
        try persist()
    }

    func runVisits(runID: UUID) throws -> [RunVisitValue] {
        _ = try runRecord(runID)
        return try visitRecords(runID).map { row in
            guard let state = VisitState(rawValue: row.state) else { throw RunError.invalidState }
            let visitID = row.id
            let query = FetchDescriptor<StorageV3.VisitLocation>(predicate: #Predicate { $0.visitID == visitID })
            let cafe: CafeValue
            if let location = try context.fetch(query).first {
                cafe = try JSONDecoder().decode(CafeValue.self, from: location.snapshotData)
            } else {
                // Legacy visits have no frozen coordinates. Never silently use today's directory location.
                cafe = CafeValue(id: row.cafeID, name: row.cafeName, address: row.address, isArchived: false)
            }
            return RunVisitValue(id: row.id, runID: row.runID, cafe: cafe, position: row.position, state: state)
        }
    }

    func reorderRun(runID: UUID, visitIDs: [UUID]) throws {
        let run = try editableRun(runID), rows = try visitRecords(runID)
        guard visitIDs.count == rows.count, Set(visitIDs).count == rows.count,
              Set(visitIDs) == Set(rows.map(\.id)) else { throw RunError.invalidOrder }
        let positions = Dictionary(uniqueKeysWithValues: visitIDs.enumerated().map { ($0.element, $0.offset) })
        for row in rows { row.position = positions[row.id]! }
        run.updatedAt = .now
        try persist()
    }

    func changeRunDate(runID: UUID, date: Date) throws {
        let run = try editableRun(runID)
        run.date = WorkDate.day(date); run.updatedAt = .now
        try persist()
    }

    func removeRunVisit(runID: UUID, visitID: UUID) throws {
        let run = try editableRun(runID), rows = try visitRecords(runID)
        guard let row = rows.first(where: { $0.id == visitID }) else { throw RunError.missingVisit }
        guard try !hasFinance(visitID: visitID) else { throw FinanceError.protected }
        guard try isUntouched(row) else { throw RunError.protectedVisit }
        let query = FetchDescriptor<StorageV3.VisitLocation>(predicate: #Predicate { $0.visitID == visitID })
        for location in try context.fetch(query) { context.delete(location) }
        context.delete(row)
        for (index, remaining) in rows.filter({ $0.id != visitID }).enumerated() { remaining.position = index }
        run.updatedAt = .now
        try persist()
    }

    func skipRunVisit(runID: UUID, visitID: UUID, skip: Bool) throws {
        let run = try editableRun(runID)
        guard let row = try visitRecords(runID).first(where: { $0.id == visitID }) else { throw RunError.missingVisit }
        guard let state = VisitState(rawValue: row.state), state != .completed else { throw RunError.protectedVisit }
        if skip { row.state = VisitState.skipped.rawValue }
        else {
            let content = try visitContent(id: visitID)
            row.state = hasDraft(content) ? VisitState.draft.rawValue : VisitState.planned.rawValue
        }
        row.updatedAt = .now; run.updatedAt = .now
        try persist()
    }

    func finishRun(runID: UUID) throws {
        let run = try editableRun(runID), rows = try visitRecords(runID)
        for row in rows {
            guard let state = VisitState(rawValue: row.state) else { throw RunError.invalidState }
            if state == .planned || state == .draft {
                let content = try visitContent(id: row.id)
                if state == .draft || hasDraft(content) { throw RunError.incompleteDrafts }
            }
        }
        for row in rows where row.state == VisitState.planned.rawValue || row.state == VisitState.draft.rawValue {
            let content = try visitContent(id: row.id)
            row.state = (row.state == VisitState.draft.rawValue || hasDraft(content))
                ? VisitState.draft.rawValue : VisitState.skipped.rawValue
        }
        run.state = RunState.completed.rawValue; run.updatedAt = .now
        try persist()
    }

    func reopenRun(runID: UUID) throws {
        let run = try runRecord(runID)
        guard RunState(rawValue: run.state) == .completed else { throw RunError.invalidState }
        run.state = RunState.active.rawValue; run.updatedAt = .now
        try persist()
    }

    func deleteUntouchedRun(runID: UUID) throws {
        guard try !hasFinance(runID: runID) else { throw FinanceError.protected }
        let run = try editableRun(runID), rows = try visitRecords(runID)
        for row in rows { guard try isUntouched(row) else { throw RunError.protectedVisit } }
        let ids = Set(rows.map(\.id))
        let locations = try context.fetch(FetchDescriptor<StorageV3.VisitLocation>()).filter { ids.contains($0.visitID) }
        for location in locations { context.delete(location) }
        for row in rows { context.delete(row) }
        context.delete(run)
        try persist()
    }

    private func selectedCafes(_ ids: [UUID]) throws -> [CafeValue] {
        guard !ids.isEmpty, Set(ids).count == ids.count else { throw RunError.invalidSelection }
        return try ids.map {
            let value = try cafe(id: $0)
            guard !value.isArchived else { throw RunError.archivedCafe }
            return value
        }
    }
    private func insertVisit(runID: UUID, cafe: CafeValue, position: Int, content: Data, location: Data) {
        let row = StorageV1.Visit(id: UUID(), runID: runID, cafeID: cafe.id,
            cafeName: cafe.name, address: cafe.address, contentData: content)
        row.state = VisitState.planned.rawValue; row.position = position
        context.insert(row)
        context.insert(StorageV3.VisitLocation(visitID: row.id, snapshotData: location))
    }
    private func runRecord(_ id: UUID) throws -> StorageV3.InspectionRun {
        let query = FetchDescriptor<StorageV3.InspectionRun>(predicate: #Predicate { $0.id == id })
        guard let row = try context.fetch(query).first else { throw RunError.missingRun }
        return row
    }
    private func editableRun(_ id: UUID) throws -> StorageV3.InspectionRun {
        let row = try runRecord(id)
        guard let state = RunState(rawValue: row.state) else { throw RunError.invalidState }
        guard state == .active else { throw RunError.closedRun }
        return row
    }
    private func visitRecords(_ runID: UUID) throws -> [StorageV1.Visit] {
        try context.fetch(FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.runID == runID },
            sortBy: [SortDescriptor(\.position), SortDescriptor(\.id)]))
    }
    private func runValue(_ row: StorageV3.InspectionRun) throws -> InspectionRunValue {
        guard let state = RunState(rawValue: row.state) else { throw RunError.invalidState }
        let id = row.id
        let count = try context.fetchCount(FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.runID == id }))
        return InspectionRunValue(id: id, date: row.date, state: state, visitCount: count)
    }
    private func hasDraft(_ content: VisitContent) -> Bool {
        !content.answers.isEmpty || !content.generatedText.isEmpty || content.manualText != nil
    }
    private func isUntouched(_ row: StorageV1.Visit) throws -> Bool {
        guard row.state == VisitState.planned.rawValue else { return false }
        return !hasDraft(try visitContent(id: row.id))
    }
}
