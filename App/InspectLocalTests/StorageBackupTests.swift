import XCTest
import SwiftData
@testable import InspectLocal

@MainActor final class StorageBackupTests: XCTestCase {
    private func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    private func repo(_ root: URL) throws -> StorageRepository {
        try StorageRepository(root: root.appendingPathComponent("Data"), cache: root.appendingPathComponent("Cache"), spaceCheck: { _, _ in })
    }
    private func populate(_ store: LocalStore) throws -> [RunVisitValue] {
        let cafes = try store.cafes()
        let id = try store.createRun(date: Date(timeIntervalSince1970: 1_790_000_000), cafeIDs: Array(cafes.prefix(3)).map(\.id), questionnaire: .initial())
        let visits = try store.runVisits(runID: id)
        let complete = try ReportFixtures.complete()
        try store.saveVisitContent(id: visits[0].id, answers: complete.answers,
            generatedText: ReportEngine.generate(content: complete, address: visits[0].cafe.address), manualText: "Окончательная ручная версия")
        try store.completeReport(id: visits[0].id)
        try store.saveVisitContent(id: visits[1].id, answers: ["line_greeting": .choices(["yes"])], generatedText: "", manualText: "Черновая версия", manualNeedsReview: true)
        try store.skipRunVisit(runID: id, visitID: visits[1].id, skip: true)
        try store.finishRun(runID: id)
        try store.savePreferences(PreferencesValue(theme: .dark, recipient: "+70001234567"))
        var questions = try QuestionnaireSnapshot.initial(); questions.questions[0].title = "Изменённый шаблон"
        try store.saveQuestionnaire(id: UUID(), title: "Новый шаблон", snapshot: questions)
        var cafe = CafeDraft(visits[0].cafe); cafe.address = "Изменённый адрес"; cafe.routeReviewed = true
        cafe.latitude = ""; cafe.longitude = ""; cafe.mapURL = ""
        try store.saveCafe(id: visits[0].cafe.id, draft: cafe)
        return visits
    }

