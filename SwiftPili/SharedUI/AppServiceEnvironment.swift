import SwiftData
import SwiftUI
import UIKit

/// A value snapshot per window. Child routes can override links and appearance locally.
@MainActor
struct AppServiceEnvironment {
    var appSceneID: UUID?
    var appNoticeCenter: AppNoticeCenter?
    var authManager = AuthManager.shared
    var accountManager = AccountManager.shared
    var accentStore = AccentStore.shared
    var blocklistManager = BlocklistManager.shared
    var downloadManager = DownloadManager.shared
    var contentLinkContext: ContentLinkContext?
    var contentLinkDefersToParent = false
    var appSurface: AppSurface = .standard
    var openURL = OpenURLAction { _ in .systemAction }
    var isEnabled = true
    var scenePhase: ScenePhase = .active
    var locale = Locale.current
    var colorScheme: ColorScheme = .light
    var displayScale: CGFloat = 1
    var horizontalSizeClass: UserInterfaceSizeClass?
    var verticalSizeClass: UserInterfaceSizeClass?
    var dynamicTypeSize: DynamicTypeSize = .large
    var layoutDirection: LayoutDirection = .leftToRight
    var effectiveReduceTransparency = UIAccessibility.isReduceTransparencyEnabled
    var effectiveReduceMotion = UIAccessibility.isReduceMotionEnabled
    var effectiveColorSchemeContrast: ColorSchemeContrast = UIAccessibility.isDarkerSystemColorsEnabled ? .increased : .standard
    var accessibilityEnabled = UIAccessibility.isVoiceOverRunning

    private var context: ModelContext?
    var modelContext: ModelContext {
        get {
            guard let context else { preconditionFailure("A data-backed route requires a model context") }
            return context
        }
        set { context = newValue }
    }

    init() {}

    // Legacy SwiftUI comment presentations supply their own traits and URL handler.
    init(comments values: EnvironmentValues) {
        colorScheme = values.colorScheme
        dynamicTypeSize = values.dynamicTypeSize
        horizontalSizeClass = values.horizontalSizeClass
        appSurface = values.appSurface
        layoutDirection = values.layoutDirection
        displayScale = values.displayScale
        locale = values.locale
        openURL = values.openURL
        effectiveReduceMotion = values.accessibilityReduceMotion || UIAccessibility.isReduceMotionEnabled
        effectiveReduceTransparency = values.accessibilityReduceTransparency || UIAccessibility.isReduceTransparencyEnabled
    }

    func resolve(_ color: Color) -> UIColor {
        var traits = EnvironmentValues()
        traits.colorScheme = colorScheme
        traits.displayScale = displayScale
        traits.dynamicTypeSize = dynamicTypeSize
        traits.layoutDirection = layoutDirection
        traits.locale = locale
        return UIColor(cgColor: color.resolve(in: traits).cgColor)
    }

    mutating func applyUIKitTraits(_ traits: UITraitCollection) {
        colorScheme = traits.userInterfaceStyle == .dark ? .dark : .light
        displayScale = traits.displayScale > 0 ? traits.displayScale : UIScreen.main.scale
        horizontalSizeClass = traits.horizontalSizeClass == .regular ? .regular : .compact
        verticalSizeClass = traits.verticalSizeClass == .regular ? .regular : .compact
        dynamicTypeSize = DynamicTypeSize(traits.preferredContentSizeCategory) ?? .large
        layoutDirection = traits.layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
        effectiveReduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        effectiveReduceMotion = UIAccessibility.isReduceMotionEnabled
        effectiveColorSchemeContrast = (traits.accessibilityContrast == .high || UIAccessibility.isDarkerSystemColorsEnabled)
            ? .increased : .standard
    }
}
