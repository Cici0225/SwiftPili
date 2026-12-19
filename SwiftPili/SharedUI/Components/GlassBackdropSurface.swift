import UIKit

/// Safe background leaf for iOS 26+ `UIGlassEffect` / `cornerConfiguration` and iOS 18 blur fallbacks.
///
/// The internal `UIVisualEffectView` owns zero subviews and never participates in Auto Layout
/// against content views. Its frame is synchronized inside `UIView.performWithoutAnimation`
/// only when `bounds` changes, preventing the recursive layout / additive-animation loop
/// (`0x8BADF00D` watchdog hang) seen on iOS 26/27 when Auto Layout subviews are constrained
/// inside a `UIGlassEffect` view's `contentView` during window rotation or keyboard transitions.
@MainActor
final class GlassBackdropSurface: UIView {
    enum Shape: Equatable {
        case capsule
        case fixed(CGFloat)
    }

    struct Style: Equatable {
        var shape: Shape = .capsule
        var interactive: Bool = false
        var reduceTransparency: Bool = false
        var fallbackBlur: UIBlurEffect.Style = .systemMaterial
        var reducedBackground: UIColor = .secondarySystemBackground
        var fallbackBorderWidth: CGFloat = 0
        var fallbackBorderColor: UIColor? = nil
    }

    private let effectView = UIVisualEffectView(effect: nil)
    private var appliedStyle: Style?
    private var lastLaidOutBounds: CGRect = .zero
    private var lastAppliedShape: Shape?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
        clipsToBounds = false

        effectView.isUserInteractionEnabled = false
        effectView.translatesAutoresizingMaskIntoConstraints = true
        effectView.autoresizingMask = []
        effectView.layer.cornerCurve = .continuous
        addSubview(effectView)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (surface: GlassBackdropSurface, _) in
            surface.updateBorderColor()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(_ style: Style) {
        guard appliedStyle != style else { return }
        appliedStyle = style
        lastAppliedShape = nil
        if #available(iOS 26.0, *) {
            switch style.shape {
            case .capsule:
                effectView.cornerConfiguration = .capsule()
            case .fixed(let radius):
                effectView.cornerConfiguration = .corners(radius: .fixed(radius))
            }
            if style.reduceTransparency {
                effectView.effect = nil
                effectView.clipsToBounds = true
                effectView.backgroundColor = style.reducedBackground
                effectView.layer.borderWidth = style.fallbackBorderWidth
            } else {
                let needsNewGlass: Bool
                if let existing = effectView.effect as? UIGlassEffect {
                    needsNewGlass = existing.isInteractive != style.interactive
                } else {
                    needsNewGlass = true
                }
                if needsNewGlass {
                    let glass = UIGlassEffect(style: .regular)
                    glass.isInteractive = style.interactive
                    effectView.effect = glass
                }
                effectView.clipsToBounds = false
                effectView.backgroundColor = .clear
                effectView.layer.borderWidth = 0
            }
        } else {
            effectView.clipsToBounds = true
            if style.reduceTransparency {
                effectView.effect = nil
                effectView.backgroundColor = style.reducedBackground
            } else {
                effectView.effect = UIBlurEffect(style: style.fallbackBlur)
                effectView.backgroundColor = .clear
            }
            effectView.layer.borderWidth = style.fallbackBorderWidth
        }
        updateBorderColor()
        if !bounds.isEmpty {
            syncEffectGeometry(force: true)
        }
    }

    /// Convenience for manual-frame hosts (e.g. `layoutSubviews`) that want zero-animation bounds tracking.
    func syncFrame(to target: CGRect) {
        if frame != target {
            UIView.performWithoutAnimation {
                frame = target
            }
        }
        syncEffectGeometry(force: false)
    }

    private func updateBorderColor() {
        guard let color = appliedStyle?.fallbackBorderColor else {
            effectView.layer.borderColor = nil
            return
        }
        effectView.layer.borderColor = color.resolvedColor(with: traitCollection).cgColor
    }

    private func syncEffectGeometry(force: Bool) {
        let currentBounds = bounds
        let currentShape = appliedStyle?.shape
        guard force || currentBounds != lastLaidOutBounds || currentShape != lastAppliedShape else { return }
        lastLaidOutBounds = currentBounds
        lastAppliedShape = currentShape
        UIView.performWithoutAnimation {
            if effectView.frame != currentBounds {
                effectView.frame = currentBounds
            }
            if #unavailable(iOS 26.0), let shape = currentShape {
                switch shape {
                case .capsule:
                    effectView.layer.cornerRadius = min(currentBounds.width, currentBounds.height) / 2
                case .fixed(let radius):
                    effectView.layer.cornerRadius = radius
                }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncEffectGeometry(force: false)
    }
}
