import Foundation
import SwiftData

enum FinanceExportFormat: String, CaseIterable, Identifiable, Sendable { case csv, xlsx; var id: String { rawValue } }
enum FinanceCell { case text(String), money(Int64) }

final class FinanceTableWriter {
    private let handle: FileHandle
    private let excel: Bool
    private var rowNumber = 0
    init(url: URL, excel: Bool) throws {
        self.excel = excel
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        handle = try FileHandle(forWritingTo: url)
        try write(excel ? "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><cols><col min=\"1\" max=\"17\" width=\"24\" customWidth=\"1\"/></cols><sheetData>" : "\u{feff}")
    }
    deinit { try? handle.close() }
    func row(_ cells: [FinanceCell]) throws {
        rowNumber += 1
        guard rowNumber <= 1_048_576 else { throw FinanceError.exportLimit }
        if excel {
            var xml = "<row r=\"\(rowNumber)\">"
            for (index, cell) in cells.enumerated() {
                let coordinate = String(UnicodeScalar(65 + index)!) + String(rowNumber)
                switch cell {
                case .text(let value): xml += "<c r=\"\(coordinate)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(Self.xml(value))</t></is></c>"
                case .money(let value):
                    // Excel numbers have 15 significant digits. Preserve larger exact amounts as text.
                    if value.magnitude > 999_999_999_999_999 {
                        xml += "<c r=\"\(coordinate)\" t=\"inlineStr\"><is><t>\(Money.input(value))</t></is></c>"
                    } else { xml += "<c r=\"\(coordinate)\" s=\"1\"><v>\(Money.input(value))</v></c>" }
                }
            }
            try write(xml + "</row>")
        } else {
            try write(cells.map { cell -> String in
                switch cell {
                case .text(let text): return Self.csv(text)
                case .money(let value): return "\"" + Money.input(value).replacingOccurrences(of: ".", with: ",") + "\""
                }
            }.joined(separator: ";") + "\r\n")
        }
    }
    func finish() throws {
        if excel { try write("</sheetData><autoFilter ref=\"A1:Q\(max(1,rowNumber))\"/></worksheet>") }
        try handle.synchronize(); try handle.close()
    }
    private func write(_ value: String) throws { try handle.write(contentsOf: Data(value.utf8)) }
    static func csv(_ text: String) -> String {
        let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first
        let value = first.map { "=+-@".contains($0) } == true || text.hasPrefix("\t") || text.hasPrefix("\r") ? "'" + text : text
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
    static func xml(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value == 9 || $0.value == 10 || $0.value == 13 || ($0.value >= 32 && $0.value != 0xfffe && $0.value != 0xffff) }))
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

