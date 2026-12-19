import Foundation

@MainActor
final class OfflinePlayerPageActions {
    private var episodeTask: Task<Void, Never>?

    func cancelResolution() {
        episodeTask?.cancel()
        episodeTask = nil
    }

    func metadata(
        for item: DownloadedVideo, asset: OfflinePlaybackAsset, player: PlayerViewModel,
        queue: PlaybackQueueContext?, coordinator: AppCoordinator,
        hasOfflineDanmaku: Bool = false,
        hasOfflineSubtitles: Bool = false,
        canExport: Bool = false,
        onExport: (() -> Void)? = nil,
        deleteAfterWatching: Bool = false,
        onToggleDeleteAfterWatching: (() -> Void)? = nil,
        otherDownloads: [OfflineDiscoveryItem] = [],
        onSelectOtherDownload: ((String) -> Void)? = nil,
        onPlayAllDownloads: (() -> Void)? = nil,
        isCurrent: @escaping @MainActor () -> Bool
    ) -> OfflineMetadata {
        let destination = OfflineOriginalVideoDestination.resolve(for: item)
        let order = OfflinePlaylistOrderOption.current(
            playbackOrder: player.playbackOrder,
            playlistOrderMode: queue?.playlistOrderMode ?? PlaylistOrderMode.loadPreferred()
        )
        var data = OfflineMetadata(
            title: item.title, ownerName: asset.artist, qualityLabel: item.qualityLabel,
            fileSizeBytes: item.fileSizeBytes, isBangumi: item.resolvedIsBangumi,
            hasOfflineDanmaku: hasOfflineDanmaku,
            hasOfflineSubtitles: hasOfflineSubtitles,
            canExport: canExport,
            onExport: onExport,
            sleepTimerOption: player.sleepTimerOption,
            sleepTimerBadge: player.sleepTimerMenuBadge,
            onSelectSleepTimer: { option in
                guard isCurrent() else { return }
                player.setSleepTimer(option)
            },
            deleteAfterWatching: deleteAfterWatching,
            onToggleDeleteAfterWatching: onToggleDeleteAfterWatching,
            playlistQueue: queue, isPlaying: player.isPlaying, orderOption: order,
            currentQueue: {
                guard isCurrent(), let current = player.playbackQueue, current.isOfflineQueue,
                      !current.isEmpty else { return nil }
                return current
            },
            onSelectOrderOption: { option in
                guard isCurrent() else { return }
                switch option {
                case .loopOne:
                    player.playbackOrder = .loopOne
                case .pauseAtEnd:
                    player.playbackOrder = .pauseAtEnd
                default:
                    if let mode = option.playlistOrderMode {
                        player.playbackOrder = .playNext
                        player.setPlaylistOrderMode(mode)
                    }
                }
            },
            onSelectQueueItem: { if isCurrent() { _ = player.jumpToPlaylistItem(id: $0) } },
            onMoveQueueItems: { if isCurrent() { player.movePlaylistItems(fromOffsets: $0, toOffset: $1) } },
            onRemoveQueueItem: { if isCurrent() { player.removePlaylistItem(id: $0) } },
            otherDownloads: otherDownloads,
            onSelectOtherDownload: onSelectOtherDownload,
            onPlayAllDownloads: onPlayAllDownloads
        )
        if let destination {
            data.onOpenOriginal = { [weak self] in
                guard let self, isCurrent() else { return }
                player.unregisterOfflineDanmakuDirectory(for: asset)
                switch destination {
                case .video(let target):
                    coordinator.navigate(to: .videoDetail(target))
                case .bangumiSeason(let seasonID):
                    coordinator.navigate(to: .bangumiDetail(seasonID, zoom: .none))
                case .bangumiEpisode(let episodeID):
                    resolveEpisode(episodeID, coordinator: coordinator, isCurrent: isCurrent)
                }
            }
        }
        return data
    }

    private func resolveEpisode(
        _ id: Int, coordinator: AppCoordinator, isCurrent: @escaping @MainActor () -> Bool
    ) {
        cancelResolution()
        episodeTask = Task {
            let endpoint = BiliEndpoint(path: "/pgc/view/web/season", params: ["ep_id": String(id)])
            let season = try? await BiliAPIClient.shared.request(endpoint, type: PGCSeasonInfo.self)
            guard !Task.isCancelled, isCurrent() else { return }
            if let seasonID = season?.seasonId, seasonID > 0 {
                coordinator.navigate(to: .bangumiDetail(seasonID, zoom: .none))
            } else if let url = URL(string: "https://www.bilibili.com/bangumi/play/ep\(id)") {
                coordinator.navigate(to: .inAppWeb(url))
            }
        }
    }
}
