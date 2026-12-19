import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Settings backup UIKit pages")
struct SettingsBackupPageTests {
    @Test func corruptedCachePreferenceFallsBackAtLaunch() {
        #expect(CacheManager.normalizedSizeLimitMB(nil) == 500)
        #expect(CacheManager.normalizedSizeLimitMB(-1) == 500)
        #expect(CacheManager.normalizedSizeLimitMB(Int.max) == 500)
        #expect(CacheManager.normalizedSizeLimitMB(0) == 0)
        #expect(CacheManager.normalizedSizeLimitMB(1024) == 1024)
    }

    private enum Failure: LocalizedError {
        case denied
        var errorDescription: String? { "Fixture access denied" }
    }

    @Test("Only file actions are selectable; categories, privacy note and status stay visible")
    func mainList() throws {
        let page = SettingsBackupPageController(style: .insetGrouped)
        page.loadViewIfNeeded()
        let table = try #require(page.tableView)
        #expect(table.numberOfSections == 2)
        #expect(table.numberOfRows(inSection: 0) == 2)
        #expect(table.numberOfRows(inSection: 1) == 6)
        #expect(page.tableView(table, titleForFooterInSection: 0) == String(localized:
            "Credentials, login cookies, and private account IDs are never included in backups."))
        for row in 0..<2 {
            let path = IndexPath(row: row, section: 0)
            let cell = page.tableView(table, cellForRowAt: path)
            let config = try #require(cell.contentConfiguration as? UIListContentConfiguration)
            #expect(config.secondaryText != nil && config.image != nil)
            #expect(cell.accessibilityTraits.contains(.button))
            #expect(page.tableView(table, willSelectRowAt: path) == path)
        }
        for row in 0..<6 {
            let path = IndexPath(row: row, section: 1)
            #expect(page.tableView(table, willSelectRowAt: path) == nil)
            page.tableView(table, didSelectRowAt: path)
        }
        for error in [true, false] {
            page.status = .init(text: "Result", isError: error)
            #expect(table.numberOfSections == 3)
            let path = IndexPath(row: 0, section: 2)
            let cell = page.tableView(table, cellForRowAt: path)
            let config = try #require(cell.contentConfiguration as? UIListContentConfiguration)
            #expect(config.text == "Result")
            #expect(config.imageProperties.tintColor == (error ? UIColor.systemRed : UIColor.systemGreen))
            #expect(page.tableView(table, willSelectRowAt: path) == nil)
        }
        page.status = nil
        #expect(table.numberOfSections == 2)
    }

    @Test("The current Files picker alone can finish; cancelling or changing accounts invalidates old callbacks")
    func pickerLifecycle() throws {
        let page = SettingsBackupPageController(style: .insetGrouped)
        let first = try #require(page.makePicker(for: .importFile))
        #expect(page.makePicker(for: .export) == nil)
        page.documentPickerWasCancelled(first)
        #expect(first.delegate == nil)
        let second = try #require(page.makePicker(for: .importFile))
        page.documentPickerWasCancelled(first)
        page.documentPicker(first, didPickDocumentsAt: [temporaryURL()])
        #expect(second.delegate === page)
        page.updateAccount(AccountManager.shared.identityRevision &+ 1)
        #expect(second.delegate == nil)
        page.documentPicker(second, didPickDocumentsAt: [temporaryURL()])
        #expect(page.status == nil)
        let third = try #require(page.makePicker(for: .importFile))
        page.tearDown()
        #expect(third.delegate == nil)
        #expect(page.makePicker(for: .importFile) == nil)
    }

    @Test("Each export has an isolated temporary JSON source removed after use")
    func exportFile() throws {
        let data = Data("{}".utf8)
        let url: URL
        do {
            let first = try SettingsBackupExportFile(data: data)
            let second = try SettingsBackupExportFile(data: data)
            url = first.url
            #expect(url != second.url)
            #expect(url.pathExtension == "json")
            #expect(url.lastPathComponent.hasPrefix("SwiftPili-Settings-"))
            let contents = try withExtendedLifetime(first) { try Data(contentsOf: url) }
            #expect(contents == data)
        }
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }

    @Test("Export preparation and system save failures cannot be reported as a successful backup")
    func exportResults() {
        let failure = SettingsBackupPageState(export: { throw Failure.denied })
        #expect(failure.prepareExport() == nil)
        #expect(failure.status == .init(text: Failure.denied.localizedDescription, isError: true))
        let data = Data("fixture".utf8)
        let state = SettingsBackupPageState(export: { data })
        state.finishExport(.failure(Failure.denied))
        #expect(state.status?.isError == true)
        #expect(state.prepareExport() == data)
        #expect(state.status == nil)
        state.finishExport(.success(temporaryURL()))
        #expect(state.status == .init(text: String(localized: "Backup exported successfully."), isError: false))
    }

    @Test("Preview shows only allowed counts; the selected mode applies the previewed snapshot once",
          arguments: AppConfigurationImportMode.allCases)
    func confirm(mode: AppConfigurationImportMode) async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try writeBackup(to: url, version: mode == .overwriteAll ? "1.2" : nil)
        var calls: [AppConfigurationImportMode] = []
        let state = SettingsBackupPageState(restore: { document, selection in
            calls.append(selection)
            #expect(document.preferences["wifi_quality"] == .int(80))
            return AppConfigurationImportResult(
                mode: selection, restoredPreferencesCount: 2, mergedDanmakuRulesCount: 1,
                localFilterSummary: .init(addedUPs: 1, addedVideos: 2, addedTitleKeywords: 0, addedCommentKeywords: 1),
                mergedCommentAIFilter: true
            )
        })
        await state.receiveImport(.success(url))
        let pending = try #require(state.pending)
        #expect(pending.preview.preferenceCount == 2)
        #expect(pending.preview.danmakuRuleCount == 2)
        #expect(pending.preview.localFilterRuleCount == 0)
        let page = SettingsBackupPagePreviewController(preview: pending.preview) {
            state.resolve(id: pending.id, mode: $0)
        }
        page.loadViewIfNeeded()
        let table = try #require(page.tableView)
        #expect(table.numberOfRows(inSection: 0) == (mode == .overwriteAll ? 5 : 4))
        #expect(table.numberOfRows(inSection: 1) == 2)
        let summary = IndexPath(row: 0, section: 0)
        #expect(page.tableView(table, willSelectRowAt: summary) == nil)
        page.tableView(table, didSelectRowAt: summary)
        #expect(calls.isEmpty && state.status == nil)

        try writeBackup(to: url, quality: 112)
        let selection = IndexPath(row: mode == .overwriteAll ? 0 : 1, section: 1)
        page.tableView(table, didSelectRowAt: selection)
        page.tableView(table, didSelectRowAt: selection)
        state.resolve(id: pending.id, mode: .overwriteAll)
        #expect(calls == [mode])
        #expect(state.pending == nil)
        let expected = mode == .overwriteAll
            ? String(format: String(localized: "Restored %lld settings from backup."), 2)
            : String(format: String(localized: "Merged %lld new filter rules."), 5)
        #expect(state.status == .init(text: expected, isError: false))
    }

    @Test("Cancel, swipe dismissal and superseded previews cannot authorize any later restore")
    func cancellation() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try writeBackup(to: url)
        var restores = 0
        let state = SettingsBackupPageState(restore: { _, _ in restores += 1; throw Failure.denied })
        await state.receiveImport(.success(url))
        let first = try #require(state.pending)
        let page = SettingsBackupPagePreviewController(preview: first.preview) { state.resolve(id: first.id, mode: $0) }
        page.loadViewIfNeeded()
        let cancel = try #require(page.navigationItem.leftBarButtonItem?.primaryAction)
        UIButton().sendAction(cancel)
        #expect(state.pending == nil)
        await state.receiveImport(.success(url))
        let second = try #require(state.pending)
        page.tableView(page.tableView, didSelectRowAt: .init(row: 0, section: 1))
        state.resolve(id: first.id, mode: .overwriteAll)
        state.resolve(id: first.id, mode: nil)
        #expect(state.pending?.id == second.id)
        state.resolve(id: second.id, mode: nil)
        state.resolve(id: second.id, mode: .mergeRulesOnly)
        #expect(restores == 0 && state.status == nil)
        await state.receiveImport(.success(url))
        let third = try #require(state.pending)
        state.resolve(id: third.id, mode: .mergeRulesOnly)
        #expect(restores == 1 && state.pending == nil)
        #expect(state.status == .init(text: Failure.denied.localizedDescription, isError: true))
    }

    @Test("Picker, read, malformed JSON, forbidden-only and future schema failures leave nothing to confirm")
    func importErrors() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let state = SettingsBackupPageState(restore: { _, _ in Issue.record("Unexpected write"); throw Failure.denied })
        await state.receiveImport(.failure(Failure.denied))
        #expect(state.status == .init(text: Failure.denied.localizedDescription, isError: true))
        await state.receiveImport(.success(url))
        #expect(state.status?.isError == true && state.pending == nil)
        try writeBackup(to: url)
        await state.receiveImport(.success(url))
        let old = try #require(state.pending)
        #expect(state.status == nil)
        try Data("bad json".utf8).write(to: url)
        await state.receiveImport(.success(url))
        #expect(state.status?.isError == true && state.pending == nil)
        state.resolve(id: old.id, mode: .overwriteAll)
        try writeBackup(to: url, quality: nil)
        await state.receiveImport(.success(url))
        #expect(state.pending == nil)
        #expect(state.status?.text == AppConfigurationBackupError.emptyBackup.localizedDescription)
        let future = AppConfigurationBackupDocument.currentSchemaVersion + 1
        try writeBackup(to: url, schema: future)
        await state.receiveImport(.success(url))
        #expect(state.pending == nil)
        #expect(state.status?.text == AppConfigurationBackupError.unsupportedSchemaVersion(future).localizedDescription)
    }

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString).json")
    }

    private func writeBackup(to url: URL, quality: Int? = 80, version: String? = nil,
                             schema: Int = AppConfigurationBackupDocument.currentSchemaVersion) throws {
        var preferences: [String: BackupPreferenceValue] = ["accounts.v1": .string("excluded")]
        if let quality {
            preferences["wifi_quality"] = .int(quality)
            preferences[DanmakuRenderPreferences.blockKeywordsKey] = .stringArray(["one", "two"])
        }
        let document = AppConfigurationBackupDocument(schemaVersion: schema, exportedAt: .now, appVersion: version,
                                                      preferences: preferences, localContentFilter: nil)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(document).write(to: url)
    }
}
