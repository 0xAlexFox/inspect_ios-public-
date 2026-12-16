import XCTest
import SwiftData
import Darwin
@testable import InspectLocal

@MainActor final class LoadedHistoryTests: XCTestCase {
    private func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    private func repository(_ root: URL) throws -> StorageRepository {
        try StorageRepository(root: root.appendingPathComponent("Data"), cache: root.appendingPathComponent("Cache"), spaceCheck: { _,_ in })
    }
    func testEndToEndReportTemplateFinanceCleanupAndRestore() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try repository(root), store = try repo.open(), workspace = try AppWorkspace(store: store, repository: repo)
        let cafes = try store.cafes(), day = WorkDate.day(.now)
        let template = try store.activeTemplate()
        let runID = try store.createRun(date: day, cafeIDs: Array(cafes.prefix(2)).map(\.id), questionnaire: template.snapshot)
        let visit = try store.runVisits(runID: runID)[0], content = try ReportFixtures.complete()
        try store.saveVisitContent(id: visit.id, answers: content.answers, generatedText: ReportEngine.generate(content: content, address: visit.cafe.address), manualText: "Контрольный окончательный текст")
        try store.completeReport(id: visit.id); try store.finishRun(runID: runID)
        for (kind,amount) in [(FinanceKind.advance,Int64(100000)),(.expense,113500),(.accrual,300000)] {
            var op = FinanceOperation(); op.kind = kind; op.amount = amount; op.date = day
            if kind.needsRun { op.runID = runID }; if kind == .expense { op.visitID = visit.id }
            try await store.saveFinance(op, expectedVersion: nil, reason: "Контрольный сценарий")
        }
        var payment = FinanceOperation(); payment.kind = .payment; payment.amount = 313500; payment.work = 300000; payment.reimbursement = 13500
        try await store.saveFinance(payment, expectedVersion: nil, reason: "Закрытие долга")
        var changed = template.snapshot
        changed.questions.append(QuestionDefinition(id: "new-control", title: "Новый вопрос", kind: "text", reportRole: "custom"))
        try store.saveActiveTemplate(changed, expectedData: template.data)
        try store.reopenRun(runID: runID)
        try store.addRunCafes(runID: runID, cafeIDs: [cafes[2].id], questionnaire: store.activeTemplate().snapshot)
        let added = try store.runVisits(runID: runID).last!
        try store.saveVisitContent(id: added.id, answers: ["new-control": .text("Черновой ответ")], generatedText: "", manualText: nil)
        XCTAssertThrowsError(try store.finishRun(runID: runID))
        try store.skipRunVisit(runID: runID, visitID: added.id, skip: true)
        try store.changeRunDate(runID: runID, date: day.addingTimeInterval(86400))
        try store.finishRun(runID: runID)
        let unlinked = try store.createRun(date: day, cafeIDs: [cafes[3].id], questionnaire: changed)
        try store.finishRun(runID: unlinked)
        let selection = try store.historySelection(from: day, through: day.addingTimeInterval(86400))
        XCTAssertEqual(selection.runIDs, [unlinked])
        let cleaned = try await repo.prepareCleanup(store: store, selection: selection)
        workspace.use(try await repo.activate(cleaned))
        let file = try await repo.export(workspace.store)
        let prepared = try await repo.prepareRestore(from: file)
        workspace.use(try await repo.activate(prepared))
        let restored = workspace.store
        XCTAssertThrowsError(try restored.run(id: unlinked))
        XCTAssertEqual(try restored.completedReport(id: visit.id)?.text, "Контрольный окончательный текст")
        XCTAssertEqual(try restored.completedReport(id: visit.id)?.workDate, day)
        XCTAssertEqual(try restored.visitContent(id: visit.id).questionnaire, template.snapshot)
        XCTAssertEqual(try restored.visitContent(id: added.id).answers["new-control"], .text("Черновой ответ"))
        XCTAssertEqual(try restored.activeTemplate().snapshot, changed)
        let balances = try await restored.financeReport(range: FinanceRange(from: day, through: day.addingTimeInterval(86400)))
        XCTAssertEqual(balances.all, FinanceBalance())
        XCTAssertTrue(try restored.hasFinance(runID: runID))
        let csv = try await restored.exportFinance(range: FinanceRange(from: day, through: day), format: .csv)
        XCTAssertTrue(try String(contentsOf: csv, encoding: .utf8).contains("3135"))
    }

    func testLoadedHistoryQueriesExportsAndFullRestore() async throws {
        let root = root(); defer { try? FileManager.default.removeItem(at: root) }
        let metrics = HistoryMetrics(); metrics.start(); defer { metrics.stop() }
        let repo = try repository(root), store = try repo.open()
        let fixture = try await metrics.measure("fixture_300_runs_3000_visits") { try await self.populate(store) }
        let range = try FinanceRange(from: fixture.start, through: fixture.end)
        let trips = try await metrics.measure("latest_50_runs") { try store.runs(limit: 50) }
        XCTAssertEqual(trips.count, 50)
        let reports = try await metrics.measure("latest_50_completed_reports") { try store.completedReports(limit: 50) }
        XCTAssertEqual(reports.count, 50)
        let search = try await metrics.measure("run_address_search_50") { try await store.financeRunChoices(search: fixture.address, limit: 50) }
        XCTAssertEqual(search.count, 50)
        let balances = try await metrics.measure("finance_report_all_dates") { try await store.financeReport(range: range) }
        XCTAssertEqual(balances.all, FinanceBalance(p: fixture.p, w: fixture.w))
        let csv = try await metrics.measure("finance_csv") { try await store.exportFinance(range: range, format: .csv) }
        let excel = try await metrics.measure("finance_xlsx") { try await store.exportFinance(range: range, format: .xlsx) }
        metrics.bytes["csv"] = try size(csv); metrics.bytes["xlsx"] = try size(excel)
        let backup = try await metrics.measure("backup_export") { try await repo.export(store) }
        metrics.bytes["backup"] = try size(backup)
        let prepared = try await metrics.measure("backup_prepare_restore") { try await repo.prepareRestore(from: backup) }
        XCTAssertEqual(prepared.summary.runs, 300); XCTAssertEqual(prepared.summary.visits, 3000)
        XCTAssertEqual(prepared.summary.reports, 1200); XCTAssertEqual(prepared.summary.financeOperations, 601)
        let active = try await metrics.measure("backup_activate") { try await repo.activate(prepared) }
        let restored = try await active.store.financeReport(range: range)
        XCTAssertEqual(restored.all, balances.all)
        XCTAssertEqual(try active.store.activeTemplate().snapshot.questions.count, fixture.newQuestions)
        let usage = try await repo.usage(active.store)
        metrics.bytes["active_database"] = usage.databaseBytes; metrics.bytes["retained"] = usage.retainedBytes
        metrics.sample(); metrics.stop()
        let data = try JSONEncoder().encode(metrics.value)
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "loaded-history-metrics.json"; attachment.lifetime = .keepAlways; add(attachment)
        print("Loaded history metrics: " + (String(data: data, encoding: .utf8) ?? ""))
    }
    private func size(_ url: URL) throws -> Int64 { Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
    private struct Fixture { var start: Date; var end: Date; var address: String; var p: Int64; var w: Int64; var newQuestions: Int }
    private func populate(_ store: LocalStore) async throws -> Fixture {
        let cafes = Array(try store.cafes().prefix(10)), initial = try store.activeTemplate()
        var changed = initial.snapshot
        changed.questions.append(QuestionDefinition(id: "load-note", title: "Дополнение", kind: "text", isRequired: false, reportPrefix: "Примечание: ", reportOrder: 70, reportRole: "custom"))
        try store.saveActiveTemplate(changed, expectedData: initial.data)
        let snapshots = [initial.snapshot,changed], complete = try ReportFixtures.complete()
        let locations = try cafes.map { try JSONEncoder().encode($0) }
        var full: [[Data]] = [], texts: [[String]] = [], blank: [Data] = []
        for snapshot in snapshots {
            var row: [Data] = [], generated: [String] = []
            for cafe in cafes {
                var content = complete; content.questionnaire = snapshot
                content.generatedText = try ReportEngine.generate(content: content, address: cafe.address)
                row.append(try JSONEncoder().encode(content)); generated.append(content.generatedText)
            }
            full.append(row); texts.append(generated); blank.append(try JSONEncoder().encode(VisitContent(questionnaire: snapshot)))
        }
        var page = ModelContext(store.container); page.autosaveEnabled = false
        var opening = FinanceOperation(id: FinanceOperation.openingID, kind: .opening); opening.openingP = 100000
        try insertFinance([opening], in: page)
        var p: Int64 = opening.openingP, w: Int64 = 0
        let end = WorkDate.day(.now)
        for index in 0..<300 {
            let date = end.addingTimeInterval(-Double(index * 3) * 86400), id = UUID(), closed = index.isMultiple(of: 2)
            let run = StorageV3.InspectionRun(id: id, date: date)
            run.state = closed ? RunState.completed.rawValue : RunState.active.rawValue; page.insert(run)
            let version = index < 150 ? 0 : 1
            var firstVisit: UUID?
            for j in 0..<10 {
                let visitID = UUID(), done = j.isMultiple(of: 3), cafe = cafes[j]
                let visit = StorageV1.Visit(id: visitID, runID: id, cafeID: cafe.id, cafeName: cafe.name, address: cafe.address, contentData: done ? full[version][j] : blank[version])
                visit.position = j; visit.state = done ? VisitState.completed.rawValue : closed ? VisitState.skipped.rawValue : VisitState.planned.rawValue
                page.insert(visit); page.insert(StorageV3.VisitLocation(visitID: visitID, snapshotData: locations[j]))
                if done {
                    let value = RunVisitValue(id: visitID, runID: id, cafe: cafe, position: j, state: .completed)
                    page.insert(StorageV4.CompletedReport(visit: value, workDate: date, completedAt: .now, text: texts[version][j]))
                }
                if j == 0 { firstVisit = visitID }
            }
            var expense = FinanceOperation(); expense.kind = .expense; expense.amount = 12345; expense.date = date; expense.runID = id; expense.visitID = firstVisit
            var versions = [expense]
            if index.isMultiple(of: 3) { expense.amount = 13345; versions.append(expense) }
            if index.isMultiple(of: 5) { expense.cancelled = true; versions.append(expense) }
            try insertFinance(versions, in: page); if !expense.cancelled { p -= expense.amount }
            var accrued = FinanceOperation(); accrued.kind = .accrual; accrued.amount = 300000; accrued.date = date; accrued.runID = id
            try insertFinance([accrued], in: page); w += accrued.amount
            if (index + 1).isMultiple(of: 10) {
                try page.save(); page = ModelContext(store.container); page.autosaveEnabled = false
                await Task.yield()
            }
        }
        try page.save()
        return Fixture(start: end.addingTimeInterval(-Double(299 * 3) * 86400), end: end, address: cafes[0].address, p: p, w: w, newQuestions: changed.questions.count)
    }
    private func insertFinance(_ versions: [FinanceOperation], in page: ModelContext) throws {
        var lastData = Data()
        for (index,op) in versions.enumerated() {
            try op.validate(); lastData = try JSONEncoder().encode(op)
            let revision = FinanceRevisionValue(id: UUID(), operationID: op.id, version: index+1, data: lastData, reason: "Контрольная версия \(index+1)", recordedAt: .now)
            page.insert(StorageV5.FinanceRevision(revision, operation: op))
        }
        page.insert(StorageV5.FinanceEntry(operation: versions.last!, version: versions.count, data: lastData))
    }
}

private struct HistoryMetricValues: Codable {
    var seconds: [String:Double]
    var bytes: [String:Int64]
    var sampledPeakPhysicalFootprintBytes: UInt64
    var sampleIntervalMilliseconds: Int
}
@MainActor private final class HistoryMetrics {
    var seconds: [String:Double] = [:]
    var bytes: [String:Int64] = [:]
    private var peak: UInt64 = 0
    private var task: Task<Void,Never>?
    var value: HistoryMetricValues { HistoryMetricValues(seconds: seconds, bytes: bytes, sampledPeakPhysicalFootprintBytes: peak, sampleIntervalMilliseconds: 100) }
    func start() { sample(); task = Task { @MainActor in
        while !Task.isCancelled { sample(); do { try await Task.sleep(for: .milliseconds(100)) } catch { break } }
    } }
    func stop() { task?.cancel(); task = nil }
    func sample() {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        if result == KERN_SUCCESS { peak = max(peak,info.phys_footprint) }
    }
    func measure<T>(_ name: String, _ action: @MainActor () async throws -> T) async rethrows -> T {
        let clock = ContinuousClock(), start = ContinuousClock.now
        let result = try await action(), elapsed = clock.now - start
        seconds[name] = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        sample(); return result
    }
}
