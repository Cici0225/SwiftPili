import Foundation
import Observation
import UIKit

// MARK: - AI Conclusion Response Model

struct VideoConclusionResponse: Decodable, Equatable, Sendable {
    struct ModelResult: Decodable, Equatable, Sendable {
        struct ActiveOutlinePosition: Equatable, Sendable {
            let sectionIndex: Int
            let partIndex: Int?
        }

        struct OutlineSection: Decodable, Equatable, Identifiable, Sendable {
            let title: String
            let timestamp: TimeInterval
            let partOutline: [PartOutline]

            var id: String {
                "\(Int(timestamp.rounded()))-\(title)"
            }

            enum CodingKeys: String, CodingKey {
                case title
                case timestamp
                case partOutline = "part_outline"
            }

            init(title: String, timestamp: TimeInterval, partOutline: [PartOutline]) {
                self.title = title
                self.timestamp = timestamp
                self.partOutline = partOutline
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
                timestamp = VideoConclusionResponse.decodeTimestamp(from: container, forKey: .timestamp)
                partOutline = (try? container.decodeIfPresent([PartOutline].self, forKey: .partOutline)) ?? []
            }
        }

        struct PartOutline: Decodable, Equatable, Identifiable, Sendable {
            let timestamp: TimeInterval
            let content: String

            var id: String {
                "\(Int(timestamp.rounded()))-\(content)"
            }

            enum CodingKeys: String, CodingKey {
                case timestamp
                case content
            }

            init(timestamp: TimeInterval, content: String) {
                self.timestamp = timestamp
                self.content = content
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                timestamp = VideoConclusionResponse.decodeTimestamp(from: container, forKey: .timestamp)
                content = (try? container.decodeIfPresent(String.self, forKey: .content)) ?? ""
            }
        }

        let resultType: Int
        let summary: String
        let outline: [OutlineSection]

        enum CodingKeys: String, CodingKey {
            case resultType = "result_type"
            case summary
            case outline
        }

        init(resultType: Int, summary: String, outline: [OutlineSection]) {
            self.resultType = resultType
            self.summary = summary
            self.outline = outline
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            resultType = (try? container.decodeIfPresent(Int.self, forKey: .resultType)) ?? 0
            summary = (try? container.decodeIfPresent(String.self, forKey: .summary)) ?? ""
            outline = (try? container.decodeIfPresent([OutlineSection].self, forKey: .outline)) ?? []
        }

        var trimmedSummary: String {
            summary.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var hasContent: Bool {
            resultType != 0 && (!trimmedSummary.isEmpty || !outline.isEmpty)
        }

        func activeOutlinePosition(at time: TimeInterval) -> ActiveOutlinePosition? {
            guard time.isFinite, time >= 0, !outline.isEmpty else { return nil }
            var bestSectionIndex: Int?
            var bestSectionTimestamp: TimeInterval = -.greatestFiniteMagnitude

            for (index, section) in outline.enumerated() {
                let sectionStart = section.timestamp
                guard sectionStart.isFinite, sectionStart >= 0, sectionStart <= time else { continue }
                if sectionStart >= bestSectionTimestamp {
                    bestSectionTimestamp = sectionStart
                    bestSectionIndex = index
                }
            }

            guard let sectionIndex = bestSectionIndex else { return nil }
            let parts = outline[sectionIndex].partOutline
            var bestPartIndex: Int?
            var bestPartTimestamp: TimeInterval = -.greatestFiniteMagnitude

            for (index, part) in parts.enumerated() {
                guard part.timestamp.isFinite, part.timestamp >= 0, part.timestamp <= time else { continue }
                if part.timestamp >= bestPartTimestamp {
                    bestPartTimestamp = part.timestamp
                    bestPartIndex = index
                }
            }

            return ActiveOutlinePosition(sectionIndex: sectionIndex, partIndex: bestPartIndex)
        }
    }

    let code: Int
    let modelResult: ModelResult?

    enum CodingKeys: String, CodingKey {
        case code
        case modelResult = "model_result"
    }

    init(code: Int, modelResult: ModelResult?) {
        self.code = code
        self.modelResult = modelResult
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? container.decodeIfPresent(Int.self, forKey: .code)) ?? 0
        modelResult = try? container.decodeIfPresent(ModelResult.self, forKey: .modelResult)
    }

    var validModelResult: ModelResult? {
        guard code == 0, let modelResult, modelResult.hasContent else { return nil }
        return modelResult
    }

