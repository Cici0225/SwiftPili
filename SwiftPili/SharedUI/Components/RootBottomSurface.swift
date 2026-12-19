import UIKit

/// Floating controls outside a system-provided tab accessory.
final class FloatingControlMaterial: UIView {
    private let backdrop = GlassBackdropSurface()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
        clipsToBounds = false
        addSubview(backdrop)
        registerForTraitChanges([UITraitAccessibilityContrast.self, UITraitUserInterfaceStyle.self]) {
            (view: FloatingControlMaterial, _) in view.refreshMaterial()
        }
        for name in [UIAccessibility.reduceTransparencyStatusDidChangeNotification,
                     UIAccessibility.darkerSystemColorsStatusDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(refreshMaterial), name: name, object: nil)
        }
        refreshMaterial()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func refreshMaterial() {
        let highContrast = traitCollection.accessibilityContrast == .high || UIAccessibility.isDarkerSystemColorsEnabled
        let opaque = UIAccessibility.isReduceTransparencyEnabled || highContrast
        backdrop.apply(.init(
            shape: .capsule,
            interactive: false,
            reduceTransparency: opaque,
            fallbackBlur: .systemMaterial,
            reducedBackground: .secondarySystemBackground,
            fallbackBorderWidth: highContrast ? 1 : 0,
            fallbackBorderColor: highContrast ? UIColor.label : nil
        ))
    }

    func syncFrame(to target: CGRect) {
        if frame != target {
            UIView.performWithoutAnimation {
                frame = target
            }
        }
        backdrop.syncFrame(to: bounds)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.syncFrame(to: bounds)
    }
}

class RootBottomSurface: UIView {
    private let material: FloatingControlMaterial?

    init(content: UIView, showsSurface: Bool) {
        // The system tab accessory already supplies its own glass.
        material = showsSurface ? FloatingControlMaterial() : nil
        super.init(frame: .zero)
        if let material {
            addSubview(material)
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.10
            layer.shadowRadius = 8
            layer.shadowOffset = CGSize(width: 0, height: 2)
        }
        content.pinToBottomControl(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self || hit is UIStackView ? nil : hit
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let material else { return }
        material.syncFrame(to: bounds)
        let radius = min(bounds.height, bounds.width) / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
    }
}

final class RootBottomButton: UIButton {
    var action: (() -> Void)?
    var capsuleHitArea = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        addTarget(self, action: #selector(activateControl), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    convenience init(symbol: String, label: String) {
        self.init(frame: .zero)
        tintColor = .secondaryLabel
        let config = UIImage.SymbolConfiguration(textStyle: .caption1)
            .applying(UIImage.SymbolConfiguration(weight: .bold))
        setImage(UIImage(systemName: symbol, withConfiguration: config), for: .normal)
        accessibilityLabel = label
        widthAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
    }

    @objc private func activateControl() { action?() }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard capsuleHitArea else { return super.point(inside: point, with: event) }
        return UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).contains(point)
    }
}

extension UIView {
    func pinToBottomControl(_ parent: UIView) {
        translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            topAnchor.constraint(equalTo: parent.topAnchor),
            bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }
}
