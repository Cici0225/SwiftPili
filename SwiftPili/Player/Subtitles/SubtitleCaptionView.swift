import UIKit

@MainActor
final class SubtitleCaptionView: UIView {
    private let primaryLine = CaptionLine(weight: .medium, alpha: 1)
    private let secondaryLine = CaptionLine(weight: .regular, alpha: 0.88)
    private var padding = UIEdgeInsets.zero
    private var spacing: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 7
        layer.cornerCurve = .continuous
        addSubview(primaryLine.label)
        addSubview(secondaryLine.label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(primary: String?, secondary: String?, fullscreen: Bool, scale: SubtitleFontSizeScale,
                   background: SubtitleBackgroundStyle, opacity: Double) {
        let unboxed = background == .noneWithStroke
        padding = unboxed ? UIEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
                          : UIEdgeInsets(top: 5, left: 11, bottom: 5, right: 11)
        spacing = fullscreen ? 4 : 2
        backgroundColor = switch background {
        case .noneWithStroke: .clear
        case .translucentBox: .black.withAlphaComponent(SubtitleStylePreferences.clampOpacity(opacity))
        case .solidBox: .black
        }
        primaryLine.update(in: self, unboxed: unboxed, text: primary,
                           size: (fullscreen ? 20 : 13) * scale.multiplier)
        secondaryLine.update(in: self, unboxed: unboxed, text: secondary,
                             size: max(10, (fullscreen ? 17 : 11) * scale.multiplier))
        isHidden = primaryLine.label.isHidden && secondaryLine.label.isHidden
        if isHidden { backgroundColor = .clear }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        measure(width: size.width, layout: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        _ = measure(width: bounds.width, layout: true)
    }

    private func measure(width: CGFloat, layout: Bool) -> CGSize {
        guard !isHidden, width > 0 else { return .zero }
        let horizontal = padding.left + padding.right
        let available = max(1, width - horizontal)
        var widest: CGFloat = 0
        var y = padding.top
        for line in [primaryLine, secondaryLine] where !line.label.isHidden {
            if y > padding.top { y += spacing }
            let size = line.label.sizeThatFits(CGSize(width: available, height: .greatestFiniteMagnitude))
            let height = ceil(size.height)
            if layout { line.layout(in: CGRect(x: padding.left, y: y, width: available, height: height)) }
            y += height
            widest = max(widest, ceil(size.width))
        }
        return CGSize(width: min(width, widest + horizontal), height: y + padding.bottom)
    }
}

@MainActor
private final class CaptionLine {
    let label = UILabel()
    private let weight: UIFont.Weight
    private var fontSize: CGFloat?
    private lazy var tight = shadowContainer(opacity: 0.9, radius: 0.6)
    private lazy var halo = shadowContainer(opacity: 0.75, radius: 3)
    private var unboxed = false

    init(weight: UIFont.Weight, alpha: CGFloat) {
        self.weight = weight
        label.isAccessibilityElement = true
        label.accessibilityTraits = .staticText
        label.textColor = UIColor.white.withAlphaComponent(alpha)
        label.clipsToBounds = false
        label.numberOfLines = 0
        label.textAlignment = .center
        label.lineBreakMode = .byWordWrapping
        label.layer.shadowColor = UIColor.black.cgColor
        label.layer.shadowOpacity = 0.45
        label.layer.shadowRadius = 1
        label.layer.shadowOffset = CGSize(width: 0, height: 0.5)
    }

    private func shadowContainer(opacity: Float, radius: CGFloat) -> UIView {
        let view = UIView()
        view.isAccessibilityElement = false
        view.isOpaque = false
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = opacity
        view.layer.shadowRadius = radius
        view.layer.shadowOffset = .zero
        return view
    }

    func update(in parent: UIView, unboxed: Bool, text: String?, size: CGFloat) {
        if self.unboxed != unboxed {
            self.unboxed = unboxed
            // Each outer shadow uses the preceding composite's alpha, with just one text layer.
            if unboxed {
                tight.addSubview(label)
                halo.addSubview(tight)
                parent.addSubview(halo)
            } else {
                halo.removeFromSuperview()
                parent.addSubview(label)
            }
            label.layer.shadowOpacity = unboxed ? 0.95 : 0.45
            label.layer.shadowRadius = unboxed ? 1.2 : 1
            label.layer.shadowOffset = CGSize(width: 0, height: unboxed ? 1 : 0.5)
        }
        let content = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        label.isHidden = content.isEmpty
        if unboxed { halo.isHidden = content.isEmpty }
        guard !content.isEmpty else {
            label.text = nil
            layout(in: .zero)
            return
        }
        if fontSize != size {
            fontSize = size
            label.font = .systemFont(ofSize: size, weight: weight)
        }
        if label.text != content { label.text = content }
    }

    func layout(in frame: CGRect) {
        if unboxed {
            halo.frame = frame
            tight.frame = halo.bounds
            label.frame = tight.bounds
        } else {
            label.frame = frame
        }
    }
}