    fileprivate static func decodeTimestamp<Key: CodingKey>(
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key
    ) -> TimeInterval {
        if let doubleValue = try? container.decodeIfPresent(Double.self, forKey: key),
           doubleValue.isFinite, doubleValue >= 0 {
            return doubleValue
        }
        if let intValue = try? container.decodeIfPresent(Int.self, forKey: key), intValue >= 0 {
            return TimeInterval(intValue)
        }
        if let stringValue = try? container.decodeIfPresent(String.self, forKey: key),
           let parsed = Double(stringValue), parsed.isFinite, parsed >= 0 {
            return parsed
        }
        return 0
    }
}

// MARK: - Fetch Outcome & Seek Policy

enum VideoConclusionFetchResult: Equatable, Sendable {
    case available(VideoConclusionResponse.ModelResult)
    case unavailable
    case transientFailure

    var modelResult: VideoConclusionResponse.ModelResult? {
        if case .available(let result) = self {
            return result
        }
        return nil
    }
}

enum VideoAISummarySeekAction: Equatable, Sendable {
    case seekCurrent(TimeInterval)
    case switchPartAndSeek(cid: Int, timestamp: TimeInterval)
}

enum VideoAISummarySeekPolicy {
    static func resolvedSeekTimestamp(
        _ timestamp: TimeInterval,
        playerMode: PlayerMode,
        playerAid: Int?,
        playerCid: Int?,
        hasCurrentURL: Bool,
        playerDuration: TimeInterval,
        targetAid: Int,
        targetCid: Int
    ) -> TimeInterval? {
        guard timestamp.isFinite, timestamp >= 0 else { return nil }
        guard playerMode == .vod,
              playerAid == targetAid,
              playerCid == targetCid,
              hasCurrentURL else {
            return nil
        }
        if playerDuration > 0 {
            guard timestamp <= playerDuration else { return nil }
            let upperBound = max(0, playerDuration - 0.1)
            return min(timestamp, upperBound)
        }
        return timestamp
    }

    static func resolvedSeekAction(
        _ timestamp: TimeInterval,
        playerMode: PlayerMode,
        playerAid: Int?,
        playerCid: Int?,
        hasCurrentURL: Bool,
        playerDuration: TimeInterval,
        targetAid: Int,
        targetCid: Int,
        targetPartDuration: TimeInterval? = nil,
        availablePartCids: Set<Int> = []
    ) -> VideoAISummarySeekAction? {
        if let currentSeek = resolvedSeekTimestamp(
            timestamp,
            playerMode: playerMode,
            playerAid: playerAid,
            playerCid: playerCid,
            hasCurrentURL: hasCurrentURL,
            playerDuration: playerDuration,
            targetAid: targetAid,
            targetCid: targetCid
        ) {
            return .seekCurrent(currentSeek)
        }
        guard timestamp.isFinite, timestamp >= 0,
              playerMode == .vod,
              playerAid == targetAid,
              targetCid > 0,
              playerCid != targetCid,
              availablePartCids.contains(targetCid) else {
            return nil
        }
        if let targetPartDuration, targetPartDuration > 0 {
            guard timestamp <= targetPartDuration else { return nil }
            let upperBound = max(0, targetPartDuration - 0.1)
            return .switchPartAndSeek(cid: targetCid, timestamp: min(timestamp, upperBound))
        }
        return .switchPartAndSeek(cid: targetCid, timestamp: timestamp)
    }
}

// MARK: - VideoAPI Extension

extension VideoAPI {
    static func fetchConclusion(
        bvid: String,
        cid: Int,
        upMid: Int
    ) async -> VideoConclusionFetchResult {
        guard !bvid.isEmpty, cid > 0, upMid > 0 else { return .unavailable }
        do {
            let response = try await BiliAPIClient.shared.request(
                BiliEndpoint(
                    path: "/x/web-interface/view/conclusion/get",
                    params: [
                        "bvid": bvid,
                        "cid": String(cid),
                        "up_mid": String(upMid),
                    ],
                    signType: .wbi
                ),
                type: VideoConclusionResponse.self
            )
            if let valid = response.validModelResult {
                return .available(valid)
            }
            return .unavailable
        } catch {
            return .transientFailure
        }
    }

    static func getConclusion(
        bvid: String,
        cid: Int,
        upMid: Int
    ) async -> VideoConclusionResponse.ModelResult? {
        await fetchConclusion(bvid: bvid, cid: cid, upMid: upMid).modelResult
    }
}

