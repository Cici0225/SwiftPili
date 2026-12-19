import Foundation
import SwiftData
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import SwiftPili

@MainActor
struct DownloadsPresentationTests {
    private func video() -> DownloadedVideo {
        DownloadedVideo(aid: 1, bvid: "BV1", cid: 2, title: "Clip", coverURL: "", ownerName: "UP",
                        durationSeconds: 30, qualityCode: 80, qualityLabel: "1080P", codecs: "",
                        folderName: "original", hasSeparateAudio: false, fileSizeBytes: 128,
                        addedAt: Date(timeIntervalSince1970: 123))
    }

    private func memoryContainer() throws -> ModelContainer {
        try ModelContainer(for: DownloadedVideo.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func catalogVideo(_ id: String, addedAt: TimeInterval) -> DownloadedVideo {
        let item = video()
        item.id = id
        item.addedAt = Date(timeIntervalSince1970: addedAt)
        return item
    }

    private func waitForItems(_ ids: [String], in catalog: DownloadCatalog) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while catalog.items.map(\.id) != ids && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(catalog.items.map(\.id) == ids)
    }

    @Test func nativeDownloadsMountReusesControllerUpdatesBindingsAndDetaches() throws {
        let container = try memoryContainer()
        let item = catalogVideo("mounted", addedAt: 1)
        container.mainContext.insert(item)
        try container.mainContext.save()
        var environment = AppServiceEnvironment()
        environment.modelContext = container.mainContext
        let coordinator = AppCoordinator(playbackHookProvider: { nil })
        let state = DownloadsRouteState()
        func input(bottomInset: CGFloat) -> NativeRouteInput {
            NativeRouteInput(destination: .downloads(state), coordinator: coordinator,
                             environment: environment, motion: .current, bottomInset: bottomInset,
                             scrollTick: 0, covers: CoverPresentationStore.shared.presentation)
        }

        let initial = input(bottomInset: 0)
        let mount = initial.makePage()
        defer { mount.detach() }
        mount.apply(initial, initial: true)
        let page = try #require(mount.controller as? DownloadsPageController)
        #expect(!page.retired)
        #expect(page.search.isEmpty)
        #expect(page.selection == nil)
        #expect(page.resolveDownload?(item.id) === item)

        page.updateSearch("Clip")
        page.select(.begin)
        page.resolveDownload = nil
        let updated = input(bottomInset: 34)
        mount.apply(updated)
        #expect(mount.controller === page)
        #expect(page.search == "Clip")
        #expect(page.selection != nil)
        #expect(page.resolveDownload?(item.id) === item)

        // Render in the same main-actor turn as a delete, before observation has refreshed the page.
        container.mainContext.delete(item)
        try container.mainContext.save()
        page.select(.finish)
        page.updateSearch("")
        #expect(page.resolveDownload?("mounted") == nil)
        #expect(page.mode.isHidden)

        mount.detach()
        #expect(page.retired)
        #expect(page.selection == nil)
        #expect(page.resolveDownload == nil)
        mount.apply(updated)
        #expect(page.resolveDownload == nil)
    }

    @Test func catalogReadsSavedItemsSynchronouslyNewestFirst() throws {
        let container = try memoryContainer()
        let context = container.mainContext
        context.insert(catalogVideo("a", addedAt: 10))
        context.insert(catalogVideo("b", addedAt: 30))
        context.insert(catalogVideo("c", addedAt: 20))
        try context.save()

        let catalog = DownloadCatalog.shared(for: context)
        #expect(catalog.items.map(\.id) == ["b", "c", "a"])
        #expect(DownloadCatalog.shared(for: context) === catalog)
    }

    @Test func catalogTracksLocalInsertAndDelete() async throws {
        let container = try memoryContainer()
        let context = container.mainContext
        let catalog = DownloadCatalog.shared(for: context)
        #expect(catalog.items.isEmpty)
        let older = catalogVideo("older", addedAt: 10)
        context.insert(older)
        try context.save()
        try await waitForItems(["older"], in: catalog)
        context.insert(catalogVideo("newer", addedAt: 20))
        try context.save()
        try await waitForItems(["newer", "older"], in: catalog)
        context.delete(older)
        try context.save()
        try await waitForItems(["newer"], in: catalog)
    }

    @Test func catalogNeverExposesDeletedModelsBeforeScheduledRefresh() throws {
        let container = try memoryContainer()
        let context = container.mainContext
        let kept = catalogVideo("kept", addedAt: 1)
        let removed = catalogVideo("removed", addedAt: 2)
        context.insert(kept)
        context.insert(removed)
        try context.save()
        let catalog = DownloadCatalog.shared(for: context)
        try #require(catalog.items.first === removed)
        context.delete(removed)
        try context.save()
        // No actor hop between save and the first read by an updating page.
        #expect(catalog.items.count == 1)
        #expect(catalog.items.first === kept)
    }

    @Test func catalogSurvivesShortLivedContextsAndQueuedSaves() async throws {
        let container = try memoryContainer()
        let catalog = DownloadCatalog.shared(for: container.mainContext)
        for index in 0..<8 {
            try autoreleasepool {
                let transient = try memoryContainer()
                let writer = ModelContext(transient)
                let other = DownloadCatalog.shared(for: writer)
                writer.insert(catalogVideo("temporary-\(index)", addedAt: 1))
                try writer.save()
                #expect(other !== catalog)
                #expect(DownloadCatalog.shared(for: writer) === other)
            }
        }
        let writer = ModelContext(container)
        writer.insert(catalogVideo("survivor", addedAt: 1))
        try writer.save()
        try await waitForItems(["survivor"], in: catalog)
        #expect(catalog.items.first?.modelContext === container.mainContext)
    }

    @Test func catalogPreservesMetadataAndReordersChangedDates() async throws {
        let container = try memoryContainer()
        let context = container.mainContext
        let first = catalogVideo("first", addedAt: 1)
        context.insert(first)
        context.insert(catalogVideo("second", addedAt: 2))
        try context.save()
        let catalog = DownloadCatalog.shared(for: context)
        first.title = "Renamed"
        first.resumePositionSeconds = 12
        try context.save()
        #expect(catalog.items.last === first && catalog.items.last?.title == "Renamed")
        #expect(catalog.items.last?.resumePositionSeconds == 12)
        first.addedAt = Date(timeIntervalSince1970: 3)
        try context.save()
        try await waitForItems(["first", "second"], in: catalog)
    }

    @Test func progressSaveAlsoPublishesPendingLibraryReorder() throws {
        let container = try memoryContainer()
        let context = container.mainContext
        let first = catalogVideo("first", addedAt: 1)
        context.insert(first)
        context.insert(catalogVideo("second", addedAt: 2))
        try context.save()
        let catalog = DownloadCatalog.shared(for: context)
        #expect(catalog.items.map(\.id) == ["second", "first"])
        first.addedAt = Date(timeIntervalSince1970: 3)
        #expect(OfflineProgressStore.record(position: 15, in: context, downloadID: "first"))
        #expect(catalog.items.map(\.id) == ["first", "second"])
        #expect(catalog.items.first?.resumePositionSeconds == 15)
    }

    @Test func catalogTracksInsertAndDeleteFromIndependentContext() async throws {
        let container = try memoryContainer()
        let catalog = DownloadCatalog.shared(for: container.mainContext)
        let writer = ModelContext(container)
        #expect(DownloadCatalog.shared(for: writer) !== catalog)
        let item = catalogVideo("external", addedAt: 10)
        writer.insert(item)
        try writer.save()
        try await waitForItems(["external"], in: catalog)
        writer.delete(item)
        try writer.save()
        try await waitForItems([], in: catalog)
    }

    @Test func catalogIsolatesUnrelatedContainers() async throws {
        let first = try memoryContainer()
        let second = try memoryContainer()
        let a = DownloadCatalog.shared(for: first.mainContext)
        let b = DownloadCatalog.shared(for: second.mainContext)
        #expect(a !== b)
        let item = catalogVideo("first", addedAt: 10)
        first.mainContext.insert(item)
        try first.mainContext.save()
        try await waitForItems(["first"], in: a)
        #expect(b.items.isEmpty)

        let writer = ModelContext(second)
        writer.insert(catalogVideo("second", addedAt: 20))
        try writer.save()
        try await waitForItems(["second"], in: b)
        #expect(a.items.map(\.id) == ["first"])

        first.mainContext.delete(item)
        try first.mainContext.save()
        try await waitForItems([], in: a)
        #expect(b.items.map(\.id) == ["second"])
    }

    @Test func zoomConsumesOnlyLatestRequestAndKeepsReturnSource() throws {
        let session = DownloadsZoomSession()
        let page = DownloadsPageController()
        let file = video().fileSnapshot
        let frame = CGRect(x: 10, y: 20, width: 120, height: 70)
        session.begin(file, frame: frame, page: page)
        let old = try #require(session.source)
        session.begin(file, frame: frame, page: page)
        let latest = try #require(session.source)
        #expect(session.consume(old.id) == nil)
        let (owner, snapshot) = try #require(session.consume(latest.id))
        #expect(owner === page)
        #expect(snapshot == file)
        #expect(session.consume(latest.id) == nil)
        #expect(session.source?.frame == frame)
        session.reset()
        #expect(session.source == nil)
    }

    @Test func zoomRejectsEmptyFrameAndRetiredPage() throws {
        let session = DownloadsZoomSession()
        let page = DownloadsPageController()
        let file = video().fileSnapshot
        session.begin(file, frame: .zero, page: page)
        #expect(session.source == nil)
        let frame = CGRect(x: 0, y: 0, width: 120, height: 70)
        session.begin(file, frame: frame, page: page)
        let source = try #require(session.source)
        page.tearDown()
        #expect(session.consume(source.id) == nil)
        session.begin(file, frame: frame, page: page)
        #expect(session.source == nil)
    }

    @Test func alertsPreserveActionsAndVerbatimFailureText() {
        let missing = DownloadsAlerts.unavailable { _ in Issue.record("Unexpected mutation") }
        #expect(missing.preferredStyle == .alert)
        #expect(missing.actions.map(\.style) == [.default, .destructive, .cancel])
        let message = "HTTP 403: 25%\n%@"
        let failed = DownloadsAlerts.failure(message, retry: {})
        #expect(failed.message == message)
        #expect(failed.actions.map(\.style) == [.default, .default, .cancel])
        let stale = DownloadsAlerts.failure(message, retry: nil)
        #expect(stale.actions.compactMap(\.title) == [String(localized: "Copy"), String(localized: "OK")])
        let locked = DownloadsAlerts.confirmation(title: "Locked", action: "Stop", cancel: "Keep") {}
        #expect(locked.preferredStyle == .actionSheet)
        #expect(locked.actions.map(\.style) == [.destructive, .cancel])
        #expect(locked.actions.last?.title == "Keep")
    }

    @Test func staleConfirmationDoesNotCancelAnotherJobOrTouchReplacedFiles() async {
        let item = video()
        let mutation = DownloadsMutation(file: item.fileSnapshot, redownload: false, jobID: UUID())
        var cancellations = 0
        let changedJob = await mutation.settle(resolve: { item }, lockedJob: { UUID() }) { cancellations += 1 }
        #expect(changedJob == nil)
        item.verifiedByteLength = 256
        let changedFile = await mutation.settle(resolve: { item }, lockedJob: { mutation.jobID }) { cancellations += 1 }
        #expect(changedFile == nil)
        #expect(cancellations == 0)
    }

    @Test func cancellationResolvesLatestItemAndRequiresAnUnlockedSource() async {
        let original = video(), latest = video()
        let mutation = DownloadsMutation(file: original.fileSnapshot, redownload: true, jobID: UUID())
        var current = original
        var lock: UUID? = mutation.jobID
        let resolved = await mutation.settle(resolve: { current }, lockedJob: { lock }) {
            current = latest
            lock = nil
        }
        #expect(resolved === latest)
        lock = mutation.jobID
        let relocked = await mutation.settle(resolve: { current }, lockedJob: { lock }) { lock = UUID() }
        #expect(relocked == nil)
        lock = mutation.jobID
        let replaced = await mutation.settle(resolve: { current }, lockedJob: { lock }) {
            lock = nil
            current.addedAt = Date(timeIntervalSince1970: 456)
        }
        #expect(replaced == nil)
    }

    @Test func fileSaveRequiresSameAccountSessionAndExactUnsavedArtifact() {
        let identity = DownloadsIdentity(revision: 1, session: UUID())
        let file = URL(fileURLWithPath: "/tmp/export.mp4")
        let artifact = ExportArtifact(id: UUID(), title: "Clip", filename: "export.mp4", fileURL: file, fileSizeBytes: 120)
        let replacement = ExportArtifact(id: artifact.id, title: "Clip", filename: "export.mp4",
                                         fileURL: file, fileSizeBytes: 240)
        let save = DownloadsFileSave(artifact: artifact, identity: identity)
        #expect(save.isCurrent(for: identity, artifacts: [artifact], savingID: nil))
        #expect(!save.isCurrent(for: identity, artifacts: [replacement], savingID: nil))
        #expect(!save.isCurrent(for: identity, artifacts: [], savingID: nil))
        #expect(!save.isCurrent(for: identity, artifacts: [artifact], savingID: artifact.id))
        let switched = DownloadsIdentity(revision: 2, session: identity.session)
        let renewed = DownloadsIdentity(revision: identity.revision, session: UUID())
        #expect(!save.isCurrent(for: switched, artifacts: [artifact], savingID: nil))
        #expect(!save.isCurrent(for: renewed, artifacts: [artifact], savingID: nil))
    }

    @Test func retiringPageDuringCancellationInvalidatesLookupAndPicker() async {
        let page = DownloadsPageController()
        let item = video()
        page.resolveDownload = { $0 == item.id ? item : nil }
        let mutation = DownloadsMutation(file: item.fileSnapshot, redownload: true, jobID: UUID())
        var lock: UUID? = mutation.jobID
        let file = URL(fileURLWithPath: "/tmp/test.mp4")
        var results: [URL?] = []
        let picker = DownloadExportFilePicker(fileURL: file) { results.append($0) }.makeCoordinator()
        page.filePicker = picker
        let result = await mutation.settle(resolve: { page.currentItem(mutation.file) }, lockedJob: { lock }) {
            lock = nil
            page.tearDown()
        }
        #expect(result == nil)
        #expect(!page.acceptsActions)
        #expect(page.filePicker == nil)
        #expect(page.resolveDownload == nil)
        picker.documentPicker(UIDocumentPickerViewController(forOpeningContentTypes: [.movie]), didPickDocumentsAt: [file])
        #expect(results == [nil])
    }
}
