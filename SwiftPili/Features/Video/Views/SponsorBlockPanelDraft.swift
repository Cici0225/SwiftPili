import Foundation

@MainActor
protocol SponsorBlockPanelClient {
    var source: SponsorBlockSource? { get }
    var duration: Double { get }
    var displayTime: Double { get }
    var segments: [SponsorSegment] { get }
    var isLoading: Bool { get }
    func seek(to time: Double)
    func vote(uuid: String, type: Int) async throws
    func submit(_ payload: SponsorBlockSubmission, source: SponsorBlockSource) async throws
}

struct SponsorBlockPanelPlayer: SponsorBlockPanelClient {
    let vm: PlayerViewModel
    var source: SponsorBlockSource? { vm.sponsorBlockSource }
    var duration: Double { vm.duration }
    var displayTime: Double { vm.displayTime }
    var segments: [SponsorSegment] { SponsorBlockManager.shared.segments }
    var isLoading: Bool { SponsorBlockManager.shared.isLoading }

    func seek(to time: Double) { vm.seek(to: time) }

    func vote(uuid: String, type: Int) async throws {
        try await SponsorBlockManager.shared.vote(uuid: uuid, type: type)
    }

    func submit(_ payload: SponsorBlockSubmission, source: SponsorBlockSource) async throws {
        try await SponsorBlockManager.shared.submit(payload, source: source)
    }
}

struct SponsorBlockPanelDraft {
    struct PendingSubmission {
        let payload: SponsorBlockSubmission
        let source: SponsorBlockSource
    }

    private(set) var source: SponsorBlockSource?
    private(set) var start: Double?
    private(set) var end: Double?
    var category: SponsorCategory = .sponsor
    var actionType: SponsorActionType = .skip

    mutating func clearMarks() {
        source = nil
        start = nil
        end = nil
    }

    mutating func mark(isStart: Bool, time: Double, source: SponsorBlockSource?) {
        guard let source, time >= 0, Int(exactly: time.rounded(.towardZero)) != nil else { return }
        if self.source != source { clearMarks() }
        self.source = source
        if isStart { start = time } else { end = time }
    }

    func submission(for playback: SponsorBlockSource?, duration: Double) -> PendingSubmission? {
        guard let source, source == playback, let start, duration.isFinite, duration > 0 else { return nil }
        let point = category == .poiHighlight
        let finish = point ? start : end
        guard let finish, point || finish > start else { return nil }
        return PendingSubmission(payload: .init(
            start: start, end: finish, category: category,
            actionType: point ? .poi : actionType, videoDuration: duration
        ), source: source)
    }
}