// MARK: - Observable AI Summary Cache Store

@MainActor
@Observable
final class VideoAISummaryStore {
    typealias Fetcher = @Sendable (String, Int, Int) async -> VideoConclusionFetchResult

    private enum CachedValue: Equatable {
        case available(VideoConclusionResponse.ModelResult)
        case unavailable

        var result: VideoConclusionResponse.ModelResult? {
            switch self {
            case .available(let value): value
            case .unavailable: nil
            }
        }
    }

    static let shared = VideoAISummaryStore()
    nonisolated static let maxCachedEntries = 48

    private(set) var revision: UInt64 = 0
    @ObservationIgnored private var cache: [String: CachedValue] = [:]
    @ObservationIgnored private var lruOrder: [String] = []
    @ObservationIgnored private var inFlightTasks: [String: Task<VideoConclusionFetchResult, Never>] = [:]
    @ObservationIgnored private let fetcher: Fetcher
    @ObservationIgnored private let identity: @MainActor () -> UInt64
    @ObservationIgnored private var account: UInt64

    convenience init(
        fetcher: @escaping Fetcher = { bvid, cid, upMid in
            await VideoAPI.fetchConclusion(bvid: bvid, cid: cid, upMid: upMid)
        }
    ) {
        self.init(identity: { AccountManager.shared.identityRevision }, fetcher: fetcher)
    }

    init(identity: @escaping @MainActor () -> UInt64, fetcher: @escaping Fetcher) {
        self.identity = identity
        account = identity()
        self.fetcher = fetcher
    }

    nonisolated static func cacheKey(bvid: String, cid: Int) -> String {
        "\(bvid)-\(cid)"
    }

    var cachedCount: Int {
        identity() == account ? cache.count : 0
    }

    func summary(bvid: String, cid: Int) -> VideoConclusionResponse.ModelResult? {
        _ = revision
        guard identity() == account, !bvid.isEmpty, cid > 0 else { return nil }
        return cache[Self.cacheKey(bvid: bvid, cid: cid)]?.result
    }

    func isLoading(bvid: String, cid: Int) -> Bool {
        _ = revision
        guard identity() == account, !bvid.isEmpty, cid > 0 else { return false }
        return inFlightTasks[Self.cacheKey(bvid: bvid, cid: cid)] != nil
    }

    func isExplicitlyUnavailable(bvid: String, cid: Int) -> Bool {
        _ = revision
        guard identity() == account, !bvid.isEmpty, cid > 0 else { return false }
        return cache[Self.cacheKey(bvid: bvid, cid: cid)] == .unavailable
    }

    func record(_ result: VideoConclusionResponse.ModelResult?, bvid: String, cid: Int) {
        guard !bvid.isEmpty, cid > 0 else { return }
        if identity() != account { clear() }
        let key = Self.cacheKey(bvid: bvid, cid: cid)
        let wrapped: CachedValue = result.map { .available($0) } ?? .unavailable
        storeValue(wrapped, for: key)
    }

    @discardableResult
    func load(bvid: String, cid: Int, upMid: Int) async -> VideoConclusionResponse.ModelResult? {
        guard !Task.isCancelled, !bvid.isEmpty, cid > 0, upMid > 0 else { return nil }
        if identity() != account { clear() }
        let expectedAccount = account
        let key = Self.cacheKey(bvid: bvid, cid: cid)

        if let cached = cache[key] {
            touchLRU(key)
            return cached.result
        }

        if let existingTask = inFlightTasks[key] {
            let result = await existingTask.value.modelResult
            guard !existingTask.isCancelled, !Task.isCancelled, identity() == expectedAccount else { return nil }
            return result
        }

        let fetch = fetcher
        let task = Task<VideoConclusionFetchResult, Never> {
            guard !Task.isCancelled, identity() == expectedAccount else { return .transientFailure }
            return await fetch(bvid, cid, upMid)
        }
        inFlightTasks[key] = task
        revision &+= 1

        let outcome = await task.value
        guard inFlightTasks[key] == task else { return nil }
        inFlightTasks.removeValue(forKey: key)
        guard !task.isCancelled, identity() == expectedAccount else {
            revision &+= 1
            return nil
        }

        switch outcome {
        case .available(let model):
            storeValue(.available(model), for: key)
            return model
        case .unavailable:
            if !Task.isCancelled {
                storeValue(.unavailable, for: key)
            } else {
                revision &+= 1
            }
            return nil
        case .transientFailure:
            // Do not permanently negative-cache transient network failures so retries succeed.
            revision &+= 1
            return nil
        }
    }

