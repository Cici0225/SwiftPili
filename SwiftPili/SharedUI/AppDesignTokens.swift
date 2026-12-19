import SwiftUI

enum AppRadius {
    static let badge: CGFloat = 4
    static let thumbnail: CGFloat = 8
    static let control: CGFloat = 10
    static let card: CGFloat = 12
    static let featuredCard: CGFloat = 16
    static let panel: CGFloat = 20
}

enum AppSpacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24

    // Semantic proximity-driven rhythm tokens
    static let micro: CGFloat = 4
    static let tight: CGFloat = 6
    static let element: CGFloat = 8
    static let column: CGFloat = 12
    static let inset: CGFloat = 16
    static let row: CGFloat = 20
    static let mediumInset: CGFloat = 20
    static let wideInset: CGFloat = 24
    static let heroToFeed: CGFloat = 24
    static let compactRow: CGFloat = 12
    static let block: CGFloat = 12
    static let section: CGFloat = 24
}

enum AppFill {
    static var card: Color {
        Color(.secondarySystemGroupedBackground)
    }
    static var inset: Color { Color(.tertiarySystemFill) }
    static var nested: Color { Color(.quaternarySystemFill) }
}

enum AppStroke {
    static let hairlineWidth: CGFloat = 0.5

    static func cardBorder(for traits: UITraitCollection) -> UIColor {
        if traits.accessibilityContrast == .high {
            return UIColor.label.resolvedColor(with: traits).withAlphaComponent(0.35)
        }
        let scheme: ColorScheme = traits.userInterfaceStyle == .dark ? .dark : .light
        return UIColor(cardBorder(for: scheme)).resolvedColor(with: traits)
    }

    static func cardBorder(for colorScheme: ColorScheme, surface: AppSurface = .standard) -> Color {
        switch surface {
        case .cinematic:
            Color.white.opacity(0.10)
        case .standard:
            colorScheme == .dark
                ? Color.white.opacity(0.09)
                : Color.primary.opacity(0.07)
        }
    }

    static func chipBorder(
        isSelected: Bool,
        tint: Color,
        colorScheme: ColorScheme,
        reduceTransparency: Bool = false
    ) -> Color {
        if isSelected {
            return tint.opacity(reduceTransparency ? 0.48 : (colorScheme == .dark ? 0.42 : 0.34))
        }
        return colorScheme == .dark
            ? Color.white.opacity(reduceTransparency ? 0.16 : 0.10)
            : Color.primary.opacity(reduceTransparency ? 0.14 : 0.08)
    }

    static func glassBorder(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color.primary.opacity(0.10)
    }
}

enum AppDivider {
    case subtle, standard, strong

    var color: UIColor {
        let opacity: CGFloat = switch self {
        case .subtle: 0.24
        case .standard: 0.40
        case .strong: 0.55
        }
        return UIColor { traits in
            let base = UIColor.separator.resolvedColor(with: traits)
            return base.withAlphaComponent(traits.accessibilityContrast == .high ? max(0.65, opacity) : opacity)
        }
    }

    static func thickness(_ traits: UITraitCollection) -> CGFloat {
        traits.displayScale > 0 ? 1 / traits.displayScale : AppStroke.hairlineWidth
    }

    /// Update when a window moves between displays with different pixel densities.
    @MainActor static func constraint(for line: UIView, vertical: Bool = false) -> NSLayoutConstraint {
        let dimension = vertical ? line.widthAnchor : line.heightAnchor
        let constraint = dimension.constraint(equalToConstant: thickness(line.traitCollection))
        line.registerForTraitChanges([UITraitDisplayScale.self]) { [weak constraint] (view: UIView, _) in
            constraint?.constant = thickness(view.traitCollection)
        }
        return constraint
    }
}
