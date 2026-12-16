import XCTest
import SwiftData
@testable import InspectLocal

@MainActor final class FinanceTests: XCTestCase {
    private func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    private func repository(_ root: URL) throws -> StorageRepository {
        try StorageRepository(root: root.appendingPathComponent("Data"), cache: root.appendingPathComponent("Cache"), spaceCheck: { _, _ in })
    }
    private func run(_ store: LocalStore, date: Date = .now) throws -> UUID {
        try store.createRun(date: date, cafeIDs: [store.cafes()[0].id], questionnaire: .initial())
    }
    private func operation(_ kind: FinanceKind, _ cents: Int64, runID: UUID? = nil, date: Date = .now) -> FinanceOperation {
        var op = FinanceOperation(); op.kind = kind; op.amount = cents; op.runID = runID; op.date = WorkDate.day(date); return op
    }
    private func report(_ store: LocalStore) async throws -> FinanceReport { try await store.financeReport(range: FinanceRange(from: .now, through: .now)) }

    func testMoneyParsesKopecksWithoutRoundingAndRejectsMalformedOrOverflowingInput() throws {
        XCTAssertEqual(try Money.parse("1 135,09"), 113509)
        XCTAssertEqual(try Money.parse("0.1"), 10)
        XCTAssertEqual(try Money.parse("-92233720368547758.08", signed: true), Int64.min)
        for value in ["1.009", "1e2", "NaN", "--1", "-1", "1,2.3", "92233720368547758.08"] { XCTAssertThrowsError(try Money.parse(value), value) }
    }
    func testReferencePaymentClosesBothBalancesAndSplitMustEqualTotal() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try repository(root).open(), id = try run(store)
        for op in [operation(.advance, 100000), operation(.expense, 113500, runID: id), operation(.accrual, 300000, runID: id)] {
            try await store.saveFinance(op, expectedVersion: nil, reason: "Создание")
        }
        let before = try await report(store)
        XCTAssertEqual(before.all, FinanceBalance(p: -13500, w: 300000)); XCTAssertEqual(try before.all.debt, 313500)
        var payment = operation(.payment, 313500); payment.work = 300000; payment.reimbursement = 13500
        var bad = payment; bad.advance = 1
        do { try await store.saveFinance(bad, expectedVersion: nil, reason: "Ошибка"); XCTFail() } catch FinanceError.split {}
        try await store.saveFinance(payment, expectedVersion: nil, reason: "Выплата")
        let result = try await report(store); XCTAssertEqual(result.all, FinanceBalance())
        XCTAssertEqual(result.operations, 4)
    }
    func testEditsCancellationReactivationAndOpeningHistoryNeverCountTwice() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try repository(root).open()
        var op = operation(.advance, 10000)
        try await store.saveFinance(op, expectedVersion: nil, reason: "Создание")
        op.amount = 15000; try await store.saveFinance(op, expectedVersion: 1, reason: "Уточнена сумма")
        op.cancelled = true; try await store.saveFinance(op, expectedVersion: 2, reason: "Отмена")
        var value = try await report(store); XCTAssertEqual(value.all.p, 0)
        op.cancelled = false; try await store.saveFinance(op, expectedVersion: 3, reason: "Возобновление")
        var opening = FinanceOperation(id: FinanceOperation.openingID, kind: .opening)
        opening.openingP = -5000; opening.openingW = 20000
        try await store.saveFinance(opening, expectedVersion: nil, reason: "Начальные остатки")
        opening.openingP = 1000; try await store.saveFinance(opening, expectedVersion: 1, reason: "Уточнение остатка")
        value = try await report(store); XCTAssertEqual(value.all, FinanceBalance(p: 16000, w: 20000))
        XCTAssertEqual(try store.financeHistory(op.id).map(\.version), [4,3,2,1])
        XCTAssertEqual(try store.financeHistory(opening.id).count, 2)
        do { try await store.saveFinance(op, expectedVersion: 1, reason: "Устаревшая правка"); XCTFail() } catch FinanceError.changed {}
        XCTAssertEqual(try store.financeHistory(op.id).count, 4)
    }
    func testPeriodCarriesEarlierBalancesAndDoesNotLimitHistoricalOrFutureDates() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try repository(root).open()
        let date = WorkDate.day(.now), old = date.addingTimeInterval(-86400 * 2000), future = date.addingTimeInterval(86400 * 2000)
        for op in [operation(.advance, 12000, date: old), operation(.returned, 3000, date: date), operation(.advance, 7000, date: future)] {
            try await store.saveFinance(op, expectedVersion: nil, reason: "Создание")
        }
        let r = try await report(store)
        XCTAssertEqual(r.before.p, 12000); XCTAssertEqual(r.movement.p, -3000); XCTAssertEqual(r.closing.p, 9000); XCTAssertEqual(r.all.p, 16000)
        XCTAssertEqual(try store.financePage(range: FinanceRange(from: old, through: old)).count, 1)
    }
    func testFinancialHistoryProtectsRunAndPointEvenAfterCancellationAndLinkChange() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try repository(root).open(), first = try run(store), second = try run(store)
        let point = try store.runVisits(runID: first)[0]
        var op = operation(.expense, 100, runID: first); op.visitID = point.id
        try await store.saveFinance(op, expectedVersion: nil, reason: "Покупка")
        XCTAssertThrowsError(try store.removeRunVisit(runID: first, visitID: point.id))
        op.runID = second; op.visitID = nil; op.cancelled = true
        try await store.saveFinance(op, expectedVersion: 1, reason: "Исправление и отмена")
        XCTAssertThrowsError(try store.deleteUntouchedRun(runID: first))
        try store.finishRun(runID: first); try store.finishRun(runID: second)
        let selection = try store.historySelection(from: .now, through: .now)
        XCTAssertTrue(selection.runIDs.isEmpty); XCTAssertEqual(selection.protectedRuns, 2)
    }
    func testFailedCommitRollsBackCurrentAndAuditTogether() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let fault = FinanceSaveFault()
        let store = try LocalStore(directory: root.appendingPathComponent("Data"), cacheDirectory: root.appendingPathComponent("Cache"), commit: {
            if fault.enabled { throw CocoaError(.fileWriteOutOfSpace) }; try $0.save()
        })
        fault.enabled = true
        let op = operation(.advance, 100)
        do { try await store.saveFinance(op, expectedVersion: nil, reason: "Создание"); XCTFail() } catch {}
        XCTAssertNil(try store.financeEntry(op.id)); XCTAssertTrue(try store.financeHistory(op.id).isEmpty)
        fault.enabled = false; try await store.saveFinance(op, expectedVersion: nil, reason: "Повтор")
        XCTAssertEqual(try store.financeHistory(op.id).count, 1)
    }
    func testFinancialBackupRestoresAuditBalancesAndRejectsMissingAuditEvenWithValidChecksum() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try repository(root), store = try repo.open()
        var op = operation(.advance, 12345); try await store.saveFinance(op, expectedVersion: nil, reason: "Создание")
        op.amount = 23456; try await store.saveFinance(op, expectedVersion: 1, reason: "Уточнение")
        let file = try await repo.export(store), prepared = try await repo.prepareRestore(from: file)
        XCTAssertEqual(prepared.summary.financeOperations, 1); XCTAssertEqual(prepared.summary.financeRevisions, 2)
        let restored = try await repo.activate(prepared)
        XCTAssertEqual(try restored.store.financeHistory(op.id).count, 2)
        let result = try await report(restored.store); XCTAssertEqual(result.all.p, 23456)
        let bad = root.appendingPathComponent("no-audit.inspectbackup"), reader = try BackupReader(url: file)
        guard case .header(let header) = try reader.next() else { return XCTFail() }
        let writer = try BackupWriter(url: bad, header: header)
        while let record = try reader.next() {
            if case .footer = record { break }
            if case .financeRevision = record { continue }
            try writer.append(record)
        }
        try writer.finish()
        do { _ = try await repo.prepareRestore(from: bad); XCTFail() } catch {}
        XCTAssertEqual(try repo.open().financeHistory(op.id).count, 2)
    }
    func testSchemaFourMigrationPreservesExistingRunAndIntroducesEmptyFinanceTables() throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let id = UUID()
        do {
            let schema = Schema(versionedSchema: StorageV4.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration("InspectLocal", schema: schema, url: root.appendingPathComponent("inspect.sqlite"), cloudKitDatabase: .none)])
            let context = ModelContext(container); context.insert(StorageV1.Preferences())
            context.insert(StorageV3.InspectionRun(id: id, date: .now)); try context.save()
        }
        let store = try LocalStore(directory: root, cacheDirectory: root.appendingPathComponent("Cache"))
        XCTAssertEqual(try store.run(id: id).id, id)
        XCTAssertNil(try store.financeEntry(FinanceOperation.openingID))
    }
    func testExportProducesExactCSVAndXLSXWithAuditAndFormulaTextEscaped() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try repository(root).open()
        var op = operation(.advance, 113509); op.note = "=HYPERLINK(\"test\"); строка & <текст>\nследующая"
        try await store.saveFinance(op, expectedVersion: nil, reason: "Создание")
        op.amount = 123456; try await store.saveFinance(op, expectedVersion: 1, reason: "Уточнение суммы")
        let range = try FinanceRange(from: .now, through: .now)
        try FileManager.default.removeItem(at: store.cacheDirectory) // OS may purge the cache directory.
        let csv = try await store.exportFinance(range: range, format: .csv)
        let text = try String(contentsOf: csv, encoding: .utf8)
        XCTAssertEqual(try Data(contentsOf: csv).prefix(3), Data([0xef,0xbb,0xbf])); XCTAssertTrue(text.contains("1234,56"))
        XCTAssertTrue(text.contains("'=HYPERLINK")); XCTAssertTrue(text.contains("Уточнение суммы"))
        let xlsx = try await store.exportFinance(range: range, format: .xlsx)
        XCTAssertEqual(try Data(contentsOf: xlsx).prefix(2), Data("PK".utf8))
        for (url,name) in [(csv,"finance-fixture.csv"),(xlsx,"finance-fixture.xlsx")] {
            let attachment = XCTAttachment(contentsOfFile: url); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        }
        XCTAssertEqual(try store.financeHistory(op.id).count, 2)
    }
    func testOldSchemaFourBackupRestoresWithEmptyFinances() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try repository(root), store = try repo.open(), source = try await repo.export(store)
        let reader = try BackupReader(url: source)
        guard case .header(var header) = try reader.next() else { return XCTFail() }
        header.schema = 4
        let file = root.appendingPathComponent("old.inspectbackup"), writer = try BackupWriter(url: file, header: header)
        while let record = try reader.next() { if case .footer = record { break }; try writer.append(record) }
        try writer.finish()
        let candidate = try await repo.prepareRestore(from: file)
        XCTAssertEqual(candidate.summary.cafes, 83); XCTAssertEqual(candidate.summary.financeOperations, 0)
        repo.discard(candidate)
    }
    func testRunSearchFindsOlderDatesAndAddressesAndRejectsWrongPointLink() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try repository(root).open(), old = WorkDate.day(.now).addingTimeInterval(-86400 * 400)
        let first = try run(store, date: old), second = try run(store)
        let dated = try await store.financeRunChoices(search: LocalStore.financeDate(old))
        XCTAssertTrue(dated.contains { $0.id == first })
        let point = try store.runVisits(runID: first)[0]
        let addressed = try await store.financeRunChoices(search: point.cafe.address)
        XCTAssertTrue(addressed.contains { $0.id == first })
        var op = operation(.expense, 100, runID: second); op.visitID = point.id
        do { try await store.saveFinance(op, expectedVersion: nil, reason: "Ошибка связи"); XCTFail() } catch FinanceError.link {}
        XCTAssertNil(try store.financeEntry(op.id))
    }
    func testOverflowIsRejectedWithoutAppendingCurrentOrHistory() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try repository(root).open()
        let first = operation(.advance, Int64.max); try await store.saveFinance(first, expectedVersion: nil, reason: "Большая сумма")
        let second = operation(.advance, 1)
        do { try await store.saveFinance(second, expectedVersion: nil, reason: "Переполнение"); XCTFail() } catch FinanceError.overflow {}
        XCTAssertNil(try store.financeEntry(second.id)); XCTAssertTrue(try store.financeHistory(second.id).isEmpty)
    }

}
@MainActor private final class FinanceSaveFault { var enabled = false }
