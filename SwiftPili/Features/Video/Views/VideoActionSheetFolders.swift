import Foundation

@MainActor
final class VideoActionSheetFolders {
    typealias Folder = FavFolderListResult.FavFolder
    typealias Metadata = [Int: FavoriteFolderResult.FavoriteFolder]
    typealias Reload = @MainActor () async -> [Folder]

    private(set) var folders: [Folder]
    private(set) var selection: Set<Int>
    private(set) var metadata: Metadata
    private(set) var isCreating = false
    private(set) var metadataTask: Task<Void, Never>?
    private var retired = false
    private let aid: Int?
    private let current: () -> Bool
    private let fetchMetadata: @MainActor () async -> Metadata?
    private let cache: (Metadata) -> Void
    private let create: @MainActor (String, Bool) async throws -> Void
    private let fetchFolders: @MainActor (Int) async throws -> [Folder]
    var reload: Reload?

    convenience init(folders: [Folder], selection: Set<Int>, aid: Int?, initialMetadata: Metadata) {
        let session = AuthManager.shared.sessionGeneration
        let revision = AccountManager.shared.identityRevision
        let resolvedAid = [aid, VideoDetailViewModel.lastLoadedFavAid, PlayerViewModel.shared.currentAid]
            .compactMap { $0 }.first { $0 > 0 }
        self.init(folders: folders, selection: selection, aid: resolvedAid,
                  metadata: initialMetadata.isEmpty ? VideoDetailViewModel.lastLoadedFavFolderMetadata : initialMetadata,
                  current: { session == AuthManager.shared.sessionGeneration && revision == AccountManager.shared.identityRevision },
                  fetchMetadata: {
                      guard let mid = AuthManager.shared.dedeUserID.flatMap(Int.init), mid > 0,
                            let list = try? await UserAPI.getFavorites(mid: mid).list else { return nil }
                      return Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
                  },
                  cache: { VideoDetailViewModel.lastLoadedFavFolderMetadata = $0 },
                  create: { try await UserAPI.createFavoriteFolder(title: $0, isPrivate: $1) },
                  fetchFolders: { try await VideoAPI.getFavFolders(aid: $0) })
    }

    init(folders: [Folder], selection: Set<Int>, aid: Int?, metadata: Metadata,
         current: @escaping () -> Bool, fetchMetadata: @escaping @MainActor () async -> Metadata?,
         cache: @escaping (Metadata) -> Void, create: @escaping @MainActor (String, Bool) async throws -> Void,
         fetchFolders: @escaping @MainActor (Int) async throws -> [Folder]) {
        self.folders = folders
        self.selection = selection
        self.aid = aid
        self.metadata = metadata
        self.current = current
        self.fetchMetadata = fetchMetadata
        self.cache = cache
        self.create = create
        self.fetchFolders = fetchFolders
    }

    var isCurrent: Bool { !retired && current() }

    func tearDown() {
        retired = true
        metadataTask?.cancel()
        metadataTask = nil
        reload = nil
    }

    func toggle(_ id: Int) {
        guard isCurrent, !isCreating else { return }
        if !selection.insert(id).inserted { selection.remove(id) }
    }

    func refreshMetadataIfNeeded(onChange: @escaping () -> Void) {
        guard isCurrent, metadataTask == nil, !isCreating,
              metadata.isEmpty || folders.contains(where: { metadata[$0.id] == nil }) else { return }
        metadataTask = Task { [weak self, fetchMetadata] in
            guard !Task.isCancelled, self?.isCurrent == true else { return }
            let result = await fetchMetadata()
            guard !Task.isCancelled, let self, isCurrent else { return }
            metadataTask = nil
            guard let result else { return }
            metadata = result
            cache(result)
            onChange()
        }
    }

    func createAndSelect(title: String, isPrivate: Bool) async throws {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isCreating, isCurrent, !Task.isCancelled else { throw CancellationError() }
        isCreating = true
        defer { isCreating = false }
        let previousIDs = Set(folders.map(\.id))
        try await create(name, isPrivate)
        guard isCurrent, !Task.isCancelled else { throw CancellationError() }

        // An older metadata request must not overwrite the post-create privacy/default badges.
        metadataTask?.cancel()
        metadataTask = nil
        async let latest = fetchMetadata()
        let refreshed: [Folder]
        if let reload {
            refreshed = await reload()
        } else if let aid {
            refreshed = try await fetchFolders(aid)
        } else if let result = await latest {
            refreshed = result.values.sorted { $0.id < $1.id }.map {
                Folder(id: $0.id, title: $0.title, mediaCount: $0.mediaCount, favState: 0)
            }
        } else {
            refreshed = folders
        }
        let result = await latest
        guard isCurrent, !Task.isCancelled else { throw CancellationError() }
        if let result {
            metadata = result
            cache(result)
        }
        folders = refreshed
        let created = refreshed.first { !previousIDs.contains($0.id) && $0.title == name }
            ?? refreshed.first { !previousIDs.contains($0.id) }
            ?? refreshed.first { $0.title == name }
        if let created { selection.insert(created.id) }
    }
}
