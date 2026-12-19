import SwiftData
import SwiftUI
import UIKit

struct BatchDownloadEpisodeItem: Identifiable, Hashable, Sendable {
    let aid: Int
    let bvid: String
    let cid: Int
    let epId: Int?
    let indexLabel: String
    let title: String
    let downloadTitle: String
    let durationSeconds: Int
    let coverURL: String
    let ownerName: String
    let ownerMid: Int?
    let ownerAvatarURL: String?
    let isBangumi: Bool?
    let seasonId: Int?
    let seasonTitle: String?
    let partIndex: Int?
    let partTitle: String?

    var downloadID: String { "\(bvid)_\(cid)" }
    var id: String { downloadID }

    init(
        aid: Int,
        bvid: String,
        cid: Int,
        epId: Int? = nil,
        indexLabel: String,
        title: String,
        downloadTitle: String? = nil,
        durationSeconds: Int,
        coverURL: String,
        ownerName: String,
        ownerMid: Int? = nil,
        ownerAvatarURL: String? = nil,
        isBangumi: Bool? = nil,
        seasonId: Int? = nil,
        seasonTitle: String? = nil,
        partIndex: Int? = nil,
        partTitle: String? = nil
    ) {
        self.aid = aid
        self.bvid = bvid
        self.cid = cid
        self.epId = epId
        self.indexLabel = indexLabel
        self.title = title
        self.downloadTitle = downloadTitle ?? title
        self.durationSeconds = durationSeconds
        self.coverURL = coverURL
        self.ownerName = ownerName
        self.ownerMid = ownerMid
        self.ownerAvatarURL = ownerAvatarURL
        self.isBangumi = isBangumi
        self.seasonId = seasonId
        self.seasonTitle = seasonTitle
        self.partIndex = partIndex
        self.partTitle = partTitle
    }
}

enum BatchDownloadItemStatus: Equatable, Sendable {
    case uncached
    case downloading(fraction: Double?)
    case cached

    var isSelectable: Bool {
        self == .uncached
    }
}

struct BatchDownloadSelectionState: Equatable, Sendable {
    let items: [BatchDownloadEpisodeItem]
    private(set) var statuses: [String: BatchDownloadItemStatus]
    private(set) var selectedIDs: Set<String>

    init(
        items: [BatchDownloadEpisodeItem],
        statuses: [String: BatchDownloadItemStatus] = [:],
        initialSelection: Set<String> = []
    ) {
        self.items = items
        self.statuses = statuses
        let validSelectableIDs = Set(
            items.compactMap { item -> String? in
                let status = statuses[item.id] ?? .uncached
                return status.isSelectable ? item.id : nil
            }
        )
        self.selectedIDs = initialSelection.intersection(validSelectableIDs)
    }

    func status(for id: String) -> BatchDownloadItemStatus {
        statuses[id] ?? .uncached
    }

    var selectableItems: [BatchDownloadEpisodeItem] {
        items.filter { status(for: $0.id).isSelectable }
    }

    var selectedItems: [BatchDownloadEpisodeItem] {
        items.filter { selectedIDs.contains($0.id) && status(for: $0.id).isSelectable }
    }

    var selectedCount: Int {
        selectedItems.count
    }

    var cachedCount: Int {
        items.reduce(into: 0) { count, item in
            if status(for: item.id) == .cached { count += 1 }
        }
    }

    var downloadingCount: Int {
        items.reduce(into: 0) { count, item in
            if case .downloading = status(for: item.id) { count += 1 }
        }
    }

    var hasSelectableUncachedItems: Bool {
        !selectableItems.isEmpty
    }

    var allUncachedSelected: Bool {
        let selectable = selectableItems
        guard !selectable.isEmpty else { return false }
        return selectable.allSatisfy { selectedIDs.contains($0.id) }
    }

