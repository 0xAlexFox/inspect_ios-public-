import Foundation
import SwiftData

extension LocalStore {
    func importBackup(from url: URL, excludingRuns: Set<UUID> = []) async throws -> BackupSummary {
        let reader = try BackupReader(url: url)
        var header: BackupHeader?
        var page = ModelContext(container); page.autosaveEnabled = false
        var count = 0
        var pageBytes = 0
        var excludedVisits: Set<UUID> = []
        var footerSeen = false
        while let record = try reader.next() {
            try Task.checkCancellation()
            if case .header(let value) = record { header = value; continue }
            if case .footer = record { footerSeen = true; break }
            if header?.schema == 4 {
                switch record {
                case .financeEntry, .financeRevision: throw BackupError.invalidArchive
                default: break
                }
            }
            var omit = false
            switch record {
            case .run(let value): omit = excludingRuns.contains(value.id)
            case .visit(let value):
                omit = excludingRuns.contains(value.runID)
                if omit { excludedVisits.insert(value.id) }
            case .location(let value): omit = excludedVisits.contains(value.visitID)
            case .completion(let value): omit = excludingRuns.contains(value.runID)
            default: break
            }
            if !omit { try insertBackupRecord(record, into: page) }
            count += 1; pageBytes += reader.lastRecordBytes
            if count.isMultiple(of: 64) || pageBytes >= 2 * 1024 * 1024 {
                try page.save(); pageBytes = 0
                page = ModelContext(container); page.autosaveEnabled = false
                await Task.yield()
            }
        }
        guard let header, footerSeen else { throw BackupError.invalidArchive }
        try page.save()
        try Self.protectFiles(in: directory)
        return try await validateBackupGraph(createdAt: header.createdAt)
    }

    private func insertBackupRecord(_ record: BackupRecord, into page: ModelContext) throws {
        switch record {
        case .preferences(let value):
            guard try page.fetch(FetchDescriptor<StorageV1.Preferences>()).isEmpty else { throw BackupError.duplicateRecord }
            guard AppTheme(rawValue: value.theme) != nil else { throw BackupError.invalidGraph }
            let row = StorageV1.Preferences(); row.theme = value.theme; row.recipient = value.recipient; page.insert(row)
        case .questionnaire(let value):
            let id = value.id
            try unique(FetchDescriptor<StorageV1.Questionnaire>(predicate: #Predicate { $0.id == id }), in: page)
            let row = StorageV1.Questionnaire(id: id, title: value.title, snapshotData: value.data)
            row.updatedAt = value.updatedAt; page.insert(row)
        case .cafe(let value):
            let id = value.value.id
            try unique(FetchDescriptor<StorageV2.Cafe>(predicate: #Predicate { $0.id == id }), in: page)
            let row = StorageV2.Cafe(value.value); row.updatedAt = value.updatedAt; page.insert(row)
        case .receipt(let value):
            guard try page.fetch(FetchDescriptor<StorageV2.DirectoryImport>()).isEmpty else { throw BackupError.duplicateRecord }
            let row = StorageV2.DirectoryImport(sourceTag: value.sourceTag, count: value.count)
            row.importedAt = value.importedAt; page.insert(row)
        case .run(let value):
            guard validBackupDate(value.date), validBackupDate(value.updatedAt) else { throw BackupError.invalidGraph }
            let id = value.id
            try unique(FetchDescriptor<StorageV3.InspectionRun>(predicate: #Predicate { $0.id == id }), in: page)
            let row = StorageV3.InspectionRun(id: id, date: value.date)
            // Do not normalize a malformed archive silently; validation checks the original value.
            row.date = value.date; row.state = value.state; row.updatedAt = value.updatedAt; page.insert(row)
        case .visit(let value):
            let id = value.id
            try unique(FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.id == id }), in: page)
            let row = StorageV1.Visit(id: id, runID: value.runID, cafeID: value.cafeID,
                cafeName: value.cafeName, address: value.address, contentData: value.content)
            row.position = value.position; row.state = value.state; row.updatedAt = value.updatedAt; page.insert(row)
        case .location(let value):
            let id = value.visitID
            try unique(FetchDescriptor<StorageV3.VisitLocation>(predicate: #Predicate { $0.visitID == id }), in: page)
            page.insert(StorageV3.VisitLocation(visitID: id, snapshotData: value.data))
        case .completion(let value):
            guard validBackupDate(value.workDate), validBackupDate(value.completedAt) else { throw BackupError.invalidGraph }
            let id = value.visitID
            try unique(FetchDescriptor<StorageV4.CompletedReport>(predicate: #Predicate { $0.visitID == id }), in: page)
            let cafe = CafeValue(id: UUID(), name: value.cafeName, address: value.address, isArchived: false)
            let visit = RunVisitValue(id: id, runID: value.runID, cafe: cafe, position: 0, state: .completed)
            let row = StorageV4.CompletedReport(visit: visit, workDate: value.workDate, completedAt: value.completedAt, text: value.text)
            row.workDate = value.workDate; page.insert(row)
        case .financeEntry(let value):
            let id = value.id
            try unique(FetchDescriptor<StorageV5.FinanceEntry>(predicate: #Predicate { $0.id == id }), in: page)
            let operation = try FinanceOperation.decode(value.data)
            try operation.validate()
            guard operation.id == id else { throw BackupError.invalidGraph }
            page.insert(StorageV5.FinanceEntry(operation: operation, version: value.version, data: value.data))
        case .financeRevision(let value):
            let id = value.id, key = value.operationID.uuidString + ":" + String(value.version)
            try unique(FetchDescriptor<StorageV5.FinanceRevision>(predicate: #Predicate { $0.id == id || $0.key == key }), in: page)
            let operation = try FinanceOperation.decode(value.data)
            try operation.validate()
            page.insert(StorageV5.FinanceRevision(value, operation: operation))
        case .header, .footer: throw BackupError.invalidArchive
        }
    }
    private func unique<T: PersistentModel>(_ query: FetchDescriptor<T>, in page: ModelContext) throws {
        guard try page.fetch(query).isEmpty else { throw BackupError.duplicateRecord }
    }
}