    func clear() {
        account = identity()
        for task in inFlightTasks.values {
            task.cancel()
        }
        inFlightTasks.removeAll()
        cache.removeAll()
        lruOrder.removeAll()
        revision &+= 1
    }

    private func touchLRU(_ key: String) {
        if let idx = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(key)
    }

    private func storeValue(_ value: CachedValue, for key: String) {
        cache[key] = value
        touchLRU(key)
        while lruOrder.count > Self.maxCachedEntries {
            let evicted = lruOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
        revision &+= 1
    }
}

@MainActor
enum VideoDetailAISummaryPlayback {
    static func seek(_ timestamp: TimeInterval, info: VideoInfo, selectedCid: Int) -> Bool {
        let player = PlayerViewModel.shared
        let pages = info.pages ?? []
        let targetPage = pages.first(where: { $0.cid == selectedCid })
        let availableCids = Set(pages.map(\.cid))
        let targetPartDuration = targetPage.map { TimeInterval($0.duration) }
        guard let action = VideoAISummarySeekPolicy.resolvedSeekAction(
            timestamp,
            playerMode: player.mode,
            playerAid: player.currentAid,
            playerCid: player.currentCid,
            hasCurrentURL: player.currentURL != nil,
            playerDuration: player.duration,
            targetAid: info.aid,
            targetCid: selectedCid,
            targetPartDuration: targetPartDuration,
            availablePartCids: availableCids
        ) else {
            return false
        }
        switch action {
        case .seekCurrent(let resolved):
            player.seek(to: resolved)
            if !player.isPlaying { player.play() }
            return true
        case .switchPartAndSeek(let targetCid, let resolved):
            return switchPartAndSeek(info: info, targetCid: targetCid, targetPage: targetPage, timestamp: resolved)
        }
    }

    private static func switchPartAndSeek(
        info: VideoInfo,
        targetCid: Int,
        targetPage: VideoInfo.VideoPage?,
        timestamp: TimeInterval
    ) -> Bool {
        let activePlayer = PlayerViewModel.shared
        let account = AccountManager.shared.identityRevision
        guard let ownerLease = activePlayer.currentOwnerLease else { return false }
        let previousCid = activePlayer.currentCid
        let targetAid = info.aid
        let targetBvid = info.bvid
        let portraitHint = targetPage?.dimension?.isPortrait ?? info.dimension?.isPortrait
        let aspectRatioHint = targetPage?.dimension?.effectiveAspectRatio
            ?? info.dimension?.effectiveAspectRatio

        if let queueItem = activePlayer.playbackQueue?.items.first(where: {
            $0.aid == targetAid && $0.cid == targetCid && $0.source == .ugc
        }),
           activePlayer.jumpToDrawerQueueItem(id: queueItem.id) {
            Task { @MainActor in
                let deadline = ContinuousClock.now + .seconds(10)
                while !Task.isCancelled, ContinuousClock.now < deadline {
                    guard AccountManager.shared.identityRevision == account,
                          activePlayer.isCurrentOwner(ownerLease), activePlayer.mode == .vod,
                          activePlayer.currentAid == targetAid,
                          activePlayer.playbackQueue?.currentItem?.id == queueItem.id,
                          activePlayer.currentCid == previousCid || activePlayer.currentCid == targetCid else { return }
                    if activePlayer.currentCid == targetCid,
                       activePlayer.currentURL != nil,
                       activePlayer.error == nil,
                       activePlayer.unavailability == nil {
                        activePlayer.seek(to: timestamp)
                        if !activePlayer.isPlaying {
                            activePlayer.play()
                        }
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }
            return true
        }

        Task { @MainActor in
            guard AccountManager.shared.identityRevision == account,
                  activePlayer.isCurrentOwner(ownerLease), activePlayer.mode == .vod,
                  activePlayer.currentAid == targetAid, activePlayer.currentCid == previousCid else { return }
            await activePlayer.loadVOD(
                aid: targetAid,
                cid: targetCid,
                bvid: targetBvid,
                resumeAt: timestamp,
                portraitHint: portraitHint,
                aspectRatioHint: aspectRatioHint,
                owner: ownerLease.owner,
                ownerLease: ownerLease
            )
        }
        return true
    }
}
