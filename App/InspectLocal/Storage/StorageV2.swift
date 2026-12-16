import Foundation
import SwiftData

enum StorageV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] {
        [StorageV1.Preferences.self, StorageV1.Questionnaire.self, StorageV1.Visit.self, Cafe.self, DirectoryImport.self]
    }

    @Model final class Cafe {
        @Attribute(.unique) var id: UUID
        var sourceID: String?
        var name: String
        var address: String
        var internalCode: String?
        var latitude: Double?
        var longitude: Double?
        var mapURL: String?
        var isArchived: Bool
        var searchText: String
        var sortKey: String
        var updatedAt: Date

        init(_ value: CafeValue) {
            id = value.id; sourceID = value.sourceID; name = value.name; address = value.address
            internalCode = value.internalCode; latitude = value.latitude; longitude = value.longitude
            mapURL = value.mapURL; isArchived = value.isArchived
            searchText = cafeSearchKey([value.address, value.name, value.internalCode ?? ""].joined(separator: " "))
            sortKey = cafeSearchKey(value.address) + "|" + cafeSearchKey(value.name) + "|" + value.id.uuidString
            updatedAt = .now
        }

        var value: CafeValue {
            CafeValue(id: id, sourceID: sourceID, name: name, address: address, internalCode: internalCode,
                      latitude: latitude, longitude: longitude, mapURL: mapURL, isArchived: isArchived)
        }
        func apply(_ value: CafeValue) {
            name = value.name; address = value.address; internalCode = value.internalCode
            latitude = value.latitude; longitude = value.longitude; mapURL = value.mapURL
            searchText = cafeSearchKey([value.address, value.name, value.internalCode ?? ""].joined(separator: " "))
            sortKey = cafeSearchKey(value.address) + "|" + cafeSearchKey(value.name) + "|" + id.uuidString
            updatedAt = .now
        }
    }

    @Model final class DirectoryImport {
        @Attribute(.unique) var key: String
        var sourceTag: String
        var count: Int
        var importedAt: Date
        init(sourceTag: String, count: Int) {
            key = "initial-directory"; self.sourceTag = sourceTag; self.count = count; importedAt = .now
        }
    }
}
