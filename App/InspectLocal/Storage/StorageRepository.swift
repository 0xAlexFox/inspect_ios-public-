import Foundation
import CryptoKit

struct ActiveStoreManifest: Codable, Equatable {
    var version = 1
    var current = "legacy"
    var previous: String?
}

@MainActor struct ActivatedStore { let store: LocalStore; let preferences: PreferencesValue }

@MainActor final class PreparedRestore: Identifiable {
    let id: String
    let original: String
    let store: LocalStore
    let summary: BackupSummary
    init(id: String, original: String, store: LocalStore, summary: BackupSummary) {
        self.id = id; self.original = original; self.store = store; self.summary = summary
    }
}

@MainActor final class StorageRepository {
    let root: URL
    let cache: URL
    private let spaceCheck: (URL, Int64) throws -> Void
    private let manifestWrite: (Data, URL) throws -> Void
    private var preparing: Set<String> = []

    init(root: URL, cache: URL,
         spaceCheck: @escaping (URL, Int64) throws -> Void = checkBackupSpace,
         manifestWrite: @escaping (Data, URL) throws -> Void = {
             try $0.write(to: $1, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
         }) throws {
        self.root = root; self.cache = cache; self.spaceCheck = spaceCheck; self.manifestWrite = manifestWrite
        try LocalStore.prepareDirectory(root); try LocalStore.prepareDirectory(cache)
    }

    private var manifestURL: URL { root.appendingPathComponent("active-store.json") }
    func manifest() throws -> ActiveStoreManifest {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { return ActiveStoreManifest() }
        let value = try JSONDecoder().decode(ActiveStoreManifest.self, from: manifestBytes()!)
        guard value.version == 1, validName(value.current), value.previous.map(validName) ?? true,
              value.current != value.previous else { throw BackupError.missingStore }
        return value
    }
    private func manifestBytes() throws -> Data? {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { return nil }
        let values = try manifestURL.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true, (values.fileSize ?? 4097) <= 4096 else { throw BackupError.missingStore }
        return try Data(contentsOf: manifestURL)
    }
    private func token() throws -> String {
        guard let data = try manifestBytes() else { return "legacy" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private func validName(_ name: String) -> Bool { name == "legacy" || UUID(uuidString: name)?.uuidString == name }
    func directory(for name: String) throws -> URL {
        guard validName(name) else { throw BackupError.missingStore }
        return name == "legacy" ? root : root.appendingPathComponent("Generations", isDirectory: true).appendingPathComponent(name, isDirectory: true)
    }
    private func existingStore(_ name: String) throws -> LocalStore {
        let path = try directory(for: name)
        guard FileManager.default.fileExists(atPath: path.appendingPathComponent("inspect.sqlite").path),
              try path.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw BackupError.missingStore }
        return try LocalStore(directory: path, cacheDirectory: cache)
    }
    func open() throws -> LocalStore {
        let value = try manifest()
        if FileManager.default.fileExists(atPath: manifestURL.path) { return try existingStore(value.current) }
        // A lost pointer must not silently open an older database or create an empty one.
        let generations = root.appendingPathComponent("Generations", isDirectory: true)
        if FileManager.default.fileExists(atPath: generations.path),
           !(try FileManager.default.contentsOfDirectory(at: generations, includingPropertiesForKeys: nil)).isEmpty {
            throw BackupError.missingStore
        }
        let store = try LocalStore(directory: root, cacheDirectory: cache)
        if try !store.hasInitialDirectory() { try store.importInitialDirectory(CafeSeed.bundled()) }
        try manifestWrite(JSONEncoder().encode(value), manifestURL)
        return store
    }

    func export(_ store: LocalStore) async throws -> URL {
        try store.requireSaved()
        let bytes = try Self.databaseBytes(at: store.directory)
        try spaceCheck(root, max(1_000_000, bytes * 2))
        try LocalStore.prepareDirectory(cache)
        let url = cache.appendingPathComponent("Inspect-" + UUID().uuidString + ".inspectbackup")
        do { _ = try await store.exportBackup(to: url); return url }
        catch { try? FileManager.default.removeItem(at: url); throw error }
    }

    func prepareRestore(from url: URL, excludingRuns: Set<UUID> = [], recovering: Bool = false) async throws -> PreparedRestore {
        if !recovering { _ = try manifest() }
        let original = try token()
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values.fileSize, size > 0, Int64(size) <= BackupReader.maximumFileBytes else { throw BackupError.invalidArchive }
        try spaceCheck(root, Int64(size) * 2)
        let id = UUID().uuidString, path = try directory(for: id)
        preparing.insert(id)
        do {
            let store = try LocalStore(directory: path, cacheDirectory: cache, initializePreferences: false)
            let summary = try await store.importBackup(from: url, excludingRuns: excludingRuns)
            return PreparedRestore(id: id, original: original, store: store, summary: summary)
        } catch {
            preparing.remove(id); try? FileManager.default.removeItem(at: path); throw error
        }
    }

    func activate(_ prepared: PreparedRestore) async throws -> ActivatedStore {
        guard preparing.contains(prepared.id), try token() == prepared.original else { throw BackupError.staleSelection }
        _ = try await prepared.store.validateBackupGraph(createdAt: prepared.summary.createdAt)
        try Task.checkCancellation()
        // Only this small atomic file changes the active database. No open SQLite file is moved/copied.
        let previous = try? manifest().current
        let preferences = try prepared.store.preferences()
        if previous == nil, let bytes = try manifestBytes() {
            try bytes.write(to: root.appendingPathComponent("retained-manifest-" + UUID().uuidString + ".json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        let value = ActiveStoreManifest(current: prepared.id, previous: previous)
        try manifestWrite(JSONEncoder().encode(value), manifestURL)
        preparing.remove(prepared.id)
        return ActivatedStore(store: prepared.store, preferences: preferences)
    }
    func discard(_ prepared: PreparedRestore) {
        guard (try? manifest().current) != prepared.id else { return }
        preparing.remove(prepared.id)
        if let path = try? directory(for: prepared.id) { try? FileManager.default.removeItem(at: path) }
    }
    func previousAvailable() throws -> Bool {
        guard let previous = try manifest().previous else { return false }
        return FileManager.default.fileExists(atPath: try directory(for: previous).appendingPathComponent("inspect.sqlite").path)
    }
    func undo() async throws -> ActivatedStore {
        let old = try manifest()
        guard let previous = old.previous, try previousAvailable() else { throw BackupError.noPrevious }
        let store = try existingStore(previous)
        _ = try await store.validateBackupGraph(createdAt: .now)
        try Task.checkCancellation()
        let preferences = try store.preferences()
        try manifestWrite(JSONEncoder().encode(ActiveStoreManifest(current: previous, previous: old.current)), manifestURL)
        return ActivatedStore(store: store, preferences: preferences)
    }
    func clearCache() throws {
        if FileManager.default.fileExists(atPath: cache.path) { try FileManager.default.removeItem(at: cache) }
        try LocalStore.prepareDirectory(cache)
    }
    func discardRetainedCopies() throws {
        var value = try manifest()
        let folder = root.appendingPathComponent("Generations", isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) {
            for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
                guard validName(url.lastPathComponent), url.lastPathComponent != value.current,
                      !preparing.contains(url.lastPathComponent), try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { continue }
                try FileManager.default.removeItem(at: url)
            }
        }
        if value.current != "legacy" {
            for name in ["inspect.sqlite", "inspect.sqlite-wal", "inspect.sqlite-shm"] {
                let url = root.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            }
        }
        value.previous = nil
        if FileManager.default.fileExists(atPath: manifestURL.path) { try manifestWrite(JSONEncoder().encode(value), manifestURL) }
    }

    func usage(_ store: LocalStore) async throws -> StorageUsage {
        let root = root, cache = cache, active = store.directory
        return try await Task.detached(priority: .utility) {
            let all = try LocalStore.bytes(in: root), activeBytes = try Self.databaseBytes(at: active)
            return StorageUsage(databaseBytes: activeBytes, cacheBytes: try LocalStore.bytes(in: cache), retainedBytes: max(0, all - activeBytes))
        }.value
    }
    nonisolated static func databaseBytes(at directory: URL) throws -> Int64 {
        var bytes: Int64 = 0
        for name in ["inspect.sqlite", "inspect.sqlite-wal", "inspect.sqlite-shm"] {
            let url = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
                guard values.isSymbolicLink != true else { throw BackupError.missingStore }
                bytes += Int64(values.fileSize ?? 0)
            }
        }
        return bytes
    }
}

nonisolated func checkBackupSpace(_ root: URL, _ additionalBytes: Int64) throws {
    let available = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    guard let available, available >= additionalBytes + 50_000_000 else { throw BackupError.insufficientSpace }
}
