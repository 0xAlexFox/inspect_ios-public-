import Foundation
import SwiftData

extension LocalStore {
    func requireSaved() throws {
        guard !isRetired else { throw BackupError.retiredStore }
        guard pendingReportEdits.isEmpty, !context.hasChanges else { throw BackupError.unsavedChanges }
    }

    func exportBackup(to url: URL, header: BackupHeader = BackupHeader()) async throws -> BackupSummary {
        try requireSaved()
        let expectedRevision = revision
        let summary = try await validateBackupGraph(createdAt: header.createdAt)
        guard revision == expectedRevision else { throw BackupError.dataChanged }
        let writer = try BackupWriter(url: url, header: header)
        do {
            try await backupRows(FetchDescriptor<StorageV1.Preferences>(sortBy: [SortDescriptor(\.key)])) {
                try writer.append(.preferences(BackupPreferences(theme: $0.theme, recipient: $0.recipient)))
            }
            try await backupRows(FetchDescriptor<StorageV1.Questionnaire>(sortBy: [SortDescriptor(\.id)])) {
                try writer.append(.questionnaire(BackupQuestionnaire(id: $0.id, title: $0.title, data: $0.snapshotData, updatedAt: $0.updatedAt)))
            }
            try await backupRows(FetchDescriptor<StorageV2.Cafe>(sortBy: [SortDescriptor(\.id)])) {
                try writer.append(.cafe(BackupCafe(value: $0.value, updatedAt: $0.updatedAt)))
            }
            try await backupRows(FetchDescriptor<StorageV2.DirectoryImport>(sortBy: [SortDescriptor(\.key)])) {
                try writer.append(.receipt(BackupReceipt(sourceTag: $0.sourceTag, count: $0.count, importedAt: $0.importedAt)))
            }
            try await backupRows(FetchDescriptor<StorageV3.InspectionRun>(sortBy: [SortDescriptor(\.id)])) {
                try writer.append(.run(BackupRun(id: $0.id, date: $0.date, state: $0.state, updatedAt: $0.updatedAt)))
            }
            try await backupRows(FetchDescriptor<StorageV1.Visit>(sortBy: [SortDescriptor(\.id)])) {
                try writer.append(.visit(BackupVisit(id: $0.id, runID: $0.runID, cafeID: $0.cafeID, cafeName: $0.cafeName,
                    address: $0.address, position: $0.position, state: $0.state, content: $0.contentData, updatedAt: $0.updatedAt)))
            }
            try await backupRows(FetchDescriptor<StorageV3.VisitLocation>(sortBy: [SortDescriptor(\.visitID)])) {
                try writer.append(.location(BackupLocation(visitID: $0.visitID, data: $0.snapshotData)))
            }
            try await backupRows(FetchDescriptor<StorageV4.CompletedReport>(sortBy: [SortDescriptor(\.visitID)])) {
                try writer.append(.completion(BackupCompletion(visitID: $0.visitID, runID: $0.runID, workDate: $0.workDate,
                    completedAt: $0.completedAt, cafeName: $0.cafeName, address: $0.address, text: $0.text)))
            }
            try await backupRows(FetchDescriptor<StorageV5.FinanceEntry>(sortBy: [SortDescriptor(\.id)])) {
                try writer.append(.financeEntry(BackupFinanceEntry(id: $0.id, version: $0.version, data: $0.data)))
            }
            try await backupRows(FetchDescriptor<StorageV5.FinanceRevision>(sortBy: [SortDescriptor(\.key)])) {
                try writer.append(.financeRevision($0.value))
            }
            guard revision == expectedRevision else { throw BackupError.dataChanged }
            try writer.finish()
            return summary
        } catch { try? FileManager.default.removeItem(at: url); throw error }
    }

    // Each page has its own read context, so scanned history does not accumulate registered objects.
    func backupRows<T: PersistentModel>(_ descriptor: FetchDescriptor<T>, action: (T) throws -> Void) async throws {
        let expectedRevision = revision
        var offset = 0
        let large = [ObjectIdentifier(StorageV1.Visit.self), ObjectIdentifier(StorageV1.Questionnaire.self), ObjectIdentifier(StorageV4.CompletedReport.self)]
        let pageSize = large.contains(ObjectIdentifier(T.self)) ? 1 : 64
        while true {
            try Task.checkCancellation()
            try requireSaved()
            guard revision == expectedRevision else { throw BackupError.dataChanged }
            let pageContext = ModelContext(container); pageContext.autosaveEnabled = false
            var query = descriptor; query.fetchOffset = offset; query.fetchLimit = pageSize
            let rows = try pageContext.fetch(query)
            for row in rows { try action(row) }
            if rows.count < pageSize { break }
            offset += rows.count
            await Task.yield()
        }
    }

