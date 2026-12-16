import XCTest
import SwiftData
@testable import InspectLocal

@MainActor final class CafeDirectoryTests: XCTestCase {
    private func location() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    private func open(_ root: URL) throws -> LocalStore {
        try LocalStore(directory: root.appendingPathComponent("Data"), cacheDirectory: root.appendingPathComponent("Cache"))
    }
    private func sample() -> CafeSeed {
        CafeSeed(formatVersion: 1, sourceTag: "test", exportedAtUTC: "2026-11-07", cafes: [
            .init(id: UUID(), sourceID: UUID().uuidString, name: "Точка", address: "Казань, Тестовая, 1",
                  internalCode: "016", latitude: 55.79, longitude: 49.12, mapURL: nil, isArchived: false)
        ])
    }

    func testDemoSeedContains83ValidatedRoutesIncludingLinkOnlyCoordinates() async throws {
        let seed = try CafeSeed.bundled()
        XCTAssertEqual(seed.cafes.count, 83)
        let values = try seed.cafes.map { try $0.validated() }
        XCTAssertEqual(Set(values.map(\.id)).count, 83)
        XCTAssertEqual(values.filter { CafeRoute.transitURL(for: $0) != nil }.count, 83)
        let linkOnly = try XCTUnwrap(values.first(where: { $0.latitude == nil }))
        XCTAssertNotNil(CafeRoute.point(for: linkOnly))
        XCTAssertNil(linkOnly.latitude, "Do not silently rewrite the source coordinate fields")
    }

