import Foundation

@MainActor
final class MusicDetailViewModel {
    let reference: MusicReference
    private let account = AccountManager.shared.identityRevision
    private let session = AuthManager.shared.sessionGeneration
    var isCurrent: Bool {
        account == AccountManager.shared.identityRevision && session == AuthManager.shared.sessionGeneration
    }
    private let fetchDetail: @MainActor (String) async throws -> MusicDetail
    private let fetchVideos: @MainActor (String) async throws -> [MusicRecommendVideo]
    private(set) var detail: MusicDetail?
    private(set) var recommendedVideos: [MusicRecommendVideo] = []
    private(set) var failure: String?
    private(set) var loadTask: Task<Void, Never>?
    private(set) var hasAttemptedLoad = false
    private var finishedRecommendations = false
    var onChange: (() -> Void)?

    init(reference: MusicReference,
         fetchDetail: @escaping @MainActor (String) async throws -> MusicDetail = { try await MusicAPI.detail(musicID: $0) },
         fetchVideos: @escaping @MainActor (String) async throws -> [MusicRecommendVideo] = {
             try await MusicAPI.recommendVideos(musicID: $0, pageSize: 12)
         }) {
        self.reference = reference
        self.fetchDetail = fetchDetail
        self.fetchVideos = fetchVideos
    }

    func load() {
        guard isCurrent, loadTask == nil, !finishedRecommendations else { return }
        // Before the first attempt the page already shows the loading state; only a retry changes it.
        let retrying = hasAttemptedLoad
        hasAttemptedLoad = true
        let musicID = reference.musicID
        failure = nil
        loadTask = Task { [weak self, fetchDetail, fetchVideos] in
            guard !Task.isCancelled, self?.isCurrent == true else { return }
            if self?.detail == nil {
                do {
                    let result = try await fetchDetail(musicID)
                    guard !Task.isCancelled, let self, isCurrent else { return }
                    detail = result
                    onChange?()
                } catch {
                    guard !Task.isCancelled, let self, isCurrent else { return }
                    loadTask = nil
                    if !(error is CancellationError), (error as? BiliError)?.isCancellation != true {
                        failure = error.localizedDescription
                    }
                    onChange?()
                    return
                }
            }
            // A return from playback can resume just the interrupted recommendation request.
            guard !Task.isCancelled, self?.isCurrent == true else { return }
            let videos = try? await fetchVideos(musicID)
            guard !Task.isCancelled, let self, isCurrent else { return }
            loadTask = nil
            finishedRecommendations = videos != nil
            recommendedVideos = videos ?? []
            if !recommendedVideos.isEmpty { onChange?() }
        }
        if detail == nil, retrying { onChange?() }
    }

    func cancel() {
        loadTask?.cancel()
        loadTask = nil
    }
}
