import UIKit

final class RootBottomProgressRing: UIView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let arrow = UIImageView(image: UIImage(systemName: "arrow.down"))
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var itemID: String?
    private var lastPathBounds: CGRect = .zero

    init(diameter: CGFloat, lineWidth: CGFloat, iconSize: CGFloat) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        for stroke in [track, arc] {
            stroke.fillColor = nil
            stroke.lineWidth = lineWidth
            layer.addSublayer(stroke)
        }
        arc.lineCap = .round
        arrow.contentMode = .center
        arrow.preferredSymbolConfiguration = .init(pointSize: iconSize, weight: .bold)
        addSubview(arrow)
        spinner.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
        addSubview(spinner)
        widthAnchor.constraint(equalToConstant: diameter).isActive = true
        heightAnchor.constraint(equalToConstant: diameter).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds != lastPathBounds {
            lastPathBounds = bounds
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            spinner.center = center
            arrow.frame = bounds
            let path = UIBezierPath(arcCenter: center, radius: bounds.width / 2,
                                    startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
            track.path = path
            arc.path = path
        }
        updateStrokeColors()
    }

    private func updateStrokeColors() {
        track.strokeColor = UIColor.label.withAlphaComponent(0.16).resolvedColor(with: traitCollection).cgColor
        arc.strokeColor = arrow.tintColor.resolvedColor(with: traitCollection).cgColor
    }

    func configure(item: DownloadManager.ActiveDownload, accent: UIColor, animated: Bool) {
        if spinner.color != accent { spinner.color = accent }
        if arrow.tintColor != accent {
            arrow.tintColor = accent
            updateStrokeColors()
        }
        let fraction = item.capsuleBarFraction
        track.isHidden = fraction == nil
        arc.isHidden = fraction == nil
        arrow.isHidden = fraction == nil
        guard let fraction else {
            itemID = nil
            arc.removeAnimation(forKey: "strokeEnd")
            if !spinner.isAnimating { spinner.startAnimating() }
            return
        }
        if spinner.isAnimating { spinner.stopAnimating() }
        let end = CGFloat(fraction)
        if !animated || itemID != item.id {
            arc.removeAnimation(forKey: "strokeEnd")
        } else if abs(end - arc.strokeEnd) >= 0.004, window != nil {
            let change = CABasicAnimation(keyPath: "strokeEnd")
            change.fromValue = arc.presentation()?.strokeEnd ?? arc.strokeEnd
            change.toValue = end
            change.duration = 0.25
            change.timingFunction = CAMediaTimingFunction(name: .linear)
            change.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
            arc.add(change, forKey: "strokeEnd")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arc.strokeEnd = end
        CATransaction.commit()
        itemID = item.id
    }
}

final class CollapsedDownloadRing: RootBottomSurface {
    private let button = RootBottomButton(frame: .zero)
    private let ring = RootBottomProgressRing(diameter: 24, lineWidth: 2.5, iconSize: 9.5)

    init() {
        super.init(content: button, showsSurface: true)
        button.capsuleHitArea = true
        button.accessibilityHint = String(localized: "Show the full download progress")
        ring.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(ring)
        NSLayoutConstraint.activate([
            ring.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            ring.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            button.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    func configure(_ selection: DownloadCapsuleSelection, accent: UIColor,
                   animated: Bool, expand: @escaping () -> Void) {
        ring.configure(item: selection.item, accent: accent, animated: animated)
        button.accessibilityLabel = selection.accessibilityLabel
        button.action = expand
    }
}
