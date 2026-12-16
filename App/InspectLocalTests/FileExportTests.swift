import XCTest
@testable import InspectLocal

@MainActor final class FileExportTests: XCTestCase {
    private func workspace(_ root: URL) throws -> AppWorkspace {
        let repository = try StorageRepository(root: root.appendingPathComponent("Data"), cache: root.appendingPathComponent("Cache"), spaceCheck: { _,_ in })
        return try AppWorkspace(store: repository.open(), repository: repository)
    }
    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<10000 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Операция не завершилась", file: file, line: line)
    }
    func testPreparedFileIsHeldUntilExplicitSaveAndPreventsOtherStorageWork() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspace(root), url = root.appendingPathComponent("report.csv")
        try Data("Проверка".utf8).write(to: url)
        workspace.startFileExport("Экспорт", readyTitle: "Готово", noticeIdentifier: "finance-notice") { url }
        await waitUntil { workspace.storageOperation == nil }
        XCTAssertEqual(workspace.fileExport?.url, url); XCTAssertTrue(workspace.hasStorageWork)
        XCTAssertFalse(workspace.exportPickerPresented)
        var otherStarted = false
        workspace.startStorage("Очистка") { otherStarted = true }
        await Task.yield(); XCTAssertFalse(otherStarted)
        workspace.showFileExport(); XCTAssertTrue(workspace.exportPickerPresented)
        workspace.dismissFilePicker()
        XCTAssertFalse(workspace.exportPickerPresented)
        XCTAssertNotNil(workspace.fileExport); XCTAssertNil(workspace.exportNotice)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        workspace.finishFileExport(saved: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(workspace.hasStorageWork); XCTAssertFalse(workspace.exportPickerPresented)
        XCTAssertEqual(workspace.exportNoticeIdentifier, "finance-notice")
        XCTAssertTrue(workspace.exportNotice?.contains("сохранён") == true)
    }
    func testCancellationRemovesLateProducedFileAndPreservesPreferences() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspace(root), url = root.appendingPathComponent("late.inspectbackup")
        workspace.setRecipient("70001234567")
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        var started = false
        workspace.startFileExport("Экспорт", readyTitle: "Готово", noticeIdentifier: "storage-notice") {
            started = true
            var iterator = gate.stream.makeAsyncIterator()
            _ = await iterator.next()
            try Data("Поздний результат".utf8).write(to: url)
            return url
        }
        await waitUntil { started }
        XCTAssertFalse(workspace.storageExclusive)
        workspace.cancelStorage()
        await waitUntil { workspace.storageOperation == nil }
        XCTAssertNil(workspace.fileExport); XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotNil(workspace.storageError)
        XCTAssertEqual(try workspace.store.preferences().recipient, "70001234567")
    }
    func testPurgedTemporaryFileCanBePreparedAgainAndCancelledWithoutChangingData() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspace(root), url = root.appendingPathComponent("cache.csv")
        let count = try workspace.store.cafes().count
        try Data("Отчёт".utf8).write(to: url)
        workspace.startFileExport("Экспорт", readyTitle: "Готово", noticeIdentifier: "storage-notice") { url }
        await waitUntil { workspace.storageOperation == nil }
        try FileManager.default.removeItem(at: url)
        workspace.showFileExport()
        XCTAssertFalse(workspace.exportPickerPresented); XCTAssertNil(workspace.fileExport)
        XCTAssertNotNil(workspace.storageError)
        workspace.startFileExport("Повтор", readyTitle: "Готово", noticeIdentifier: "storage-notice") {
            try Data("Отчёт".utf8).write(to: url); return url
        }
        await waitUntil { workspace.storageOperation == nil }
        XCTAssertNil(workspace.storageError); XCTAssertNotNil(workspace.fileExport)
        workspace.finishFileExport(saved: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try workspace.store.cafes().count, count)
        XCTAssertTrue(workspace.exportNotice?.contains("отменено") == true)
    }
}
