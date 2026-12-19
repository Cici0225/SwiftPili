import Combine
import UIKit

extension Notification.Name {
    /// Posted when the user triggers the Refresh (`⌘R`) hardware keyboard shortcut.
    static let appKeyboardRefreshRequested = Notification.Name("SwiftPili.AppKeyboardRefreshRequested")

    /// Posted when the user triggers Open Search (`⌘K` / `⌘F`) so an active SearchView can focus its field.
    static let appKeyboardFocusSearchRequested = Notification.Name("SwiftPili.AppKeyboardFocusSearchRequested")
}

/// Hardware keyboard actions shared by the window and player controllers.
enum AppKeyboardAction: Equatable, Hashable, Sendable {
    case selectTab(Int)
    case openSearch
    case refreshCurrent
    case navigateBack
    case togglePlayPause
    case seekBackward
    case seekForward
    case toggleFullscreen
    case toggleDanmaku
    case toggleMute

    /// Unmodified single-key playback shortcuts that must never hijack text editing.
    var isSingleKeyPlaybackAction: Bool {
        switch self {
        case .togglePlayPause, .seekBackward, .seekForward,
             .toggleFullscreen, .toggleDanmaku, .toggleMute:
            true
        case .selectTab, .openSearch, .refreshCurrent, .navigateBack:
            false
        }
    }

    var isPlaybackAction: Bool {
        isSingleKeyPlaybackAction
    }

    var isNavigationAction: Bool {
        !isSingleKeyPlaybackAction
    }

    /// Maps 1-based hardware keyboard tab shortcut indices (`⌘1`–`⌘5`) to `AppTab`.
    static func tab(forShortcutIndex index: Int) -> AppTab? {
        switch index {
        case 1: .home
        case 2: .dynamics
        case 3: .live
        case 4: .mine
        case 5: .search
        default: nil
        }
    }

    /// Maps an `AppTab` back to its 1-based shortcut index (`1`–`5`).
    static func shortcutIndex(for tab: AppTab) -> Int {
        switch tab {
        case .home: 1
        case .dynamics: 2
        case .live: 3
        case .mine: 4
        case .search: 5
        }
    }

    /// Pure gating policy determining whether `action` may be dispatched given text-input and player state.
    static func shouldDispatch(
        _ action: AppKeyboardAction,
        isTextInputActive: Bool,
        hasActivePlayer: Bool = true
    ) -> Bool {
        if action.isSingleKeyPlaybackAction {
            return !isTextInputActive && hasActivePlayer
        }
        return true
    }
}

/// Main-actor command bus for playback.
/// Uses O(1) notification-tracked text-input state and avoids `@Observable` root scene invalidations
/// so keyboard animations, sheets, and detail transitions never drop frames on the main thread.
@MainActor
final class AppKeyboardCommandBus {
    static let shared = AppKeyboardCommandBus()

    let actions = PassthroughSubject<AppKeyboardAction, Never>()

    private let textInputActiveProvider: (@MainActor () -> Bool)?
    private nonisolated(unsafe) var textInputObserverTokens: [NSObjectProtocol] = []
    private(set) var activePlayerIDs: Set<UUID> = []
    private weak var activeTextInputResponder: AnyObject?

    init(
        textInputActiveProvider: (@MainActor () -> Bool)? = nil,
        observeSystemNotifications: Bool = true
    ) {
        self.textInputActiveProvider = textInputActiveProvider
        if observeSystemNotifications {
            startObservingTextInputNotifications()
        }
    }

    deinit {
        for token in textInputObserverTokens {
            NotificationCenter.default.removeObserver(token)
        }
        textInputObserverTokens.removeAll()
    }

    var hasActivePlayer: Bool {
        !activePlayerIDs.isEmpty
    }