extension LocalStore {
    func exportFinance(range: FinanceRange, format: FinanceExportFormat) async throws -> URL {
        try requireSaved()
        let expected = revision
        let count = try context.fetchCount(FetchDescriptor<StorageV5.FinanceRevision>())
        try Self.prepareDirectory(cacheDirectory)
        try checkBackupSpace(cacheDirectory, max(1_000_000, Int64(count) * 3072))
        let working = cacheDirectory.appendingPathComponent("finance-" + UUID().uuidString, isDirectory: true)
        try Self.prepareDirectory(working)
        defer { try? FileManager.default.removeItem(at: working) }
        let output = cacheDirectory.appendingPathComponent("Inspect-Finance-" + UUID().uuidString + "." + format.rawValue)
        do {
            let sheet = format == .csv ? output : working.appendingPathComponent("sheet.xml")
            let table = try FinanceTableWriter(url: sheet, excel: format == .xlsx)
            try table.row(["Раздел","ID","Версия","Дата по Москве","Операция","Статус","Сумма, ₽","За работу, ₽","Возмещение, ₽","Аванс, ₽","P, ₽","W, ₽","Выезд","Точка","Комментарий","Причина правки","Записано UTC"].map(FinanceCell.text))
            let report = try await financeReport(range: range)
            for (name, balance) in [("Все операции (включая будущие)",report.all),("На начало периода",report.before),("Изменение за период",report.movement),("На конец периода",report.closing)] {
                var cells = Array(repeating: FinanceCell.text(""), count: 17)
                cells[0] = .text(name); cells[3] = .text(Self.financeDate(range.start) + " — " + Self.financeDate(range.end.addingTimeInterval(-1)))
                cells[10] = .money(balance.p); cells[11] = .money(balance.w); try table.row(cells)
            }
            var selected: Set<UUID> = []
            try await scanFinanceEntries(sortBy: [SortDescriptor(\.date), SortDescriptor(\.id)]) { op in
                if op.kind == .opening || (op.date >= range.start && op.date < range.end) {
                    selected.insert(op.id)
                    let version = try self.financeRecord(op.id)?.version ?? 0
                    try table.row(Self.financeCells(op, version: version, section: "Текущая запись"))
                }
            }
            try await backupRows(FetchDescriptor<StorageV5.FinanceRevision>(sortBy: [SortDescriptor(\.operationID), SortDescriptor(\.version)])) { row in
                if selected.contains(row.operationID) {
                    let op = try FinanceOperation.decode(row.data)
                    var cells = try Self.financeCells(op, version: row.version, section: "История")
                    cells[15] = .text(row.reason); cells[16] = .text(row.recordedAt.ISO8601Format()); try table.row(cells)
                }
            }
            guard revision == expected else { throw FinanceError.changed }
            try Task.checkCancellation(); try table.finish()
            if format == .xlsx {
                let files = try Self.excelParts(in: working, sheet: sheet)
                let packaging = Task.detached(priority: .utility) { try await StoredZip.create(files: files, at: output) }
                try await withTaskCancellationHandler { try await packaging.value } onCancel: { packaging.cancel() }
                try Task.checkCancellation()
            }
            guard revision == expected else { throw FinanceError.changed }
            return output
        } catch { try? FileManager.default.removeItem(at: output); throw error }
    }
    static func financeDate(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = WorkDate.timeZone; formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
    private static func financeCells(_ op: FinanceOperation, version: Int, section: String) throws -> [FinanceCell] {
        let delta = op.delta
        return [.text(section),.text(op.id.uuidString),.text(String(version)),.text(financeDate(op.date)),.text(op.kind.title),.text(op.cancelled ? "Отменена" : "Действует"),
            .money(op.amount),.money(op.work),.money(op.reimbursement),.money(op.advance),.money(try Money.integer(delta.p)),.money(try Money.integer(delta.w)),
            .text(op.runID?.uuidString ?? ""),.text(op.visitID?.uuidString ?? ""),.text(op.note),.text(""),.text("")]
    }
    private static func excelParts(in root: URL, sheet: URL) throws -> [(String, URL)] {
        let ns = "http://schemas.openxmlformats.org"
        let parts: [(String,String)] = [
            ("[Content_Types].xml", "<Types xmlns=\"\(ns)/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>"),
            ("_rels/.rels", "<Relationships xmlns=\"\(ns)/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(ns)/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"),
            ("xl/workbook.xml", "<workbook xmlns=\"\(ns)/spreadsheetml/2006/main\" xmlns:r=\"\(ns)/officeDocument/2006/relationships\"><bookViews><workbookView/></bookViews><sheets><sheet name=\"Финансы\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"),
            ("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"\(ns)/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(ns)/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"\(ns)/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"),
            ("xl/styles.xml", "<styleSheet xmlns=\"\(ns)/spreadsheetml/2006/main\"><numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"0.00\"/></numFmts><fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border/></borders><cellStyleXfs count=\"1\"><xf/></cellStyleXfs><cellXfs count=\"2\"><xf xfId=\"0\"/><xf numFmtId=\"164\" applyNumberFormat=\"1\" xfId=\"0\"/></cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>")]
        var files = [("xl/worksheets/sheet1.xml",sheet)]
        for (index,part) in parts.enumerated() {
            let url = root.appendingPathComponent("part-\(index).xml"); try Data(part.1.utf8).write(to: url, options: [.completeFileProtectionUntilFirstUserAuthentication])
            files.append((part.0,url))
        }
        return files
    }
}