    func testBackupRoundTripKeepsEveryEntitySnapshotsAndManualVersionsAndUndo() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try repo(root), original = try repository.open(), visits = try populate(original)
        let contents = try visits.map { try original.visitContent(id: $0.id) }
        let completed = try original.completedReport(id: visits[0].id)
        let file = try await repository.export(original)
        let prepared = try await repository.prepareRestore(from: file)
        XCTAssertEqual(prepared.summary.cafes, 83); XCTAssertEqual(prepared.summary.runs, 1)
        XCTAssertEqual(prepared.summary.visits, 3); XCTAssertEqual(prepared.summary.reports, 1)
        XCTAssertEqual(try repository.manifest().current, "legacy", "Inspection must not switch the active database")
        let active = try await repository.activate(prepared)
        XCTAssertEqual(active.preferences, try original.preferences())
        XCTAssertEqual(try active.store.completedReport(id: visits[0].id), completed)
        XCTAssertEqual(try visits.map { try active.store.visitContent(id: $0.id) }, contents)
        XCTAssertEqual(try active.store.runVisits(runID: visits[0].runID).map(\.cafe), visits.map(\.cafe))
        XCTAssertEqual(try active.store.cafes(), try original.cafes())
        XCTAssertEqual(try active.store.context.fetchCount(FetchDescriptor<StorageV1.Questionnaire>()), 1)
        XCTAssertTrue(try repository.previousAvailable())
        let reopened = try repo(root).open()
        XCTAssertEqual(try reopened.completedReport(id: visits[0].id), completed)
        let undo = try await repository.undo()
        XCTAssertEqual(undo.store.directory, original.directory)
        XCTAssertEqual(try undo.store.visitContent(id: visits[1].id).manualText, "Черновая версия")
        let excluded = try active.store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(excluded.isExcludedFromBackup, true)
    }

    func testDamageUnsupportedVersionAndDuplicateRecordsNeverChangeCurrentStore() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try repo(root), original = try repository.open()
        let visits = try populate(original), file = try await repository.export(original)
        var damaged = try Data(contentsOf: file); damaged.removeLast(20)
        let bad = root.appendingPathComponent("broken.inspectbackup"); try damaged.write(to: bad)
        do { _ = try await repository.prepareRestore(from: bad); XCTFail("Truncation must fail") } catch {}
        let unsupported = root.appendingPathComponent("future.inspectbackup")
        var header = BackupHeader(); header.schema = 99
        let future = try BackupWriter(url: unsupported, header: header); try future.finish()
        do { _ = try await repository.prepareRestore(from: unsupported); XCTFail("Future schema must fail") } catch {}
        let duplicate = root.appendingPathComponent("duplicate.inspectbackup")
        let writer = try BackupWriter(url: duplicate, header: BackupHeader())
        let p = BackupRecord.preferences(BackupPreferences(theme: "dark", recipient: "1"))
        try writer.append(p); try writer.append(p); try writer.finish()
        do { _ = try await repository.prepareRestore(from: duplicate); XCTFail("Duplicates must fail before upsert") } catch {}
        XCTAssertEqual(try repository.manifest().current, "legacy")
        XCTAssertEqual(try repository.open().completedReport(id: visits[0].id)?.text, "Окончательная ручная версия")
        XCTAssertEqual(try original.cafes().count, 83)
    }

    func testFailedPromotionAndCancelledPreviewLeaveOriginalAndAllowRetry() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let fault = StoragePromotionFault()
        let repository = try StorageRepository(root: root.appendingPathComponent("Data"), cache: root.appendingPathComponent("Cache"), spaceCheck: { _, _ in }) { data, url in
            if fault.enabled { throw CocoaError(.fileWriteOutOfSpace) }; try data.write(to: url, options: .atomic)
        }
        let original = try repository.open(); _ = try populate(original)
        let file = try await repository.export(original), prepared = try await repository.prepareRestore(from: file)
        repository.discard(prepared)
        XCTAssertFalse(FileManager.default.fileExists(atPath: prepared.store.directory.path))
        XCTAssertEqual(try repository.manifest().current, "legacy")
        let retry = try await repository.prepareRestore(from: file)
        fault.enabled = true
        do { _ = try await repository.activate(retry); XCTFail("Manifest write fault must fail") } catch {}
        XCTAssertEqual(try repository.manifest().current, "legacy")
        XCTAssertEqual(try repository.open().runs().count, 1)
        fault.enabled = false
        _ = try await repository.activate(retry)
        XCTAssertEqual(try repository.manifest().current, retry.id)
    }

    func testCacheIsSeparateAndUnsavedReportCannotBeBackedUp() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try repo(root), store = try repository.open(), visits = try populate(store)
        try Data("cache".utf8).write(to: repository.cache.appendingPathComponent("temporary"))
        try repository.clearCache()
        XCTAssertEqual(try store.completedReports().count, 1)
        XCTAssertEqual(try store.usage().cacheBytes, 0)
        store.pendingReportEdits[visits[1].id] = try store.visitContent(id: visits[1].id)
        do { _ = try await repository.export(store); XCTFail("Unsaved report edits must be visible, not silently excluded") } catch {}
    }
    func testCleanupKeepsActiveRunsDirectorySettingsAndCanUndoUntilCopiesAreRemoved() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try repo(root), store = try repository.open(), visits = try populate(store)
        let date = try store.run(id: visits[0].runID).date
        let activeID = try store.createRun(date: date, cafeIDs: [visits[0].cafe.id], questionnaire: .initial())
        let selection = try store.historySelection(from: date, through: date)
        XCTAssertEqual(selection.runIDs, [visits[0].runID]); XCTAssertEqual(selection.protectedRuns, 1)
        XCTAssertEqual(selection.visits, 3); XCTAssertEqual(selection.reports, 1)
        let prepared = try await repository.prepareCleanup(store: store, selection: selection)
        let activation = try await repository.activate(prepared)
        let workspace = try AppWorkspace(store: store, repository: repository); workspace.use(activation)
        XCTAssertEqual(try workspace.store.runs().map(\.id), [activeID])
        XCTAssertTrue(try workspace.store.completedReports().isEmpty)
        XCTAssertEqual(try workspace.store.cafes().count, 83)
        XCTAssertEqual(workspace.preferences.theme, .dark)
        XCTAssertThrowsError(try store.savePreferences(PreferencesValue()), "Retired screens cannot write the previous database")
        let undo = try await repository.undo(); workspace.use(undo)
        XCTAssertEqual(try workspace.store.completedReports().count, 1)
        let redo = try await repository.undo(); workspace.use(redo)
        try repository.discardRetainedCopies()
        XCTAssertFalse(try repository.previousAvailable())
        XCTAssertEqual(try repository.open().runs().map(\.id), [activeID])
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.root.appendingPathComponent("inspect.sqlite").path))
    }

    func testChangedSelectionAndReportsOutsidePeriodAreProtected() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try repo(root), store = try repository.open(), visits = try populate(store)
        let date = try store.run(id: visits[0].runID).date
        let selection = try store.historySelection(from: date, through: date)
        try store.savePreferences(PreferencesValue(theme: .light, recipient: "changed"))
        do { _ = try await repository.prepareCleanup(store: store, selection: selection); XCTFail("A stale preview must not replace newer data") } catch {}
        try store.reopenRun(runID: visits[0].runID)
        let newDate = date.addingTimeInterval(86400 * 30)
        try store.changeRunDate(runID: visits[0].runID, date: newDate)
        try store.finishRun(runID: visits[0].runID)
        let protected = try store.historySelection(from: newDate, through: newDate)
        XCTAssertTrue(protected.runIDs.isEmpty); XCTAssertEqual(protected.protectedRuns, 1)
        XCTAssertEqual(try repository.manifest().current, "legacy")
    }

    private func rewritten(_ source: URL, to target: URL, change: (BackupRecord) -> BackupRecord?) throws {
        let reader = try BackupReader(url: source)
        guard case .header(let header) = try reader.next() else { throw BackupError.invalidArchive }
        let writer = try BackupWriter(url: target, header: header)
        while let record = try reader.next() {
            if case .footer = record { break }
            if let value = change(record) { try writer.append(value) }
        }
        try writer.finish()
    }

    func testGraphValidationRejectsMissingSnapshotAndChangedCompletedTextEvenWithValidChecksum() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try repo(root), store = try repository.open(); _ = try populate(store)
        let file = try await repository.export(store)
        let noLocation = root.appendingPathComponent("missing-location.inspectbackup")
        try rewritten(file, to: noLocation) { record in if case .location = record { return nil }; return record }
        let badText = root.appendingPathComponent("bad-text.inspectbackup")
        try rewritten(file, to: badText) { record in
            if case .completion(var value) = record { value.text = "Подменённый текст"; return .completion(value) }
            return record
        }
        for invalid in [noLocation, badText] {
            do { _ = try await repository.prepareRestore(from: invalid); XCTFail("Broken graph must not be restored") } catch {}
        }
        XCTAssertEqual(try repository.manifest().current, "legacy")
        XCTAssertEqual(try store.completedReports().first?.text, "Окончательная ручная версия")
    }

    func testChecksumDetectsValidJSONModificationAndCancellationDoesNotSwitchData() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try repo(root), store = try repository.open(); _ = try populate(store)
        let file = try await repository.export(store)
        let text = try String(contentsOf: file, encoding: .utf8)
        let changed = text.replacingOccurrences(of: "+70001234567", with: "+79999999999")
        XCTAssertNotEqual(text, changed)
        let bad = root.appendingPathComponent("checksum.inspectbackup"); try Data(changed.utf8).write(to: bad)
        do { _ = try await repository.prepareRestore(from: bad); XCTFail("Checksum must detect modified JSON") } catch {}
        let task = Task { @MainActor in try await repository.prepareRestore(from: file) }
        task.cancel()
        do { let p = try await task.value; repository.discard(p); XCTFail("Cancellation must be observed") } catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(try repository.manifest().current, "legacy")
        XCTAssertEqual(try store.runs().count, 1)
    }

    func testRecoveryFromUnreadableDatabaseAndMalformedManifestPreservesOriginalFiles() async throws {
        let sourceRoot = root(); defer { try? FileManager.default.removeItem(at: sourceRoot) }
        let source = try repo(sourceRoot), store = try source.open(); _ = try populate(store)
        let file = try await source.export(store)
        for badManifest in [false, true] {
            let targetRoot = root(); defer { try? FileManager.default.removeItem(at: targetRoot) }
            let target = try repo(targetRoot)
            let oldFile = target.root.appendingPathComponent(badManifest ? "active-store.json" : "inspect.sqlite")
            let old = badManifest ? Data("broken manifest".utf8) : Data()
            try old.write(to: oldFile)
            XCTAssertThrowsError(try target.open())
            XCTAssertEqual(try Data(contentsOf: oldFile), old)
            let prepared = try await target.prepareRestore(from: file, recovering: true)
            _ = try await target.activate(prepared)
            XCTAssertEqual(try target.open().completedReports().first?.text, "Окончательная ручная версия")
            if !badManifest { XCTAssertEqual(try Data(contentsOf: oldFile), old) }
            else {
                let saved = try FileManager.default.contentsOfDirectory(at: target.root, includingPropertiesForKeys: nil)
                    .first { $0.lastPathComponent.hasPrefix("retained-manifest-") }
                XCTAssertEqual(try saved.map { try Data(contentsOf: $0) }, old)
            }
        }
    }

    func testMissingActiveGenerationIsNotRecreatedAndSpaceFailureLeavesCurrentIntact() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try repo(root), store = try repository.open(); _ = try populate(store)
        let file = try await repository.export(store)
        let blocked = try StorageRepository(root: repository.root, cache: repository.cache, spaceCheck: { _, _ in throw BackupError.insufficientSpace })
        do { _ = try await blocked.prepareRestore(from: file); XCTFail("Insufficient space must fail") } catch {}
        XCTAssertEqual(try repository.open().runs().count, 1)
        let missing = UUID().uuidString
        try JSONEncoder().encode(ActiveStoreManifest(current: missing)).write(to: repository.root.appendingPathComponent("active-store.json"))
        XCTAssertThrowsError(try repository.open())
        XCTAssertFalse(FileManager.default.fileExists(atPath: try repository.directory(for: missing).path))
    }

    func testStorageWarningCountsCacheAndRetainedFilesAndReaderRejectsOversizedFile() throws {
        XCTAssertFalse(StorageUsage(databaseBytes: 899_999_999, cacheBytes: 0).needsAttention)
        XCTAssertTrue(StorageUsage(databaseBytes: 800_000_000, cacheBytes: 50_000_000, retainedBytes: 50_000_000).needsAttention)
        let root = root(); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("oversized.inspectbackup")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(BackupReader.maximumFileBytes + 1)); try handle.close()
        XCTAssertThrowsError(try BackupReader(url: file))
    }

    func testMissingManifestDoesNotOpenOlderOrCreateEmptyDatabaseAndStagingDoesNotSwitch() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try repo(root), store = try repository.open(); _ = try populate(store)
        let file = try await repository.export(store)
        let prepared = try await repository.prepareRestore(from: file)
        XCTAssertEqual(try repository.open().runs().count, 1)
        XCTAssertEqual(try repository.manifest().current, "legacy")
        _ = try await repository.activate(prepared)
        try repository.discardRetainedCopies()
        try FileManager.default.removeItem(at: repository.root.appendingPathComponent("active-store.json"))
        XCTAssertThrowsError(try repository.open())
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.root.appendingPathComponent("inspect.sqlite").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: prepared.store.directory.appendingPathComponent("inspect.sqlite").path))
    }

    func testExtremeDateAndExcessiveVisibilityDepthAreRejectedBeforeNormalizationOrRendering() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try repo(root), store = try repository.open(); _ = try populate(store)
        let file = try await repository.export(store)
        let badDate = root.appendingPathComponent("date.inspectbackup")
        try rewritten(file, to: badDate) { record in
            if case .run(var value) = record { value.date = Date(timeIntervalSince1970: 1e100); return .run(value) }
            return record
        }
        let deep = root.appendingPathComponent("deep.inspectbackup")
        try rewritten(file, to: deep) { record in
            if case .questionnaire(var value) = record {
                let questions = (0..<130).map { index in
                    QuestionDefinition(id: "q\(index)", title: "Вопрос", kind: "single", options: [AnswerOption(id: "yes", label: "Да")],
                        visibleWhen: index == 0 ? nil : VisibilityCondition(questionID: "q\(index - 1)", optionID: "yes"))
                }
                value.data = try! JSONEncoder().encode(QuestionnaireSnapshot(questions: questions)); return .questionnaire(value)
            }
            return record
        }
        for invalid in [badDate, deep] {
            do { _ = try await repository.prepareRestore(from: invalid); XCTFail("Unbounded archive must be rejected") } catch {}
        }
        XCTAssertEqual(try repository.manifest().current, "legacy")
        XCTAssertEqual(try store.runs().count, 1)
    }

}
@MainActor private final class StoragePromotionFault { var enabled = false }
