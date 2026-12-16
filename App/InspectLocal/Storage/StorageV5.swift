import Foundation
import SwiftData

enum StorageV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)
    static var models: [any PersistentModel.Type] { StorageV4.models + [FinanceEntry.self, FinanceRevision.self] }
    @Model final class FinanceEntry {
        @Attribute(.unique) var id: UUID
        var version: Int
        var data: Data
        var date: Date
        var kind: String
        init(operation: FinanceOperation, version: Int, data: Data) {
            id = operation.id; self.version = version; self.data = data; date = operation.date; kind = operation.kind.rawValue
        }
    }
    @Model final class FinanceRevision {
        @Attribute(.unique) var id: UUID
        @Attribute(.unique) var key: String
        var operationID: UUID
        var version: Int
        var data: Data
        var reason: String
        var recordedAt: Date
        var runID: UUID?
        var visitID: UUID?
        init(_ value: FinanceRevisionValue, operation: FinanceOperation) {
            id = value.id; operationID = value.operationID; version = value.version
            key = value.operationID.uuidString + ":" + String(value.version)
            data = value.data; reason = value.reason; recordedAt = value.recordedAt
            runID = operation.runID; visitID = operation.visitID
        }
        var value: FinanceRevisionValue {
            FinanceRevisionValue(id: id, operationID: operationID, version: version, data: data, reason: reason, recordedAt: recordedAt)
        }
    }
}
