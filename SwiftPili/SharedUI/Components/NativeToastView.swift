import UIKit

@MainActor
final class NativeToastView: UIView {
    private let surface = UIVisualEffectView(effect: nil)
    private let stack = ToastContentView()

    convenience init(effect: UIVisualEffect?) {
        self.init(frame: .zero)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = false
        surface.layer.cornerCurve = .continuous
        surface.isUserInteractionEnabled = false
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)
        updateSurface()
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateSurface),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil
        )
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (view: NativeToastView, _: UITraitCollection) in
            view.updateBorderColor()
        }
        surface.contentView.directionalLayoutMargins = .init(top: 10, leading: 16, bottom: 10, trailing: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: surface.contentView.layoutMarginsGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: surface.contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: surface.contentView.layoutMarginsGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: surface.contentView.layoutMarginsGuide.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func updateSurface() {
        let reduced = UIAccessibility.isReduceTransparencyEnabled
        if #available(iOS 26.0, *) {
            surface.cornerConfiguration = .capsule()
            if reduced {
                surface.effect = nil
                surface.clipsToBounds = true
                surface.backgroundColor = .secondarySystemBackground
                surface.layer.borderWidth = 0.5
                updateBorderColor()
                layer.shadowOpacity = 0.14
            } else {
                if !(surface.effect is UIGlassEffect) {
                    surface.effect = UIGlassEffect(style: .regular)
                }
                surface.clipsToBounds = false
                surface.backgroundColor = .clear
                surface.layer.borderWidth = 0
                layer.shadowOpacity = 0
            }
        } else {
            surface.clipsToBounds = true
            if reduced {
                surface.effect = nil
                surface.backgroundColor = .secondarySystemBackground
            } else {
                surface.effect = UIBlurEffect(style: .systemMaterial)
                surface.backgroundColor = .clear
            }
            surface.layer.borderWidth = 0.5
            updateBorderColor()
            layer.shadowOpacity = 0.14
        }
        setNeedsLayout()
    }

    private func updateBorderColor() {
        surface.layer.borderColor = UIColor.label.resolvedColor(with: traitCollection)
            .withAlphaComponent(0.08).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = bounds.height / 2
        if #unavailable(iOS 26.0) {
            surface.layer.cornerRadius = radius
        }
        layer.shadowPath = layer.shadowOpacity > 0
            ? UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath : nil
    }

    func configure(_ message: ToastMessage?) {
        stack.configure(message)
    }
}

final class ToastContentView: UIStackView {
    private let icon = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        alignment = .center
        spacing = 8
        label.numberOfLines = 2
        label.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .medium))
        label.adjustsFontForContentSizeCategory = true
        icon.preferredSymbolConfiguration = .init(textStyle: .body)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        icon.isAccessibilityElement = false
        spinner.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        addArrangedSubview(icon)
        addArrangedSubview(spinner)
        addArrangedSubview(label)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ message: ToastMessage?) {
        let loading = message?.style == .progress
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = !loading
        label.text = message?.text
        icon.isHidden = loading || message == nil
        guard let message else {
            icon.image = nil
            return
        }
        switch message.style {
        case .success:
            icon.image = UIImage(systemName: "checkmark.circle.fill")
            icon.tintColor = .systemGreen
        case .warning:
            icon.image = UIImage(systemName: "exclamationmark.triangle.fill")
            icon.tintColor = .systemOrange
        case .error:
            icon.image = UIImage(systemName: "xmark.circle.fill")
            icon.tintColor = .systemRed
        case .progress: icon.image = nil
        }
    }
}