    /// Returns `true` when any `UITextInput` / `UITextField` / `UITextView` / `UISearchBar` is first responder.
    var isTextInputActive: Bool {
        if let textInputActiveProvider {
            return textInputActiveProvider()
        }
        if let responder = activeTextInputResponder as? UIResponder, responder.isFirstResponder {
            return true
        }
        return false
    }

    /// Whether unmodified playback commands (`Space`, `←`, `→`, `F`, `D`, `M`) should be enabled.
    var allowsSingleKeyPlaybackShortcuts: Bool {
        hasActivePlayer && !isTextInputActive
    }

    func registerActivePlayer(_ id: UUID) {
        activePlayerIDs.insert(id)
    }

    func unregisterActivePlayer(_ id: UUID) {
        activePlayerIDs.remove(id)
    }

    func noteTextInputEnvironmentChanged() {
        if let responder = activeTextInputResponder as? UIResponder, !responder.isFirstResponder {
            activeTextInputResponder = nil
        }
    }

    @discardableResult
    func dispatch(_ action: AppKeyboardAction) -> Bool {
        guard AppKeyboardAction.shouldDispatch(
            action,
            isTextInputActive: isTextInputActive,
            hasActivePlayer: hasActivePlayer
        ) else {
            return false
        }
        actions.send(action)
        return true
    }

    // MARK: - First Responder Text Input Detection

    static func isTextInputResponder(_ responder: AnyObject?) -> Bool {
        guard let responder else { return false }
        if responder is UITextInput
            || responder is UITextField
            || responder is UITextView
            || responder is UISearchBar {
            return true
        }
        if let view = responder as? UIView {
            var ancestor = view.superview
            while let current = ancestor {
                if current is UITextField
                    || current is UITextView
                    || current is UISearchBar {
                    return true
                }
                ancestor = current.superview
            }
        }
        return false
    }

    static func hasActiveTextInputResponder(in windows: [UIWindow]? = nil) -> Bool {
        if let responder = shared.activeTextInputResponder as? UIResponder, responder.isFirstResponder {
            return true
        }
        return false
    }

    private func startObservingTextInputNotifications() {
        let center = NotificationCenter.default
        let beginNames: [Notification.Name] = [
            UITextField.textDidBeginEditingNotification,
            UITextView.textDidBeginEditingNotification,
        ]
        for name in beginNames {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                nonisolated(unsafe) let obj = notification.object as AnyObject?
                MainActor.assumeIsolated {
                    self?.activeTextInputResponder = obj
                }
            }
            textInputObserverTokens.append(token)
        }
        let endNames: [Notification.Name] = [
            UITextField.textDidEndEditingNotification,
            UITextView.textDidEndEditingNotification,
        ]
        for name in endNames {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                nonisolated(unsafe) let obj = notification.object as AnyObject?
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.activeTextInputResponder === obj {
                        self.activeTextInputResponder = nil
                    }
                }
            }
            textInputObserverTokens.append(token)
        }
        let hideToken = center.addObserver(
            forName: UIResponder.keyboardDidHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.noteTextInputEnvironmentChanged()
            }
        }
        textInputObserverTokens.append(hideToken)
    }
}

@MainActor
final class AppKeyboardCommandController: UIViewController {
    private let session: AppSceneSession

