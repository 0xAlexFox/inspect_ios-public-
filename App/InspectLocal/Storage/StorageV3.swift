import Foundation
import SwiftData

enum StorageV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] {
        StorageV2.models + [InspectionRun.self, VisitLocation.self]
    }

    @Model final class InspectionRun {
        @Attribute(.unique) var id: UUID
        var date: Date
        var state: String
        var updatedAt: Date
        init(id: UUID, date: Date) {
            self.id = id; self.date = WorkDate.day(date)
            state = RunState.active.rawValue; updatedAt = .now
        }
    }

    // The complete destination is frozen with the visit, independently of directory edits.
    @Model final class VisitLocation {
        @Attribute(.unique) var visitID: UUID
        var snapshotData: Data
        init(visitID: UUID, snapshotData: Data) {
            self.visitID = visitID; self.snapshotData = snapshotData
        }
    }
}
