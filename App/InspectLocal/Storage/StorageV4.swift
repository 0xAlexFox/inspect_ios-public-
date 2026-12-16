import Foundation
import SwiftData

// Previous schemas stay unchanged. Completion metadata is additive and commits with Visit.state.
enum StorageV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)
    static var models: [any PersistentModel.Type] { StorageV3.models + [CompletedReport.self] }

    @Model final class CompletedReport {
        @Attribute(.unique) var visitID: UUID
        var runID: UUID
        var workDate: Date
        var completedAt: Date
        var cafeName: String
        var address: String
        var searchKey: String
        var text: String
        init(visit: RunVisitValue, workDate: Date, completedAt: Date, text: String) {
            visitID = visit.id; runID = visit.runID
            self.workDate = WorkDate.day(workDate); self.completedAt = completedAt
            cafeName = visit.cafe.name; address = visit.cafe.address
            searchKey = cafeSearchKey(visit.cafe.address)
            self.text = text
        }
    }
}