    init(session: AppSceneSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private struct Binding {
        let title: String
        let input: String
        let modifiers: UIKeyModifierFlags
        let action: AppKeyboardAction

        init(_ title: String, _ input: String, _ modifiers: UIKeyModifierFlags, _ action: AppKeyboardAction) {
            self.title = title
            self.input = input
            self.modifiers = modifiers
            self.action = action
        }

        @MainActor
        var command: UIKeyCommand {
            UIKeyCommand(title: title, image: nil, action: #selector(AppKeyboardCommandController.performCommand(_:)),
                         input: input, modifierFlags: modifiers, propertyList: "\(input)|\(modifiers.rawValue)")
        }
    }

    private static let bindings = [
        Binding(String(localized: "Home"), "1", .command, .selectTab(1)),
        Binding(String(localized: "Moments"), "2", .command, .selectTab(2)),
        Binding(String(localized: "Live"), "3", .command, .selectTab(3)),
        Binding(String(localized: "Mine"), "4", .command, .selectTab(4)),
        Binding(String(localized: "Search"), "5", .command, .selectTab(5)),
        Binding(String(localized: "Open Search"), "k", .command, .openSearch),
        Binding(String(localized: "Find"), "f", .command, .openSearch),
        Binding(String(localized: "Refresh"), "r", .command, .refreshCurrent),
        Binding(String(localized: "Back"), "[", .command, .navigateBack),
        Binding(String(localized: "Play / Pause"), "p", [.command, .shift], .togglePlayPause),
        Binding(String(localized: "Rewind 10s"), UIKeyCommand.inputLeftArrow, .command, .seekBackward),
        Binding(String(localized: "Forward 10s"), UIKeyCommand.inputRightArrow, .command, .seekForward),
        Binding(String(localized: "Toggle Fullscreen"), "f", [.command, .shift], .toggleFullscreen),
        Binding(String(localized: "Toggle Danmaku"), "d", [.command, .shift], .toggleDanmaku),
        Binding(String(localized: "Mute / Unmute"), "m", [.command, .shift], .toggleMute),
    ]

    override var canBecomeFirstResponder: Bool { true }

    private var hasFocus: Bool {
        guard let window = viewIfLoaded?.window, window.isKeyWindow else { return false }
        return window.windowScene?.activationState == .foregroundActive
    }

    override var keyCommands: [UIKeyCommand]? {
        guard hasFocus else { return nil }
        let playback = AppKeyboardCommandBus.shared.allowsSingleKeyPlaybackShortcuts
        return Self.bindings.filter { playback || $0.action.isNavigationAction }.map { $0.command }
    }

    #if canImport(UIKit, _version: 9127.0.85)
    @available(iOS 27.1, *)
    override var childForPreferredVerticalBarBehavior: UIViewController? { children.first }
    #endif

    override var childForStatusBarHidden: UIViewController? { children.first }
    override var childForStatusBarStyle: UIViewController? { children.first }
    override var childForHomeIndicatorAutoHidden: UIViewController? { children.first }

    static func installMenus(in builder: UIMenuBuilder) {
        guard builder.system == UIMenuSystem.main else { return }
        func insert(_ title: String, id: String, playback: Bool) {
            let identifier = UIMenu.Identifier(id)
            guard builder.menu(for: identifier) == nil else { return }
            let commands = bindings.filter { $0.action.isPlaybackAction == playback }.map { $0.command }
            builder.insertChild(UIMenu(title: title, identifier: identifier, children: commands),
                                atEndOfMenu: .root)
        }
        insert(String(localized: "Navigation"), id: "SwiftPili.navigation", playback: false)
        insert(String(localized: "Playback"), id: "SwiftPili.playback", playback: true)
    }

    private func enabledAction(for sender: Any?) -> AppKeyboardAction? {
        guard hasFocus, let command = sender as? UIKeyCommand,
              let binding = Self.bindings.first(where: {
                  $0.input == command.input && $0.modifiers == command.modifierFlags
              }) else { return nil }
        if binding.action.isPlaybackAction && !AppKeyboardCommandBus.shared.allowsSingleKeyPlaybackShortcuts {
            return nil
        }
        return binding.action
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(performCommand(_:)) {
            return enabledAction(for: sender) != nil
        }
        return super.canPerformAction(action, withSender: sender)
    }

    @objc private func performCommand(_ sender: UIKeyCommand) {
        guard let action = enabledAction(for: sender) else { return }
        if action.isNavigationAction {
            session.handleNavigationCommand(action)
        } else {
            AppKeyboardCommandBus.shared.dispatch(action)
        }
    }
}
