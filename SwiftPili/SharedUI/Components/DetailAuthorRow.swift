import Foundation
import Observation
import UIKit

struct DetailAuthor: Hashable, Sendable {
    let mid: Int
    let name: String
    let avatarURL: String?
}

@MainActor
@Observable
final class DetailAuthorRelationship {
    enum Content: Hashable, Sendable {
        case article(Int)
        case video(Int)
    }

    struct Scope: Hashable, Sendable {
        let content: Content
        let mid: Int
        let account: BlocklistManager.AccountSource

        @MainActor
        init?(content: Content, mid: Int?) {
            guard let mid, mid > 0, let account = BlocklistManager.AccountSource.capture(),
                  String(mid) != account.mid else { return nil }
            self.content = content
            self.mid = mid
            self.account = account
        }
    }

    enum Presentation: Hashable, Sendable {
        case hidden
        case failed
        case ready(following: Bool, isMutating: Bool)
    }

    private struct Request {
        let scope: Scope
        let id = UUID()
    }

    private struct MutationKey: Hashable {
        let accountMID: String
        let authorMID: Int

        init(_ scope: Scope) {
            accountMID = scope.account.mid
            authorMID = scope.mid
        }
    }

    private struct Snapshot {
        let scope: Scope
        let follows: Bool
        let blockRevision: UInt64
    }

    private let blocklist = BlocklistManager.shared
    private var settled: Snapshot?
    private var load: Request?
    private var mutations: [MutationKey: Request] = [:]
    private var failedScope: Scope?

    func presentation(for scope: Scope?) -> Presentation {
        guard let scope, scope.account == BlocklistManager.AccountSource.capture() else { return .hidden }
        if let settled, settled.scope == scope {
            let blockedSinceLoad = settled.blockRevision < blocklist.acceptedBlockRevision(mid: scope.mid)
            let isMutating = mutations[MutationKey(scope)] != nil
            return .ready(following: settled.follows && !blockedSinceLoad, isMutating: isMutating)
        }
        return failedScope == scope ? .failed : .hidden
    }

    func load(_ scope: Scope?, isCurrent: @MainActor () -> Bool) async {
        guard !Task.isCancelled, isCurrent(), let scope, scope.account == BlocklistManager.AccountSource.capture(),
              settled?.scope != scope, mutations[MutationKey(scope)]?.scope != scope,
              let auth = UserAPI.RelationMutationAuthentication.capture(mid: scope.account.mid) else { return }
        let request = Request(scope: scope)
        load = request
        failedScope = nil
        let blockRevision = blocklist.acceptedBlockRevision(mid: scope.mid)
        defer { if load?.id == request.id { load = nil } }
        do {
            let relation = try await UserAPI.getRelation(mid: scope.mid, authentication: auth)
            guard isCurrent(), load?.id == request.id, !Task.isCancelled,
                  scope.account == BlocklistManager.AccountSource.capture() else { return }
            settled = Snapshot(scope: scope, follows: relation.isFollowing, blockRevision: blockRevision)
        } catch {
            guard isCurrent(), load?.id == request.id, !Task.isCancelled, !BiliAPIRetryPolicy.isCancellation(error),
                  scope.account == BlocklistManager.AccountSource.capture() else { return }
            failedScope = scope
            PlayerLog.log("[DetailAuthor] relation failed: \(error)")
        }
    }

    func toggle(_ scope: Scope?, isCurrent: @escaping @MainActor () -> Bool) {
        guard isCurrent(), let scope,
              case .ready(let following, false) = presentation(for: scope),
              !blocklist.isMutating(mid: scope.mid, for: scope.account),
              let auth = UserAPI.RelationMutationAuthentication.capture(mid: scope.account.mid) else { return }
        let request = Request(scope: scope)
        let key = MutationKey(scope)
        mutations[key] = request
        let blockRevision = blocklist.acceptedBlockRevision(mid: scope.mid)
        Task {
            defer { if mutations[key]?.id == request.id { mutations[key] = nil } }
            guard isCurrent(), scope.account == BlocklistManager.AccountSource.capture() else { return }
            do {
                try await UserAPI.setFollowing(!following, mid: scope.mid, authentication: auth)
                guard isCurrent(), mutations[key]?.id == request.id, !Task.isCancelled,
                      scope.account == BlocklistManager.AccountSource.capture() else { return }
                settled = Snapshot(scope: scope, follows: !following, blockRevision: blockRevision)
            } catch {
                guard isCurrent(), mutations[key]?.id == request.id, !Task.isCancelled,
                      !BiliAPIRetryPolicy.isCancellation(error),
                      scope.account == BlocklistManager.AccountSource.capture() else { return }
                PlayerLog.log("[DetailAuthor] follow change failed: \(error)")
                AppNoticeCenter.shared.showError(String(localized: "Follow failed"))
            }
        }
    }
}

@MainActor
struct FollowButtonStyle {
    enum Presentation { case capsule, inline, immersive }

    let title: String
    let icon: UIImage?
    let font: UIFont
    let foreground: UIColor
    let background: UIColor
    let insets: NSDirectionalEdgeInsets
    let spacing: CGFloat = 4

    init(following: Bool, traits: UITraitCollection, accent: UIColor = .biliAccent,
         presentation: Presentation = .capsule) {
        title = following ? String(localized: "Following") : String(localized: "Follow")
        if presentation == .immersive {
            // The portrait player reserves a fixed 28-point author row.
            let caption = UIKitFeedFont.systemFont(textStyle: .caption, weight: .semibold, traitCollection: traits)
            font = caption.withSize(min(caption.pointSize, 16))
        } else {
            font = UIKitFeedFont.font(for: .controlLabel, weight: .semibold, traitCollection: traits)
        }
        icon = UIImage(systemName: following ? "checkmark" : "plus",
                       withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small))
        switch presentation {
        case .capsule:
            foreground = following ? .secondaryLabel : .white
            background = following ? .tertiarySystemFill : accent
            insets = .init(top: 6, leading: 14, bottom: 6, trailing: 14)
        case .inline:
            foreground = following ? .secondaryLabel : accent
            background = .clear
            insets = .init(top: 0, leading: 6, bottom: 0, trailing: 4)
        case .immersive:
            foreground = .white
            background = following ? .white.withAlphaComponent(0.16) : accent
            insets = .init(top: 5, leading: 10, bottom: 5, trailing: 10)
        }
    }

    var configuration: UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.cornerStyle = .capsule
        config.contentInsets = insets
        config.image = icon
        config.imagePadding = spacing
        config.baseForegroundColor = foreground
        config.background.backgroundColor = background
        config.titleLineBreakMode = .byTruncatingTail
        config.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: font]))
        return config
    }
}