    mutating func toggle(_ id: String) {
        guard status(for: id).isSelectable,
              items.contains(where: { $0.id == id }) else {
            return
        }
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    mutating func selectAllUncached() {
        selectedIDs = Set(selectableItems.map(\.id))
    }

    mutating func deselectAll() {
        selectedIDs.removeAll()
    }

    mutating func reconcileStatuses(_ nextStatuses: [String: BatchDownloadItemStatus]) {
        statuses = nextStatuses
        selectedIDs.formIntersection(selectableItems.map(\.id))
    }

    static func defaultQualityCode(
        from qualities: [DownloadQualityOption],
        preferredWiFiQuality: Int = PlayerPlaybackPreferences.wifiQuality
    ) -> Int {
        guard !qualities.isEmpty else { return preferredWiFiQuality }
        if qualities.contains(where: { $0.code == preferredWiFiQuality }) {
            return preferredWiFiQuality
        }
        if let bestUnderPreferred = qualities
            .filter({ $0.code <= preferredWiFiQuality })
            .max(by: { $0.code < $1.code }) {
            return bestUnderPreferred.code
        }
        return qualities[0].code
    }

    @MainActor
    static func fallbackQualities() -> [DownloadQualityOption] {
        [116, 80, 64, 32].map { code in
            DownloadQualityOption(
                code: code,
                label: PlayerViewModel.qualityLabel(for: code),
                estimatedBytes: nil
            )
        }
    }

    static func items(from info: VideoInfo) -> [BatchDownloadEpisodeItem] {
        guard let pages = info.pages, !pages.isEmpty else { return [] }
        return pages.map { page in
            let indexLabel = "P\(page.page)"
            let partTitle = page.part.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle = partTitle.isEmpty ? indexLabel : partTitle
            let downloadTitle = partTitle.isEmpty
                ? "\(info.title) (\(indexLabel))"
                : "\(info.title) - \(indexLabel) \(partTitle)"
            return BatchDownloadEpisodeItem(
                aid: info.aid,
                bvid: info.bvid,
                cid: page.cid,
                epId: nil,
                indexLabel: indexLabel,
                title: displayTitle,
                downloadTitle: downloadTitle,
                durationSeconds: page.duration > 0 ? page.duration : info.duration,
                coverURL: info.pic,
                ownerName: info.owner.name,
                ownerMid: info.owner.mid > 0 ? info.owner.mid : nil,
                ownerAvatarURL: info.owner.face.isEmpty ? nil : info.owner.face,
                isBangumi: false,
                partIndex: page.page,
                partTitle: partTitle.isEmpty ? nil : partTitle
            )
        }
    }

    static func items(from season: PGCSeasonInfo) -> [BatchDownloadEpisodeItem] {
        let episodes = season.allEpisodes
        guard !episodes.isEmpty else { return [] }
        let seasonTitle = season.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedSeasonTitle = seasonTitle.isEmpty ? String(localized: "Anime") : seasonTitle
        var seenIDs = Set<String>()
        return episodes.compactMap { episode in
            guard let aid = episode.aid, aid > 0,
                  let cid = episode.cid, cid > 0 else { return nil }
            let rawBvid = episode.bvid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let bvid = rawBvid.isEmpty ? "ep\(episode.id)" : rawBvid
            let downloadID = "\(bvid)_\(cid)"
            guard seenIDs.insert(downloadID).inserted else { return nil }
            let longTitle = episode.longTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rowTitle = longTitle.isEmpty ? episode.indexLabel : longTitle
            let cover = (episode.cover?.isEmpty == false ? episode.cover : season.cover) ?? ""
            return BatchDownloadEpisodeItem(
                aid: aid,
                bvid: bvid,
                cid: cid,
                epId: episode.id,
                indexLabel: episode.indexLabel,
                title: rowTitle,
                downloadTitle: "\(resolvedSeasonTitle) - \(episode.displayTitle)",
                durationSeconds: 0,
                coverURL: cover,
                ownerName: resolvedSeasonTitle,
                isBangumi: true,
                seasonId: season.seasonId,
                seasonTitle: resolvedSeasonTitle
            )
        }
    }
}

struct BatchDownloadPresentation: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let items: [BatchDownloadEpisodeItem]
    let qualities: [DownloadQualityOption]
    let initialSelectedID: String?

    init(
        title: String,
        items: [BatchDownloadEpisodeItem],
        qualities: [DownloadQualityOption],
        initialSelectedID: String? = nil
    ) {
        self.title = title
        self.items = items
        self.qualities = qualities
        self.initialSelectedID = initialSelectedID
    }
}

@MainActor
struct BatchDownloadFeed: DynamicProperty {
    @Environment(\.modelContext) private var modelContext

    @MainActor
    func inputs(for items: [BatchDownloadEpisodeItem]) -> BatchDownloadSession.Inputs {
        let ids = Set(items.map(\.id))
        let downloadedVideos = DownloadCatalog.shared(for: modelContext).items
        return .init(snapshots: downloadedVideos.compactMap { ids.contains($0.id) ? $0.fileSnapshot : nil },
                     active: DownloadManager.shared.active.map { ($0.id, $0.fraction) },
                     identity: AccountManager.shared.identityRevision)
    }
}

