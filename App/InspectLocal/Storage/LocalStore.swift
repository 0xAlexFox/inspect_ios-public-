import Foundation
import SwiftData

struct StorageUsage: Equatable, Sendable {
    var databaseBytes: Int64
    var cacheBytes: Int64
    var retainedBytes: Int64 = 0
    var needsAttention: Bool { totalBytes >= 900_000_000 }
    static let targetLimit: Int64 = 1_000_000_000
    var totalBytes: Int64 { databaseBytes + cacheBytes + retainedBytes }
}

enum LocalStoreError: Error {
    case invalidPreferences, missingVisit, missingQuestionnaire, duplicateVisit
}

@MainActor final class LocalStore {
    let container: ModelContainer
    let directory: URL
    let cacheDirectory: URL
    let context: ModelContext
    // Only failed report edits are retained here, so navigating back cannot silently discard input.
    // This is an in-memory recovery buffer; it cannot promise persistence after a failed disk write.
    var pendingReportEdits: [UUID: VisitContent] = [:]
    var isRetired = false
    private(set) var revision: UInt64 = 0
    private let commit: @MainActor (ModelContext) throws -> Void

    init(directory: URL, cacheDirectory: URL,
         initializePreferences: Bool = true,
         commit: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }) throws {
        self.directory = directory
        self.cacheDirectory = cacheDirectory
        self.commit = commit
        try Self.prepareDirectory(directory)
        let databaseURL = directory.appendingPathComponent("inspect.sqlite")
        if FileManager.default.fileExists(atPath: databaseURL.path) {
            let values = try databaseURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) >= 100 else { throw BackupError.missingStore }
            let file = try FileHandle(forReadingFrom: databaseURL)
            let signature = try file.read(upToCount: 16); try file.close()
            guard signature == Data("SQLite format 3\0".utf8) else { throw BackupError.missingStore }
        }
        let schema = Schema(versionedSchema: StorageV5.self)
        let configuration = ModelConfiguration("InspectLocal", schema: schema,
            url: directory.appendingPathComponent("inspect.sqlite"), cloudKitDatabase: .none)
        container = try ModelContainer(for: schema, migrationPlan: StorageMigrationPlan.self,
                                       configurations: [configuration])
        context = ModelContext(container)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<StorageV1.Preferences>()
        descriptor.fetchLimit = 2
        let values = try context.fetch(descriptor)
        guard values.count <= 1 else { throw LocalStoreError.invalidPreferences }
        if values.isEmpty && initializePreferences {
            context.insert(StorageV1.Preferences())
            try persist()
        }
        // Also covers files created by SQLite during the first open.
        try Self.protectFiles(in: directory)
    }

    static func applicationDirectories() throws -> (database: URL, cache: URL) {
        let support = try FileManager.default.url(for: .applicationSupportDirectory,
                                                 in: .userDomainMask, appropriateFor: nil, create: true)
        let cache = try FileManager.default.url(for: .cachesDirectory,
                                               in: .userDomainMask, appropriateFor: nil, create: true)
        let name = applicationFolderName
        return (support.appendingPathComponent(name, isDirectory: true),
                cache.appendingPathComponent(name, isDirectory: true))
    }

    private static var applicationFolderName: String {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-ui-test-scope"), arguments.indices.contains(index + 1),
           let id = UUID(uuidString: arguments[index + 1]) {
            return "InspectLocalUITests/" + id.uuidString
        }
        #endif
        return "InspectLocal"
    }

    func preferences() throws -> PreferencesValue {
        let rows = try context.fetch(FetchDescriptor<StorageV1.Preferences>())
        guard rows.count == 1, let row = rows.first, let theme = AppTheme(rawValue: row.theme)
        else { throw LocalStoreError.invalidPreferences }
        return PreferencesValue(theme: theme, recipient: row.recipient)
    }

    func savePreferences(_ value: PreferencesValue) throws {
        guard let row = try context.fetch(FetchDescriptor<StorageV1.Preferences>()).first
        else { throw LocalStoreError.invalidPreferences }
        row.theme = value.theme.rawValue
        row.recipient = value.recipient
        try persist()
    }

    func saveQuestionnaire(id: UUID, title: String, snapshot: QuestionnaireSnapshot) throws {
        try snapshot.validate()
        let data = try JSONEncoder().encode(snapshot)
        let query = FetchDescriptor<StorageV1.Questionnaire>(predicate: #Predicate { $0.id == id })
        if let row = try context.fetch(query).first {
            row.title = title
            row.snapshotData = data
            row.updatedAt = .now
        } else {
            context.insert(StorageV1.Questionnaire(id: id, title: title, snapshotData: data))
        }
        try persist()
    }

    func questionnaire(id: UUID) throws -> QuestionnaireSnapshot {
        let query = FetchDescriptor<StorageV1.Questionnaire>(predicate: #Predicate { $0.id == id })
        guard let row = try context.fetch(query).first else { throw LocalStoreError.missingQuestionnaire }
        let snapshot = try JSONDecoder().decode(QuestionnaireSnapshot.self, from: row.snapshotData)
        try snapshot.validate()
        return snapshot
    }

    func createVisit(id: UUID, runID: UUID, cafeID: UUID, cafeName: String, address: String,
                     questionnaireID: UUID) throws {
        let existing = FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.id == id })
        guard try context.fetchCount(existing) == 0 else { throw LocalStoreError.duplicateVisit }
        let snapshot = try questionnaire(id: questionnaireID)
        let content = VisitContent(questionnaire: snapshot)
        let data = try JSONEncoder().encode(content)
        context.insert(StorageV1.Visit(id: id, runID: runID, cafeID: cafeID,
                                      cafeName: cafeName, address: address, contentData: data))
        try persist()
    }

    func visitContent(id: UUID) throws -> VisitContent {
        let row = try visit(id: id)
        let content = try JSONDecoder().decode(VisitContent.self, from: row.contentData)
        try content.validate()
        return content
    }

    func beginVisitReport(id: UUID) throws {
        let row = try editableVisit(id: id)
        if row.state == VisitState.planned.rawValue {
            row.state = VisitState.draft.rawValue; row.updatedAt = .now
            try persist()
        }
    }

    func saveVisitContent(id: UUID, answers: [String: AnswerValue], generatedText: String,
                          manualText: String?, manualNeedsReview: Bool? = nil) throws {
        let row = try editableVisit(id: id)
        var content = try visitContent(id: id)
        content.answers = answers
        content.generatedText = generatedText
        content.manualText = manualText
        content.manualNeedsReview = manualNeedsReview
        try content.validate()
        let encoded = try JSONEncoder().encode(content)
        row.contentData = encoded
        if row.state == VisitState.planned.rawValue && (!answers.isEmpty || !generatedText.isEmpty || manualText != nil) {
            row.state = VisitState.draft.rawValue
        }
        row.updatedAt = .now
        try persist()
    }

    func usage() throws -> StorageUsage {
        try StorageUsage(databaseBytes: Self.bytes(in: directory), cacheBytes: Self.bytes(in: cacheDirectory))
    }

    private func visit(id: UUID) throws -> StorageV1.Visit {
        let query = FetchDescriptor<StorageV1.Visit>(predicate: #Predicate { $0.id == id })
        guard let row = try context.fetch(query).first else { throw LocalStoreError.missingVisit }
        return row
    }

    func editableVisit(id: UUID) throws -> StorageV1.Visit {
        let row = try visit(id: id)
        guard let state = VisitState(rawValue: row.state) else { throw RunError.invalidState }
        guard state != .completed else { throw ReportError.readOnly }
        guard state != .skipped else { throw ReportError.skipped }
        let runID = row.runID
        let query = FetchDescriptor<StorageV3.InspectionRun>(predicate: #Predicate { $0.id == runID })
        if let run = try context.fetch(query).first, run.state != RunState.active.rawValue { throw RunError.closedRun }
        return row
    }

    func persist() throws {
        do {
            guard !isRetired else { throw BackupError.retiredStore }
            try commit(context)
            revision &+= 1
        }
        catch { context.rollback(); throw error }
    }

    nonisolated static func prepareDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var protectedURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try protectedURL.setResourceValues(values)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                             ofItemAtPath: url.path)
        #endif
    }

    static func protectFiles(in directory: URL) throws {
        #if os(iOS)
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                 ofItemAtPath: url.path)
        }
        #endif
    }

    nonisolated static func bytes(in directory: URL) throws -> Int64 {
        guard FileManager.default.fileExists(atPath: directory.path) else { return 0 }
        var enumerationError: Error?
        guard let enumerator = FileManager.default.enumerator(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            errorHandler: { _, error in enumerationError = error; return false })
        else { throw CocoaError(.fileReadUnknown) }
        var result: Int64 = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            if values.isRegularFile == true { result += Int64(values.fileSize ?? 0) }
        }
        if let enumerationError { throw enumerationError }
        return result
    }
}
