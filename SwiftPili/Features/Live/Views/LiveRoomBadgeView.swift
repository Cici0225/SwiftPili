import UIKit

@MainActor
enum LiveRoomTypography {
    static func font(_ style: UIFont.TextStyle, weight: UIFont.Weight = .regular, digits: Bool = false) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: style, compatibleWith:
            UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        let font = digits ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : UIFont.systemFont(ofSize: size, weight: weight)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
    }
}

@MainActor
final class LiveRoomBadgeView: UIView {
    private let glass = LiveRoomPillSurface()
    private let dot = UIView()
    private let title = UILabel()
    private let speed = UILabel()
    private let row = UIStackView()
    private var padding = UIEdgeInsets.zero
    private var dotSize: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        addSubview(glass)
        addSubview(row)
        row.spacing = 5
        row.alignment = .center
        [dot, title, speed].forEach { row.addArrangedSubview($0) }
        dotSize = dot.widthAnchor.constraint(equalToConstant: 5)
        dotSize.priority = .defaultHigh
        NSLayoutConstraint.activate([dotSize, dot.heightAnchor.constraint(equalTo: dot.widthAnchor)])
        title.adjustsFontForContentSizeCategory = true
        speed.adjustsFontForContentSizeCategory = true
        speed.font = LiveRoomTypography.font(.caption2, digits: true)
        speed.textColor = .white.withAlphaComponent(0.78)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.invalidateIntrinsicContentSize()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configureStatus(text: String, color: UIColor, immersive: Bool) {
        glass.isHidden = true
        backgroundColor = immersive ? .clear : color.withAlphaComponent(0.16)
        padding = immersive ? .zero : UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        title.font = LiveRoomTypography.font(.caption2, weight: .semibold)
        title.textColor = immersive ? .white.withAlphaComponent(0.86) : color
        dot.backgroundColor = color
        dotSize.constant = 5
        display(text: text, speedText: nil)
    }

    func configureSpeed(availability: LiveRoomAvailability, stats: PlaybackStats?, showsBackground: Bool,
                        reduceTransparency: Bool) {
        backgroundColor = .clear
        glass.isHidden = !showsBackground
        if showsBackground {
            glass.configure(glass: true, interactive: false, reduceTransparency: reduceTransparency)
        }
        padding = showsBackground ? UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
            : UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 12)
        title.font = LiveRoomTypography.font(.caption1, weight: .bold)
        title.textColor = .white
        dot.backgroundColor = .systemRed
        dotSize.constant = 7
        display(text: availability == .live ? String(localized: "LIVE") : nil,
                speedText: (stats?.networkSpeed ?? 0) > 0 ? stats?.networkSpeedText : nil)
    }

    private func display(text: String?, speedText: String?) {
        title.text = text
        speed.text = speedText
        dot.isHidden = text == nil
        title.isHidden = text == nil
        speed.isHidden = speedText == nil
        isAccessibilityElement = text != nil || speedText != nil
        accessibilityLabel = [text, speedText].compactMap { $0 }.joined(separator: ", ")
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        guard !title.isHidden || !speed.isHidden else { return .zero }
        let size = row.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: ceil(size.width) + padding.left + padding.right,
                      height: ceil(size.height) + padding.top + padding.bottom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        glass.frame = bounds
        dot.layer.cornerRadius = dotSize.constant / 2
        row.frame = bounds.isEmpty ? .zero : bounds.inset(by: padding)
    }
}
