import Foundation
import os
import SQLite3
import SwiftData

enum StorageSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [WatchHistoryItem.self, SearchHistoryItem.self, DownloadedVideo.self]
    }

    @Model
    final class WatchHistoryItem {
        var aid: Int
        var bvid: String
        var title: String
        var coverURL: String
        var ownerName: String
        var ownerMid: Int
        var duration: Int
        var progress: Int
        var watchedAt: Date

        init(
            aid: Int,
            bvid: String,
            title: String,
            coverURL: String,
            ownerName: String,
            ownerMid: Int,
            duration: Int,
            progress: Int = 0,
            watchedAt: Date = .now
        ) {
            self.aid = aid
            self.bvid = bvid
            self.title = title
            self.coverURL = coverURL
            self.ownerName = ownerName
            self.ownerMid = ownerMid
            self.duration = duration
            self.progress = progress
            self.watchedAt = watchedAt
        }
    }
}

enum StorageSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [SearchHistoryItem.self, DownloadedVideo.self]
    }
}

enum StorageMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [StorageSchemaV1.self, StorageSchemaV2.self]
    }

    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: StorageSchemaV1.self, toVersion: StorageSchemaV2.self)]
    }
}

enum AppStorageContainer {
    static func makeModelContainer(at storeURL: URL = defaultStoreURL) throws -> ModelContainer {
        let v2Schema = Schema(versionedSchema: StorageSchemaV2.self)
        let configuration = ModelConfiguration(schema: v2Schema, url: storeURL)
        do {
            return try ModelContainer(for: v2Schema, migrationPlan: StorageMigrationPlan.self,
                                      configurations: [configuration])
        } catch {
            // Older releases added optional download metadata without changing the version.
            // Allow inferred migration directly to the current schema. Opening a V2 store
            // with V1 here could migrate it backwards after a transient open failure.
            return try ModelContainer(for: v2Schema, configurations: [configuration])
        }
    }

    static func makeRecoveringModelContainer(allowsStoreReset: Bool = true) throws -> ModelContainer {
        let storeURL = defaultStoreURL
        return try recoverPersistentStore(at: storeURL, allowsStoreReset: allowsStoreReset) {
            try makeModelContainer(at: storeURL)
        }
    }

    static func isInMemory(_ container: ModelContainer) -> Bool {
        container.configurations.contains(where: \.isStoredInMemoryOnly)
    }

    static func recoverPersistentStore(at storeURL: URL, allowsStoreReset: Bool,
                                       open: () throws -> ModelContainer) throws -> ModelContainer {
        do {
            return try open()
        } catch {
            logger.error("Failed to open the model container: \(String(describing: error), privacy: .public)")
        }
        if allowsStoreReset, hasCorruptStore(at: storeURL) {
            do {
                if let backup = try moveStoreAside(at: storeURL) {
                    logger.error("Moved the unusable store to \(backup.path, privacy: .public)")
                    return try open()
                }
            } catch {
                logger.error("Failed to recreate the model container: \(String(describing: error), privacy: .public)")
            }
        }
        logger.error("Falling back to an in-memory model container; changes will not persist")
        return try makeInMemoryModelContainer()
    }

    // SwiftData can wrap permission, disk-full, lock and migration errors in the
    // same error as a malformed store. Require evidence of corruption before a reset.
    private static func hasCorruptStore(at url: URL) -> Bool {
        var database: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(database) }
        guard result == SQLITE_OK, let database else { return false }
        let code = sqlite3_exec(database, "SELECT name FROM sqlite_schema LIMIT 1", nil, nil, nil)
        return code == SQLITE_NOTADB || code == SQLITE_CORRUPT
    }

    static func makeInMemoryModelContainer() throws -> ModelContainer {
        let schema = Schema(versionedSchema: StorageSchemaV2.self)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, migrationPlan: StorageMigrationPlan.self,
                                  configurations: [configuration])
    }

    /// The store location SwiftData picks for the default configuration used by `makeModelContainer()`.
    static var defaultStoreURL: URL {
        ModelConfiguration(schema: Schema(versionedSchema: StorageSchemaV2.self)).url
    }

    /// Moves the store file and its `-wal` / `-shm` siblings into a timestamped directory next to
    /// the store. Nothing is deleted. Returns the backup directory, or nil when no store file exists.
    @discardableResult
    static func moveStoreAside(at storeURL: URL, now: Date = .now,
                               fileManager: FileManager = .default) throws -> URL? {
        let sources = ["", "-wal", "-shm"]
            .map { URL(fileURLWithPath: storeURL.path + $0) }
            .filter { fileManager.fileExists(atPath: $0.path) }
        guard !sources.isEmpty else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let baseName = "\(storeURL.lastPathComponent).corrupt-\(formatter.string(from: now))"
        let parent = storeURL.deletingLastPathComponent()
        var backup = parent.appendingPathComponent(baseName, isDirectory: true)
        var attempt = 1
        while fileManager.fileExists(atPath: backup.path) {
            attempt += 1
            backup = parent.appendingPathComponent("\(baseName)-\(attempt)", isDirectory: true)
        }
        try fileManager.createDirectory(at: backup, withIntermediateDirectories: false)
        var moved: [URL] = []
        do {
            for source in sources {
                try fileManager.moveItem(at: source, to: backup.appendingPathComponent(source.lastPathComponent))
                moved.append(source)
            }
        } catch {
            for source in moved.reversed() {
                try? fileManager.moveItem(at: backup.appendingPathComponent(source.lastPathComponent), to: source)
            }
            throw error
        }
        return backup
    }

    private static let logger = Logger(subsystem: "com.swiftpili.app", category: "Storage")
}

@Model
final class SearchHistoryItem {
    var keyword: String
    var searchedAt: Date

    init(keyword: String, searchedAt: Date = .now) {
        self.keyword = keyword
        self.searchedAt = searchedAt
    }
}
