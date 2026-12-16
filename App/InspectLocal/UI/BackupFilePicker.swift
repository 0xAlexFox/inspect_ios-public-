import SwiftUI
import UniformTypeIdentifiers
import UIKit

extension UTType {
    static let inspectBackup = UTType(exportedAs: "com.alex.inspectlocal.backup", conformingTo: .data)
}

struct BackupFilePicker: UIViewControllerRepresentable {
    var exporting: URL?
    let picked: (URL) -> Void
    let cancelled: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(picked: picked, cancelled: cancelled) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller: UIDocumentPickerViewController
        if let exporting { controller = UIDocumentPickerViewController(forExporting: [exporting], asCopy: true) }
        else { controller = UIDocumentPickerViewController(forOpeningContentTypes: [.inspectBackup], asCopy: false) }
        controller.allowsMultipleSelection = false; controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let picked: (URL) -> Void
        let cancelled: () -> Void
        init(picked: @escaping (URL) -> Void, cancelled: @escaping () -> Void) { self.picked = picked; self.cancelled = cancelled }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first { picked(first) } else { cancelled() }
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { cancelled() }
    }
}

enum BackupFiles {
    // The picker grants access; coordinate the provider read, then work only with our private copy.
    nonisolated static func copyPicked(_ source: URL, to destination: URL) throws {
        try LocalStore.prepareDirectory(destination.deletingLastPathComponent())
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            do {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let size = values.fileSize, size > 0, Int64(size) <= BackupReader.maximumFileBytes else { throw BackupError.invalidArchive }
                try FileManager.default.copyItem(at: url, to: destination)
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: destination.path)
            } catch { copyError = error }
        }
        if let error = coordinationError ?? (copyError as NSError?) { throw error }
    }
}
