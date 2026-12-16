import Foundation

// ZIP32, stored entries with data descriptors. Only generated package paths are supplied.
enum StoredZip {
    private static let crcTable: [UInt32] = (0..<256).map { number in
        var value = UInt32(number)
        for _ in 0..<8 { value = value & 1 == 1 ? (value >> 1) ^ 0xedb88320 : value >> 1 }
        return value
    }
    static func create(files: [(String, URL)], at output: URL) async throws {
        guard files.count < 65535 else { throw FinanceError.invalid }
        FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let handle = try FileHandle(forWritingTo: output); defer { try? handle.close() }
        var directory = Data(), offset: UInt64 = 0
        func write(_ data: Data) throws {
            guard offset + UInt64(data.count) < UInt64(UInt32.max) else { throw FinanceError.exportLimit }
            try handle.write(contentsOf: data); offset += UInt64(data.count)
        }
        for (name, url) in files {
            try Task.checkCancellation()
            let name = Data(name.utf8), start = UInt32(offset)
            guard name.count < 65535 else { throw FinanceError.invalid }
            var local = Data(); local.le(UInt32(0x04034b50)); local.le(UInt16(20)); local.le(UInt16(0x0808)); local.le(UInt16(0))
            local.le(UInt16(0)); local.le(UInt16(33)); local.le(UInt32(0)); local.le(UInt32(0)); local.le(UInt32(0))
            local.le(UInt16(name.count)); local.le(UInt16(0)); local.append(name); try write(local)
            let input = try FileHandle(forReadingFrom: url)
            var size: UInt64 = 0, crc = UInt32.max
            do {
                while let data = try input.read(upToCount: 65536), !data.isEmpty {
                    try Task.checkCancellation()
                    for byte in data { crc = (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 255)] }
                    size += UInt64(data.count)
                    guard size < UInt64(UInt32.max) else { throw FinanceError.exportLimit }
                    try write(data); await Task.yield()
                }
                try input.close()
            } catch { try? input.close(); throw error }
            crc ^= UInt32.max
            var descriptor = Data(); descriptor.le(UInt32(0x08074b50)); descriptor.le(crc); descriptor.le(UInt32(size)); descriptor.le(UInt32(size)); try write(descriptor)
            directory.le(UInt32(0x02014b50)); directory.le(UInt16(20)); directory.le(UInt16(20)); directory.le(UInt16(0x0808)); directory.le(UInt16(0))
            directory.le(UInt16(0)); directory.le(UInt16(33)); directory.le(crc); directory.le(UInt32(size)); directory.le(UInt32(size))
            directory.le(UInt16(name.count)); directory.le(UInt16(0)); directory.le(UInt16(0)); directory.le(UInt16(0)); directory.le(UInt16(0))
            directory.le(UInt32(0)); directory.le(start); directory.append(name)
        }
        let start = UInt32(offset); try write(directory)
        var end = Data(); end.le(UInt32(0x06054b50)); end.le(UInt16(0)); end.le(UInt16(0))
        end.le(UInt16(files.count)); end.le(UInt16(files.count)); end.le(UInt32(directory.count)); end.le(start); end.le(UInt16(0))
        try write(end); try handle.synchronize()
    }
}
private extension Data {
    mutating func le<T: FixedWidthInteger>(_ value: T) {
        var value = value.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}