    func testInitialImportDoesNotRepeatOrOverwriteUserEditsAfterReopen() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        var seed = sample()
        let id = seed.cafes[0].id
        do {
            let store = try open(root)
            XCTAssertTrue(try store.importInitialDirectory(seed))
            var draft = CafeDraft(try store.cafe(id: id)); draft.name = "Моё название"
            try store.saveCafe(id: id, draft: draft)
            try store.setCafeArchived(id: id, archived: true)
        }
        seed.cafes[0].name = "Новая исходная версия"
        let reopened = try open(root)
        XCTAssertFalse(try reopened.importInitialDirectory(seed))
        XCTAssertTrue(try reopened.hasInitialDirectory())
        XCTAssertEqual(try reopened.cafes().count, 0)
        XCTAssertEqual(try reopened.cafes(archived: true).count, 1)
        XCTAssertEqual(try reopened.cafe(id: id).name, "Моё название")
    }

    func testVersionOneMigrationPreservesSettingsQuestionnaireAndVisit() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let dataDirectory = root.appendingPathComponent("Data")
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        let formID = UUID(), visitID = UUID()
        let snapshot = QuestionnaireSnapshot(questions: (0..<12).map {
            QuestionDefinition(id: "q-\($0)", title: "Старый вопрос \($0)", kind: "text")
        })
        var content = VisitContent(questionnaire: snapshot)
        content.answers["q-11"] = .text("Старый ответ")
        content.manualText = "Ручная редакция до обновления"
        try autoreleasepool {
            let schema = Schema(versionedSchema: StorageV1.self)
            let config = ModelConfiguration("InspectLocal", schema: schema,
                url: dataDirectory.appendingPathComponent("inspect.sqlite"), cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [config])
            let context = ModelContext(container); context.autosaveEnabled = false
            let prefs = StorageV1.Preferences(); prefs.theme = "dark"; prefs.recipient = "70001234567"
            context.insert(prefs)
            context.insert(StorageV1.Questionnaire(id: formID, title: "Старый набор", snapshotData: try JSONEncoder().encode(snapshot)))
            context.insert(StorageV1.Visit(id: visitID, runID: UUID(), cafeID: UUID(), cafeName: "Старое кафе",
                address: "Сохранённый адрес", contentData: try JSONEncoder().encode(content)))
            try context.save()
        }
        let migrated = try open(root)
        XCTAssertEqual(try migrated.preferences(), PreferencesValue(theme: .dark, recipient: "70001234567"))
        XCTAssertEqual(try migrated.questionnaire(id: formID), snapshot)
        XCTAssertEqual(try migrated.visitContent(id: visitID), content)
        XCTAssertTrue(try migrated.cafes().isEmpty)
        try migrated.importInitialDirectory(sample())
        XCTAssertEqual(try open(root).visitContent(id: visitID), content)
    }

    func testCreateSearchEditArchiveAndRestoreKeepStableIdentity() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root)
        var draft = CafeDraft(); draft.name = "Кафе Ёж"; draft.address = "Казань, Новая улица, 7"; draft.internalCode = "016"
        let created = try store.saveCafe(draft: draft)
        XCTAssertEqual(try store.cafes(query: "еж").map(\.id), [created.id])
        XCTAssertEqual(try store.cafes(query: "016").map(\.id), [created.id])
        XCTAssertEqual(try store.cafes(query: "НОВАЯ УЛИЦА").map(\.id), [created.id])
        draft = CafeDraft(created); draft.address = "Самара, Другой адрес, 2"
        let edited = try store.saveCafe(id: created.id, draft: draft)
        XCTAssertEqual(edited.id, created.id)
        XCTAssertTrue(try store.cafes(query: "Казань").isEmpty)
        try store.setCafeArchived(id: created.id, archived: true)
        XCTAssertTrue(try store.cafes().isEmpty)
        XCTAssertEqual(try store.cafes(archived: true).map(\.id), [created.id])
        try store.setCafeArchived(id: created.id, archived: false)
        XCTAssertEqual(try open(root).cafes().map(\.id), [created.id])
    }

    func testInvalidSeedAndFailedCommitLeaveNeitherPartialRowsNorImportReceipt() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let fault = CafeSaveFault()
        let store = try LocalStore(directory: root.appendingPathComponent("Data"), cacheDirectory: root.appendingPathComponent("Cache")) {
            if fault.enabled { throw CocoaError(.fileWriteOutOfSpace) }
            try $0.save()
        }
        let valid = sample()
        var invalid = valid; invalid.cafes.append(valid.cafes[0])
        XCTAssertThrowsError(try store.importInitialDirectory(invalid))
        XCTAssertTrue(try store.cafes().isEmpty)
        XCTAssertFalse(try store.hasInitialDirectory())
        invalid = valid; invalid.cafes[0].longitude = nil
        XCTAssertThrowsError(try store.importInitialDirectory(invalid))
        fault.enabled = true
        XCTAssertThrowsError(try store.importInitialDirectory(valid))
        XCTAssertTrue(try store.cafes().isEmpty)
        XCTAssertFalse(try store.hasInitialDirectory())
        fault.enabled = false
        XCTAssertTrue(try store.importInitialDirectory(valid))
        var draft = CafeDraft(try store.cafe(id: valid.cafes[0].id)); draft.name = "Не записано"
        fault.enabled = true
        XCTAssertThrowsError(try store.saveCafe(id: valid.cafes[0].id, draft: draft))
        XCTAssertEqual(try store.cafe(id: valid.cafes[0].id).name, "Точка")
    }

    func testEditingCafeDoesNotRewriteVisitAddressSnapshot() async throws {
        let root = try location(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try open(root), formID = UUID(), visitID = UUID()
        let seed = sample(); try store.importInitialDirectory(seed)
        let cafe = try store.cafe(id: seed.cafes[0].id)
        try store.saveQuestionnaire(id: formID, title: "Тест", snapshot: QuestionnaireSnapshot(questions: []))
        try store.createVisit(id: visitID, runID: UUID(), cafeID: cafe.id, cafeName: cafe.name,
                              address: cafe.address, questionnaireID: formID)
        var draft = CafeDraft(cafe); draft.address = "Другой город, Новая улица, 2"; draft.routeReviewed = true
        let edited = try store.saveCafe(id: cafe.id, draft: draft)
        let visits = try store.context.fetch(FetchDescriptor<StorageV1.Visit>())
        XCTAssertEqual(visits.first?.address, cafe.address)
        XCTAssertNil(CafeRoute.transitURL(for: edited, visitAddress: cafe.address))
    }

    func testCoordinateValidationAndExplicitReviewOfChangedAddress() async throws {
        let value = try sample().cafes[0].validated()
        var draft = CafeDraft(value); draft.address = "Новый адрес"
        XCTAssertThrowsError(try draft.validated(original: value))
        draft.routeReviewed = true
        XCTAssertEqual(try draft.validated(original: value).address, "Новый адрес")
        draft.latitude = "55,79"; draft.longitude = "49,12"
        XCTAssertEqual(try draft.validated(original: value).latitude, 55.79)
        draft.latitude = "NaN"; XCTAssertThrowsError(try draft.validated(original: value))
        draft.latitude = "91"; XCTAssertThrowsError(try draft.validated(original: value))
        draft.latitude = "55.79"; draft.longitude = ""; XCTAssertThrowsError(try draft.validated(original: value))
        draft.longitude = "49.12"; draft.mapURL = "https://yandex.ru.evil.test/maps/?rtext=~55,49"
        XCTAssertThrowsError(try draft.validated(original: value))
        draft.mapURL = "https://yandex.ru/maps/?rtext=~1,2"
        XCTAssertThrowsError(try draft.validated(original: value))
    }

    func testTransitURLUsesCurrentOriginLatitudeThenLongitudeAndPublicTransport() async throws {
        var cafe = try sample().cafes[0].validated()
        cafe.latitude = nil; cafe.longitude = nil
        cafe.mapURL = "https://yandex.ru/maps/?mode=routes&rtext=~55.79,49.12&rtt=masstransit"
        let url = try XCTUnwrap(CafeRoute.transitURL(for: cafe))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "yandex.ru")
        let values = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(values["rtext"], "~55.79,49.12")
        XCTAssertEqual(values["rtt"], "mt")
        XCTAssertEqual(values["mode"], "routes")
        cafe.mapURL = "https://yandex.ru/maps/?rtext=~55.79,49.12&rtext=~1,2"
        XCTAssertNil(CafeRoute.transitURL(for: cafe))
    }

    func testMapOpenFailureFallsBackToWebAndReportsFailure() async throws {
        let probe = MapOpenProbe()
        let cafe = try sample().cafes[0].validated()
        let launcher = MapRouteLauncher { url, onlyApp in
            probe.calls.append(onlyApp)
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.host, "yandex.ru")
            return false
        }
        await launcher.open(cafe)
        XCTAssertEqual(probe.calls, [true, false])
        XCTAssertFalse(launcher.isOpening)
        XCTAssertTrue(launcher.message?.contains("Не удалось") == true)
        let direct = MapOpenProbe()
        let successful = MapRouteLauncher { _, onlyApp in direct.calls.append(onlyApp); return true }
        await successful.open(cafe)
        XCTAssertEqual(direct.calls, [true])
    }
}

@MainActor private final class CafeSaveFault { var enabled = false }
@MainActor private final class MapOpenProbe { var calls: [Bool] = [] }