    func validateBackupGraph(createdAt: Date) async throws -> BackupSummary {
        _ = try preferences()
        let receipt = try context.fetch(FetchDescriptor<StorageV2.DirectoryImport>())
        guard receipt.count == 1, receipt[0].key == "initial-directory", receipt[0].count >= 0,
              !receipt[0].sourceTag.isEmpty, validDate(receipt[0].importedAt) else { throw BackupError.invalidGraph }
        try await backupRows(FetchDescriptor<StorageV1.Questionnaire>(sortBy: [SortDescriptor(\.id)])) {
            let snapshot = try JSONDecoder().decode(QuestionnaireSnapshot.self, from: $0.snapshotData)
            try snapshot.validateBackupBounds(); try snapshot.validate()
            if $0.id == TemplateRules.activeID { try TemplateRules.validate(snapshot) }
            guard validDate($0.updatedAt) else { throw BackupError.invalidGraph }
        }
        try await backupRows(FetchDescriptor<StorageV2.Cafe>(sortBy: [SortDescriptor(\.id)])) {
            _ = try CafeDraft($0.value).validated(original: $0.value)
            guard validDate($0.updatedAt) else { throw BackupError.invalidGraph }
        }
        try await backupRows(FetchDescriptor<StorageV3.InspectionRun>(sortBy: [SortDescriptor(\.id)])) {
            guard RunState(rawValue: $0.state) != nil, validDate($0.date), validDate($0.updatedAt),
                  WorkDate.day($0.date) == $0.date else { throw BackupError.invalidGraph }
        }
        try await backupRows(FetchDescriptor<StorageV1.Visit>(sortBy: [SortDescriptor(\.id)])) { row in
            let runID = row.runID, cafeID = row.cafeID, position = row.position, visitID = row.id
            guard let state = VisitState(rawValue: row.state), position >= 0, validDate(row.updatedAt),
                  let run = try context.fetch(FetchDescriptor<StorageV3.InspectionRun>(predicate: #Predicate { $0.id == runID })).first,
                  try context.fetchCount(FetchDescriptor<StorageV2.Cafe>(predicate: #Predicate { $0.id == cafeID })) == 1,
                  try context.fetchCount(FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.runID == runID && $0.position == position })) == 1,
                  try context.fetchCount(FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.runID == runID && $0.cafeID == cafeID })) == 1,
                  try context.fetchCount(FetchDescriptor<StorageV3.VisitLocation>(predicate: #Predicate { $0.visitID == visitID })) == 1
            else { throw BackupError.invalidGraph }
            if run.state == RunState.completed.rawValue && (state == .draft || state == .planned) { throw BackupError.invalidGraph }
            let content = try JSONDecoder().decode(VisitContent.self, from: row.contentData)
            try content.questionnaire.validateBackupBounds(); try content.validate()
            let completions = try context.fetchCount(FetchDescriptor<StorageV4.CompletedReport>(predicate: #Predicate { $0.visitID == visitID }))
            guard completions == (state == .completed ? 1 : 0) else { throw BackupError.invalidGraph }
            if state == .completed { try CompletionError.validate(content) }
        }
        try await backupRows(FetchDescriptor<StorageV3.VisitLocation>(sortBy: [SortDescriptor(\.visitID)])) { row in
            let id = row.visitID
            guard let visit = try context.fetch(FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.id == id })).first else { throw BackupError.invalidGraph }
            let cafe = try JSONDecoder().decode(CafeValue.self, from: row.snapshotData)
            _ = try CafeDraft(cafe).validated(original: cafe)
            guard cafe.id == visit.cafeID, cafe.address == visit.address, cafe.name == visit.cafeName else { throw BackupError.invalidGraph }
        }
        try await backupRows(FetchDescriptor<StorageV4.CompletedReport>(sortBy: [SortDescriptor(\.visitID)])) { row in
            let id = row.visitID
            guard let visit = try context.fetch(FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.id == id })).first,
                  visit.state == VisitState.completed.rawValue, visit.runID == row.runID,
                  visit.address == row.address, visit.cafeName == row.cafeName,
                  validDate(row.workDate), WorkDate.day(row.workDate) == row.workDate, validDate(row.completedAt)
            else { throw BackupError.invalidGraph }
            let content = try JSONDecoder().decode(VisitContent.self, from: visit.contentData)
            guard row.text == (content.manualText ?? content.generatedText) else { throw BackupError.invalidGraph }
        }
        try await validateFinanceGraph()
        return try BackupSummary(createdAt: createdAt,
            cafes: context.fetchCount(FetchDescriptor<StorageV2.Cafe>()),
            runs: context.fetchCount(FetchDescriptor<StorageV3.InspectionRun>()),
            visits: context.fetchCount(FetchDescriptor<StorageV1.Visit>()),
            reports: context.fetchCount(FetchDescriptor<StorageV4.CompletedReport>()),
            financeOperations: context.fetchCount(FetchDescriptor<StorageV5.FinanceEntry>()),
            financeRevisions: context.fetchCount(FetchDescriptor<StorageV5.FinanceRevision>()))
    }
}

// Bound dates before Calendar normalization, including values from untrusted archives.
func validBackupDate(_ date: Date) -> Bool {
    let seconds = date.timeIntervalSince1970
    return seconds.isFinite && seconds >= -62_135_596_800 && seconds < 253_402_300_800
}

private func validDate(_ date: Date) -> Bool { validBackupDate(date) }

extension QuestionnaireSnapshot {
    func validateBackupBounds() throws {
        // Keep imported visibility graphs within the recursive report renderer's stack budget.
        guard questions.count <= 10_000, Set(questions.map(\.id)).count == questions.count else { throw BackupError.invalidGraph }
        let byID = Dictionary(uniqueKeysWithValues: questions.map { ($0.id, $0) })
        for question in questions {
            var next = question.visibleWhen?.questionID
            var visited: Set<String> = [question.id]
            while let id = next {
                guard visited.count < 128, visited.insert(id).inserted else { throw BackupError.invalidGraph }
                next = byID[id]?.visibleWhen?.questionID
            }
        }
    }
}