@MainActor
final class BatchDownloadSession {
    struct Inputs {
        let snapshots: [DownloadFileSnapshot]
        let active: [(String, Double?)]
        let identity: UInt64
    }

    let page = BatchEpisodeDownloadController()
    lazy var navigation: UINavigationController = {
        let controller = UINavigationController(rootViewController: page)
        controller.modalPresentationStyle = .pageSheet
        controller.sheetPresentationController?.prefersEdgeAttachedInCompactHeight = true
        return controller
    }()
    private let identity = AccountManager.shared.identityRevision
    private let generation = AuthManager.shared.sessionGeneration
    private var onEnqueued: ((Int) -> Void)?
    private var dismiss: () -> Void = {}
    private(set) var finished = false

    func update(_ presentation: BatchDownloadPresentation, inputs: Inputs,
                isCurrent: @escaping () -> Bool = { true },
                onEnqueued: ((Int) -> Void)?, onCancel: @escaping () -> Void) {
        guard !finished else { return }
        self.onEnqueued = onEnqueued
        dismiss = onCancel
        navigation.view.tintColor = AccentStore.shared.contentTint.map { UIColor($0) }
        page.update(title: presentation.title, items: presentation.items, qualities: presentation.qualities,
                    initialSelectedID: presentation.initialSelectedID, snapshots: inputs.snapshots,
                    active: inputs.active, identityRevision: inputs.identity,
                    onConfirm: { [weak self] items, quality in
                        guard let self, !self.finished else { return }
                        defer { self.tearDown() }
                        guard isCurrent(), self.identity == AccountManager.shared.identityRevision,
                              self.generation == AuthManager.shared.sessionGeneration else {
                            self.dismiss()
                            return
                        }
                        self.enqueueSelected(items, quality: quality)
                    }, onCancel: { [weak self] in
                        self?.dismiss()
                        self?.tearDown()
                    })
    }

    func tearDown() {
        guard !finished else { return }
        finished = true
        page.tearDown()
        dismiss = {}
        onEnqueued = nil
    }

    private func enqueueSelected(_ toEnqueue: [BatchDownloadEpisodeItem], quality: Int) {
        let session = AuthManager.shared.sessionGeneration
        let manager = DownloadManager.shared
        guard manager.requireStorage() else { dismiss(); return }
        let accepted = toEnqueue.filter { item in
            guard !manager.isActive(bvid: item.bvid, cid: item.cid) else { return false }
            guard let existing = manager.existing(bvid: item.bvid, cid: item.cid) else { return true }
            return !existing.filesExist && manager.delete(existing)
        }
        guard !accepted.isEmpty else { dismiss(); return }
        Task { @MainActor [identity] in
            for item in accepted {
                guard identity == AccountManager.shared.identityRevision,
                      session == AuthManager.shared.sessionGeneration else { return }
                await manager.startDownload(
                    aid: item.aid,
                    cid: item.cid,
                    bvid: item.bvid,
                    title: item.downloadTitle,
                    coverURL: item.coverURL,
                    ownerName: item.ownerName,
                    durationSeconds: item.durationSeconds,
                    quality: quality,
                    epId: item.epId,
                    ownerMid: item.ownerMid,
                    ownerAvatarURL: item.ownerAvatarURL,
                    isBangumi: item.isBangumi,
                    seasonId: item.seasonId,
                    seasonTitle: item.seasonTitle,
                    partIndex: item.partIndex,
                    partTitle: item.partTitle
                )
            }
        }
        onEnqueued?(accepted.count)
        dismiss()
    }
}

extension BatchDownloadSelectionState {
    static func liveStatuses(
        snapshots: [DownloadFileSnapshot], validDownloads: Set<DownloadFileSnapshot>, active: [(String, Double?)]
    ) -> [String: BatchDownloadItemStatus] {
        var statuses: [String: BatchDownloadItemStatus] = [:]
        for (id, fraction) in active where statuses[id] == nil {
            statuses[id] = .downloading(fraction: fraction)
        }
        // A replacement file with the same download ID must pass its own integrity check.
        for snapshot in snapshots where validDownloads.contains(snapshot) {
            statuses[snapshot.id] = .cached
        }
        return statuses
    }
}
