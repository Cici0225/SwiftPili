import Foundation

@MainActor
final class SettingsBackupPageState {
    struct Status: Equatable {
        let text: String
        let isError: Bool
    }

    struct Pending: Identifiable {
        let id = UUID()
        let preview: AppConfigurationBackupPreview
        fileprivate let document: AppConfigurationBackupDocument
    }

    private(set) var pending: Pending?
    private(set) var status: Status?
    private let export: @MainActor () throws -> Data
    private let restore: @MainActor (AppConfigurationBackupDocument, AppConfigurationImportMode) throws -> AppConfigurationImportResult

    init(export: @escaping @MainActor () throws -> Data = { try AppConfigurationBackupStore.exportJSONData() },
         restore: @escaping @MainActor (AppConfigurationBackupDocument, AppConfigurationImportMode) throws -> AppConfigurationImportResult = {
             try AppConfigurationBackupStore.importBackup($0, mode: $1)
         }) {
        self.export = export
        self.restore = restore
    }

    func prepareExport() -> Data? {
        do {
            let data = try export()
            status = nil
            return data
        } catch {
            report(error)
            return nil
        }
    }

    func finishExport(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            status = Status(text: String(localized: "Backup exported successfully."), isError: false)
        case .failure(let error):
            report(error)
        }
    }

    func receiveImport(_ result: Result<URL, Error>) async {
        let session = AuthManager.shared.sessionGeneration
        pending = nil
        do {
            let document = try await Self.read(result.get())
            guard !Task.isCancelled, session == AuthManager.shared.sessionGeneration else { return }
            pending = Pending(preview: AppConfigurationBackupStore.preview(for: document), document: document)
            status = nil
        } catch {
            guard !Task.isCancelled, session == AuthManager.shared.sessionGeneration else { return }
            report(error)
        }
    }

    @concurrent
    private static func read(_ url: URL) async throws -> AppConfigurationBackupDocument {
        try Task.checkCancellation()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        try Task.checkCancellation()
        return try AppConfigurationBackupStore.decodeBackup(from: data)
    }

    func resolve(id: UUID, mode: AppConfigurationImportMode?) {
        // A dismissed or superseded sheet must never authorize a different backup.
        guard let request = pending, request.id == id else { return }
        pending = nil
        guard let mode else { return }
        do {
            let result = try restore(request.document, mode)
            let message: String
            switch result.mode {
            case .overwriteAll:
                message = String(format: String(localized: "Restored %lld settings from backup."),
                                 result.restoredPreferencesCount)
            case .mergeRulesOnly:
                let count = result.mergedDanmakuRulesCount + (result.localFilterSummary?.totalAdded ?? 0)
                message = String(format: String(localized: "Merged %lld new filter rules."), count)
            }
            status = Status(text: message, isError: false)
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        status = Status(text: error.localizedDescription, isError: true)
    }
}

// Keep the source alive until Files has finished copying it, even for simultaneous windows.
final class SettingsBackupExportFile {
    let url: URL

    init(data: Data) throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        url = directory.appendingPathComponent("SwiftPili-Settings-\(formatter.string(from: .now)).json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}
