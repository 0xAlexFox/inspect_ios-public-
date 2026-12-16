import Foundation
import CryptoKit

// Versioned line records avoid loading the whole history/file into RAM. SHA-256 detects damage;
// it is not a signature or encryption. All links and record values are validated separately.
final class BackupWriter {
    static let maximumRecordBytes = 32 * 1024 * 1024
    let handle: FileHandle
    private var hash = SHA256()
    private var count = 0
    private var bytesWritten: Int64 = 0
    private let encoder: JSONEncoder = { let value = JSONEncoder(); value.outputFormatting = [.sortedKeys]; return value }()
    init(url: URL, header: BackupHeader) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else { throw CocoaError(.fileWriteUnknown) }
        handle = try FileHandle(forWritingTo: url)
        try append(.header(header), counted: false)
    }
    deinit { try? handle.close() }
    func append(_ record: BackupRecord, counted: Bool = true) throws {
        var data = try encoder.encode(record)
        guard data.count <= Self.maximumRecordBytes else { throw BackupError.archiveTooLarge }
        data.append(10); try write(data); hash.update(data: data)
        if counted { count += 1 }
    }
    func finish() throws {
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        var data = try encoder.encode(BackupRecord.footer(BackupFooter(records: count, sha256: digest)))
        data.append(10); try write(data); try handle.synchronize(); try handle.close()
    }
    private func write(_ data: Data) throws {
        guard bytesWritten + Int64(data.count) <= BackupReader.maximumFileBytes else { throw BackupError.archiveTooLarge }
        try handle.write(contentsOf: data); bytesWritten += Int64(data.count)
    }
}

final class BackupReader {
    static let maximumFileBytes: Int64 = 2_000_000_000
    let handle: FileHandle
    private var buffer = Data()
    private var hash = SHA256()
    private var count = 0
    private var finished = false
    private var started = false
    private(set) var lastRecordBytes = 0
    init(url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, Int64(size) <= Self.maximumFileBytes else { throw BackupError.invalidArchive }
        handle = try FileHandle(forReadingFrom: url)
    }
    deinit { try? handle.close() }
    func next() throws -> BackupRecord? {
        if finished { return nil }
        guard let line = try readLine(), !line.isEmpty else { throw BackupError.invalidArchive }
        lastRecordBytes = line.count
        let record: BackupRecord
        do { record = try JSONDecoder().decode(BackupRecord.self, from: line) }
        catch { throw BackupError.invalidArchive }
        if case .footer(let footer) = record {
            guard started, footer.records == count,
                  footer.sha256 == hash.finalize().map({ String(format: "%02x", $0) }).joined(),
                  try readLine() == nil else { throw BackupError.invalidArchive }
            finished = true; return record
        }
        if !started {
            guard case .header(let header) = record else { throw BackupError.invalidArchive }
            guard header.product == "InspectLocal", header.format == 1, (header.schema == 4 || header.schema == 5) else { throw BackupError.unsupportedVersion }
            guard validBackupDate(header.createdAt) else { throw BackupError.invalidArchive }
            started = true
        } else {
            if case .header = record { throw BackupError.invalidArchive }
            count += 1
        }
        var hashed = line; hashed.append(10); hash.update(data: hashed)
        return record
    }
    private func readLine() throws -> Data? {
        while true {
            if let end = buffer.firstIndex(of: 10) {
                guard end - buffer.startIndex <= BackupWriter.maximumRecordBytes else { throw BackupError.invalidArchive }
                let line = Data(buffer[..<end]); buffer.removeSubrange(...end); return line
            }
            guard buffer.count <= BackupWriter.maximumRecordBytes else { throw BackupError.invalidArchive }
            let chunk = try handle.read(upToCount: 65_536) ?? Data()
            if chunk.isEmpty {
                guard buffer.isEmpty else { throw BackupError.invalidArchive } // truncated last record/footer
                return nil
            }
            buffer.append(chunk)
        }
    }
}
