import UIKit

@MainActor
final class NativeToastView: UIVisualEffectView {
    private let surface = UIVisualEffectView(effect: nil)
    private let stack = ToastContentView()

    override init(effect: UIVisualEffect?) {
        super.init(effect: nil)
        isUserInteractionEnabled = false
        clipsToBounds = false
        contentView.clipsToBounds = false
        surface.layer.cornerCurve = .continuous
        surface.clipsToBounds = true
        surface.isUserInteractionEnabled = false
        surface.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(surface)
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
        contentView.directionalLayoutMargins = .init(top: 10, leading: 16, bottom: 10, trailing: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: contentView.topAnchor),
            surface.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            surface.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            stack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func updateSurface() {
        if UIAccessibility.isReduceTransparencyEnabled {
            surface.effect = nil
            surface.contentView.backgroundColor = .secondarySystemBackground
            surface.layer.borderWidth = 0.5
            updateBorderColor()
            layer.shadowOpacity = 0.14
        } else if #available(iOS 26.0, *) {
            surface.effect = UIGlassEffect(style: .regular)
            surface.contentView.backgroundColor = .clear
            surface.layer.borderWidth = 0
            layer.shadowOpacity = 0
        } else {
            surface.effect = UIBlurEffect(style: .systemMaterial)
            surface.contentView.backgroundColor = .clear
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
        surface.layer.cornerRadius = radius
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
