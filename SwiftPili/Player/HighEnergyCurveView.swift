import UIKit

struct HighEnergyCurveShape {
    struct PeakMarker: Equatable, Sendable {
        let index: Int
        let fraction: CGFloat
        let value: CGFloat
    }

    let points: [CGFloat]

    var peakMarker: PeakMarker? {
        guard points.count >= 2 else { return nil }
        var best: PeakMarker?
        for (index, raw) in points.enumerated() where raw.isFinite && raw >= 0.8 {
            let value = min(raw, 1)
            if let best, best.value >= value { continue }
            best = PeakMarker(index: index, fraction: CGFloat(index) / CGFloat(points.count - 1), value: value)
        }
        return best
    }

    func stroke(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        guard points.count >= 2, rect.width > 0, rect.height > 0,
              rect.minX.isFinite, rect.maxX.isFinite, rect.minY.isFinite, rect.maxY.isFinite else { return path }
        let step = rect.width / CGFloat(points.count - 1)
        func point(_ index: Int) -> CGPoint {
            let raw = points[index]
            let value = raw.isFinite ? min(max(raw, 0), 1) : 0
            return CGPoint(x: rect.minX + CGFloat(index) * step, y: rect.maxY - value * rect.height)
        }
        var current = point(0)
        path.move(to: current)
        for index in 1..<points.count {
            let next = point(index)
            if points.count > 2 {
                let mid = CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
                if index == 1 { path.addLine(to: mid) }
                else { path.addQuadCurve(to: mid, control: current) }
            }
            current = next
        }
        path.addLine(to: current)
        return path
    }

    func fill(in rect: CGRect, stroke: CGPath) -> CGPath {
        guard !stroke.isEmpty, let path = stroke.mutableCopy() else { return stroke }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

@MainActor
final class HighEnergyCurveView: UIView {
    private let fill = CAGradientLayer()
    private let maskLayer = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let highlight = CAShapeLayer()
    private let stem = CALayer()
    private let dot = CALayer()
    private var shape = HighEnergyCurveShape(points: [])
    private var peak: HighEnergyCurveShape.PeakMarker?
    private var drawnSize: CGSize?
    private var playedWidth: CGFloat = 0
    private var showsStroke = false
    private var accent: UIColor = .white

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        fill.startPoint = CGPoint(x: 0, y: 0.5)
        fill.endPoint = CGPoint(x: 1, y: 0.5)
        fill.mask = maskLayer
        outline.fillColor = nil
        outline.strokeColor = UIColor.black.withAlphaComponent(0.42).cgColor
        outline.lineWidth = 1.8
        highlight.fillColor = nil
        highlight.strokeColor = UIColor.white.withAlphaComponent(0.68).cgColor
        highlight.lineWidth = 0.8
        dot.cornerRadius = 2.5
        dot.borderWidth = 1
        dot.borderColor = UIColor.white.cgColor
        dot.shadowOpacity = 0.55
        dot.shadowRadius = 1.5
        dot.shadowOffset = .zero
        for item in [fill, outline, highlight, stem, dot] { layer.addSublayer(item) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(points: [CGFloat], playedWidth: CGFloat, showsStroke: Bool, accent: UIColor) {
        if shape.points != points {
            shape = HighEnergyCurveShape(points: points)
            peak = shape.peakMarker
            drawnSize = nil
        }
        self.playedWidth = playedWidth.isFinite ? max(0, playedWidth) : 0
        self.showsStroke = showsStroke
        self.accent = accent
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let rect = CGRect(origin: .zero, size: bounds.size)
        let scale = max(1, traitCollection.displayScale)
        for item in [maskLayer, outline, highlight] where item.contentsScale != scale {
            item.contentsScale = scale
        }
        if drawnSize != rect.size {
            drawnSize = rect.size
            let path = shape.stroke(in: rect)
            for item in [fill, maskLayer, outline, highlight] { item.frame = rect }
            maskLayer.path = shape.fill(in: rect, stroke: path)
            outline.path = path
            highlight.path = path
        }
        outline.isHidden = !showsStroke
        highlight.isHidden = !showsStroke
        // Coincident stops give a hard playback boundary without rebuilding the curve during scrubs.
        let fraction = rect.width > 0 ? min(playedWidth / rect.width, 1) : 0
        let progress = NSNumber(value: Double(fraction))
        let tint = accent.resolvedColor(with: traitCollection)
        let played = tint.withAlphaComponent(tint.cgColor.alpha * 0.62).cgColor
        let unplayed = UIColor.white.withAlphaComponent(0.28).cgColor
        // At either endpoint the opposite color has no area, even on a subpixel edge.
        let left = fraction == 0 ? unplayed : played
        let right = fraction == 1 ? played : unplayed
        fill.colors = [left, left, right, right]
        fill.locations = [0, progress, progress, 1]
        let hideMarker = peak == nil || rect.width <= 1 || rect.height <= 0
        stem.isHidden = hideMarker
        dot.isHidden = hideMarker
        guard let peak, !hideMarker else { return }
        let inset = min(3, rect.width / 2)
        let x = min(max(peak.fraction * rect.width, inset), rect.width - inset)
        let y = max(2, rect.height * (1 - peak.value))
        let reached = x <= playedWidth
        stem.frame = CGRect(x: x - 0.75, y: y, width: 1.5, height: max(2, rect.height - y))
        stem.backgroundColor = reached ? tint.withAlphaComponent(tint.cgColor.alpha * 0.92).cgColor
                                       : UIColor.white.withAlphaComponent(0.72).cgColor
        dot.frame = CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5)
        dot.backgroundColor = tint.cgColor
    }
}
