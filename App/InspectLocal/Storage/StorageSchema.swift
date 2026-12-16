import Foundation
import SwiftData

enum StorageV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Preferences.self, Questionnaire.self, Visit.self]
    }

    @Model final class Preferences {
        @Attribute(.unique) var key: String
        var theme: String
        var recipient: String
        init() {
            key = "preferences"
            theme = "system"
            recipient = ""
        }
    }

    @Model final class Questionnaire {
        @Attribute(.unique) var id: UUID
        var title: String
        var snapshotData: Data
        var updatedAt: Date
        init(id: UUID, title: String, snapshotData: Data) {
            self.id = id
            self.title = title
            self.snapshotData = snapshotData
            updatedAt = .now
        }
    }

    @Model final class Visit {
        @Attribute(.unique) var id: UUID
        var runID: UUID
        var cafeID: UUID
        var cafeName: String
        var address: String
        var position: Int
        var state: String
        var contentData: Data
        var updatedAt: Date
        init(id: UUID, runID: UUID, cafeID: UUID, cafeName: String, address: String, contentData: Data) {
            self.id = id
            self.runID = runID
            self.cafeID = cafeID
            self.cafeName = cafeName
            self.address = address
            position = 0
            state = "draft"
            self.contentData = contentData
            updatedAt = .now
        }
    }
}

enum StorageMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [StorageV1.self, StorageV2.self, StorageV3.self, StorageV4.self, StorageV5.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: StorageV1.self, toVersion: StorageV2.self),
         .lightweight(fromVersion: StorageV2.self, toVersion: StorageV3.self),
         .lightweight(fromVersion: StorageV3.self, toVersion: StorageV4.self),
         .lightweight(fromVersion: StorageV4.self, toVersion: StorageV5.self)]
    }
}

enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "Системная"
        case .light: "Светлая"
        case .dark: "Тёмная"
        }
    }
}

struct PreferencesValue: Equatable, Sendable {
    var theme: AppTheme = .system
    var recipient = ""
}
