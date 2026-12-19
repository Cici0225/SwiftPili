import Foundation
import Observation

extension SessionListResult.SessionItem {
    private struct InboxID: Hashable {
        let type: Int
        let talker: Int
    }

    static func inboxSessions(_ sessions: [Self]) -> [Self] {
        var seen = Set<InboxID>()
        return sessions.filter { session in
            guard (session.systemMsgType ?? 0) == 0,
                  session.talkerId > 0, session.talkerId < (1 << 40) else { return false }
            // The API lists the newest entry first. A group can share a numeric ID with a user.
            return seen.insert(InboxID(type: session.sessionType ?? 1, talker: session.talkerId)).inserted
        }
    }
}

@MainActor
@Observable
final class MessageUnreadCenter {
    static let shared = MessageUnreadCenter()

    private let account: @MainActor () -> ChatAccountSource
    private var source: ChatAccountSource
    private var feed: MessageUnreadCount?
    var categories: MessageUnreadCount? { source == account() ? feed : nil }
    var replyUnread: Int { max(0, categories?.reply ?? 0) }
    var atUnread: Int { max(0, categories?.at ?? 0) }
    var likeUnread: Int { max(0, categories?.like ?? 0) }
    var systemUnread: Int { max(0, categories?.sysMsg ?? 0) }

    init(account: @escaping @MainActor () -> ChatAccountSource = { .current() }) {
        self.account = account
        source = account()
    }

    private var inbox: [SessionListResult.SessionItem] = []
    private var readThrough: [Int: Int] = [:]
    var dmUnread: Int {
        guard source == account() else { return 0 }
        return inbox.reduce(0) { Self.addUnread($0, unreadCount(for: $1)) }
    }

    func unreadCount(for session: SessionListResult.SessionItem) -> Int {
        if source == account(), (session.sessionType ?? 1) == 1, let last = session.lastMsg?.msgSeqno,
           let read = readThrough[session.talkerId], last <= read { return 0 }
        return max(0, session.unreadCount ?? 0)
    }

    func acknowledge(talkerID: Int, through sequence: Int) {
        synchronizeAccount()
        readThrough[talkerID] = max(sequence, readThrough[talkerID] ?? 0)
    }

    @ObservationIgnored private var lastRefreshedAt: Date?
    @ObservationIgnored private var refreshID: UUID?
    @ObservationIgnored private var feedID: UUID?

    var totalUnread: Int {
        [replyUnread, atUnread, likeUnread, systemUnread, dmUnread].reduce(0, Self.addUnread)
    }

    private nonisolated static func addUnread(_ total: Int, _ count: Int) -> Int {
        let (sum, overflow) = total.addingReportingOverflow(count)
        return overflow ? Int.max : sum
    }

    var badgeText: String? {
        Self.formattedBadgeText(for: totalUnread)
    }

    nonisolated static func formattedBadgeText(for count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 99 ? "99+" : "\(count)"
    }

    func reset() {
        refreshID = nil
        feedID = nil
        feed = nil
        inbox = []
        readThrough = [:]
        lastRefreshedAt = nil
    }

    func apply(feedUnread: MessageUnreadCount?, sessions: [SessionListResult.SessionItem]?) {
        synchronizeAccount()
        guard feedUnread != nil || sessions != nil else { return }
        if let feedUnread {
            feedID = nil
            feed = feedUnread
        }
        if let sessions {
            inbox = SessionListResult.SessionItem.inboxSessions(sessions)
        }
        lastRefreshedAt = .now
    }

    private func synchronizeAccount() {
        let current = account()
        if source != current {
            source = current
            reset()
        }
    }

    func refreshCategories(fetch: @MainActor () async -> MessageUnreadCount? = {
        try? await MessageAPI.getUnreadCount()
    }) async {
        synchronizeAccount()
        guard source.isLoggedIn, !Task.isCancelled else { return }
        let id = UUID()
        feedID = id
        let result = await fetch()
        guard source == account(), feedID == id, !Task.isCancelled, let result else { return }
        feed = result
    }

    func refreshIfNeeded(force: Bool = false) async {
        synchronizeAccount()
        guard source.isLoggedIn else {
            reset()
            return
        }
        guard refreshID == nil else { return }
        if !force, let lastRefreshedAt, Date().timeIntervalSince(lastRefreshedAt) < 45 {
            return
        }

        let id = UUID()
        refreshID = id
        defer { if refreshID == id { refreshID = nil } }

        async let feedTask: Void = refreshCategories()
        async let sessionsTask: [SessionListResult.SessionItem]? = try? await MessageAPI.getSessionList().sessionList
        let (_, sessions) = await (feedTask, sessionsTask)
        guard refreshID == id, source == account(), !Task.isCancelled else { return }
        apply(feedUnread: nil, sessions: sessions)
    }
}

enum ChatRecallPolicy {
    static let maxRecallWindowSeconds: TimeInterval = 120

    static func canRecall(
        message: SessionMsgsResult.ChatMessage,
        myUID: Int?,
        now: Date = .now
    ) -> Bool {
        guard let myUID, message.senderUid == myUID else { return false }
        guard message.msgType != 5, (message.msgStatus ?? 0) == 0 else { return false }
        guard let msgKey = message.msgKey, msgKey > 0 else { return false }
        guard let timestamp = message.timestamp, timestamp > 0 else { return false }
        let age = now.timeIntervalSince1970 - TimeInterval(timestamp)
        return age >= -10 && age <= maxRecallWindowSeconds
    }
}
