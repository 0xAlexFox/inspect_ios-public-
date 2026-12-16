import Foundation
import SwiftData

extension LocalStore {
    func hasInitialDirectory() throws -> Bool {
        let key = "initial-directory"
        let query = FetchDescriptor<StorageV2.DirectoryImport>(predicate: #Predicate { $0.key == key })
        return try context.fetchCount(query) > 0
    }

    @discardableResult func importInitialDirectory(_ seed: CafeSeed) throws -> Bool {
        let receipts = try context.fetch(FetchDescriptor<StorageV2.DirectoryImport>())
        if receipts.contains(where: { $0.key == "initial-directory" }) { return false }
        guard seed.formatVersion == 1, !seed.sourceTag.isEmpty, !seed.cafes.isEmpty,
              Set(seed.cafes.map(\.id)).count == seed.cafes.count,
              Set(seed.cafes.map(\.sourceID)).count == seed.cafes.count else { throw CafeError.invalidSeed }
        let values = try seed.cafes.map { try $0.validated() }
        // Validate the entire batch before changing the context.
        for value in values {
            let id = value.id
            let query = FetchDescriptor<StorageV2.Cafe>(predicate: #Predicate { $0.id == id })
            guard try context.fetchCount(query) == 0 else { throw CafeError.seedConflict }
        }
        for value in values { context.insert(StorageV2.Cafe(value)) }
        context.insert(StorageV2.DirectoryImport(sourceTag: seed.sourceTag, count: values.count))
        try persist()
        return true
    }

    func cafes(query: String = "", archived: Bool = false) throws -> [CafeValue] {
        let key = cafeSearchKey(query)
        let descriptor = FetchDescriptor<StorageV2.Cafe>(predicate: #Predicate {
            $0.isArchived == archived && (key.isEmpty || $0.searchText.contains(key))
        }, sortBy: [SortDescriptor(\.sortKey)])
        return try context.fetch(descriptor).map(\.value)
    }

    func cafe(id: UUID) throws -> CafeValue { try cafeRecord(id: id).value }

    @discardableResult func saveCafe(id: UUID? = nil, draft: CafeDraft) throws -> CafeValue {
        let row = try id.map { try cafeRecord(id: $0) }
        let value = try draft.validated(original: row?.value)
        if let row { row.apply(value) }
        else { context.insert(StorageV2.Cafe(value)) }
        try persist()
        return value
    }

    @discardableResult func setCafeArchived(id: UUID, archived: Bool) throws -> CafeValue {
        let row = try cafeRecord(id: id)
        row.isArchived = archived; row.updatedAt = .now
        try persist()
        return row.value
    }

    private func cafeRecord(id: UUID) throws -> StorageV2.Cafe {
        let query = FetchDescriptor<StorageV2.Cafe>(predicate: #Predicate { $0.id == id })
        guard let row = try context.fetch(query).first else { throw CafeError.missingCafe }
        return row
    }
}
