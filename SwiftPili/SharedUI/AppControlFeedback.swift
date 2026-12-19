import SwiftUI

struct AppControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1.0)
    }
}

extension ButtonStyle where Self == AppControlButtonStyle {
    static var appControl: AppControlButtonStyle { AppControlButtonStyle() }
}

extension View {
    func appValueFeedback<Value: Equatable>(value: Value) -> some View {
        contentTransition(.opacity)
    }

    func appToggleFeedback(
        isOn: Bool, userActionInFlight: Bool = false, userTaps: Int = 0, playsHaptic: Bool = true
    ) -> some View {
        contentTransition(.symbolEffect(.replace))
            .sensoryFeedback(.impact(weight: .light), trigger: playsHaptic ? userTaps : 0)
    }

    func appToggleHaptic(isOn: Bool, userActionInFlight: Bool = false, userTaps: Int = 0) -> some View {
        sensoryFeedback(.impact(weight: .light), trigger: userTaps)
    }

    func appStateLabelFeedback(isOn: Bool, userActionInFlight _: Bool) -> some View {
        contentTransition(.interpolate)
    }

    func appCountFeedback(value: Int) -> some View {
        contentTransition(.numericText(value: Double(value)))
    }

    func appSelectionHaptic(userPicks: Int) -> some View {
        sensoryFeedback(.selection, trigger: userPicks)
    }

    func appDisclosureRotation(isExpanded: Bool) -> some View {
        rotationEffect(.degrees(isExpanded ? 180 : 0))
            .accessibilityHidden(true)
            .animation(.snappy(duration: 0.2), value: isExpanded)
    }
}

/// Content actions share symbols and labels across menus, action bars and player overlays.
enum ContentActionKind: CaseIterable {
    case like, coin, favorite, repost, share

    var title: String {
        switch self {
        case .like: String(localized: "Like")
        case .coin: String(localized: "Coin")
        case .favorite: String(localized: "Favorite")
        case .repost: String(localized: "Repost")
        case .share: String(localized: "Share")
        }
    }

    func symbol(active: Bool = false) -> String {
        switch self {
        case .like: active ? "hand.thumbsup.fill" : "hand.thumbsup"
        case .coin: active ? "b.circle.fill" : "b.circle"
        case .favorite: active ? "star.fill" : "star"
        case .repost: "arrow.2.squarepath"
        case .share: "square.and.arrow.up"
        }
    }
}

struct TripleComboPreview {
    let coin: Bool
    let favorite: Bool

    init(coined: Bool, favorited: Bool, progress: CGFloat) {
        coin = coined || progress > 0.35
        favorite = favorited || progress > 0.65
    }
}

enum ContentActionStyle {
    static let pressedAlpha: CGFloat = 0.6
    static let disabledAlpha: CGFloat = 0.45
    static let rowHeight: CGFloat = 48
    static let capsuleHeight: CGFloat = 34
    static let horizontalInset: CGFloat = 14
    static let iconSpacing = AppSpacing.tight

    static func opacity(enabled: Bool, highlighted: Bool) -> CGFloat {
        guard enabled else { return disabledAlpha }
        return highlighted ? pressedAlpha : 1
    }

    static func fill(active: Bool, accent: UIColor) -> UIColor {
        active ? accent.withAlphaComponent(0.14) : .tertiarySystemFill
    }

    static func stroke(active: Bool, accent: UIColor) -> UIColor {
        active ? accent.withAlphaComponent(0.28) : .label.withAlphaComponent(0.08)
    }

    static func font(horizontal: Bool, active: Bool, traits: UITraitCollection) -> UIFont {
        if horizontal {
            let size = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits).pointSize
            return .monospacedDigitSystemFont(ofSize: min(size, 20), weight: .medium)
        }
        let size = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits).pointSize
        return .monospacedDigitSystemFont(ofSize: min(14, max(11.5, size)), weight: active ? .semibold : .regular)
    }
}

@MainActor
class ContentActionButton: UIButton {
    var scalesOnPress: Bool { false }
    var suppressesPressFeedback: Bool { false }
    var reservesEmptySpace = false { didSet { refreshFeedback() } }

    override var isEnabled: Bool { didSet { refreshFeedback() } }
    override var isHighlighted: Bool { didSet { refreshFeedback() } }

    private func refreshFeedback() {
        let pressed = isEnabled && isHighlighted && !suppressesPressFeedback
        let opacity = ContentActionStyle.opacity(enabled: isEnabled, highlighted: pressed)
        alpha = reservesEmptySpace ? 0 : opacity
        guard scalesOnPress else { return }
        guard !UIAccessibility.isReduceMotionEnabled, !suppressesPressFeedback, isEnabled else {
            transform = .identity
            return
        }
        UIView.animate(withDuration: pressed ? 0.08 : 0.22, delay: 0,
                       usingSpringWithDamping: 0.85, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = pressed ? CGAffineTransform(scaleX: 0.95, y: 0.95) : .identity
        }
    }
}

enum NavigationButtonStyle {
    static let hitSize: CGFloat = 44
    static let discSize: CGFloat = 30
    static let close = "xmark"
    static let back = "chevron.backward"
    static let more = "ellipsis"
    static let moreLabel = String(localized: "More Actions")

    @MainActor static var moreImage: UIImage? {
        UIImage(systemName: more, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
    }

    @MainActor static var backImage: UIImage? {
        UIImage(systemName: back, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
    }

    @MainActor static func configureClose(_ button: UIButton, overlay: Bool = false) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: close, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        config.contentInsets = .zero
        config.baseForegroundColor = overlay ? .white : .secondaryLabel
        config.background.backgroundColor = overlay ? .white.withAlphaComponent(0.12) : .tertiarySystemFill
        let inset = (hitSize - discSize) / 2
        config.background.backgroundInsets = .init(top: inset, leading: inset, bottom: inset, trailing: inset)
        config.cornerStyle = .capsule
        button.configuration = config
        button.accessibilityLabel = String(localized: "Close")
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: hitSize),
            button.heightAnchor.constraint(equalToConstant: hitSize)
        ])
    }
}
