import Kingfisher
import UIKit

@MainActor
final class NativeSidebarProfile {
    private weak var tabs: UITabBarController?
    private var binding: Binding?

    init() {}

    func update(on tabs: UITabBarController, selectMine: @escaping () -> Void) {
        if self.tabs !== tabs { detach() }
        self.tabs = tabs
        let binding = self.binding ?? Binding()
        self.binding = binding
        let account = AccountManager.shared.activeAccount
        binding.title = account?.name ?? String(localized: "Log In")
        binding.url = account?.avatarURL
        binding.selectMine = selectMine
        for button in binding.buttons.allObjects { binding.configure(button) }
        if (tabs.sidebar.headerContentConfiguration as? Header)?.binding !== binding {
            tabs.sidebar.headerContentConfiguration = Header(binding: binding)
        }
    }

    func detach() {
        guard let binding else { return }
        binding.selectMine = nil
        for button in binding.buttons.allObjects { button.reset() }
        if (tabs?.sidebar.headerContentConfiguration as? Header)?.binding === binding {
            tabs?.sidebar.headerContentConfiguration = nil
        }
        self.binding = nil
        tabs = nil
    }

    @MainActor
    private final class Binding {
        let buttons = NSHashTable<NavigationProfileButton>.weakObjects()
        var title = ""
        var url: String?
        var selectMine: (() -> Void)?

        func configure(_ button: NavigationProfileButton) {
            button.configure(title: title, url: url) { [weak self] in self?.selectMine?() }
        }
    }

    private struct Header: UIContentConfiguration {
        weak var binding: Binding?

        @MainActor func makeContentView() -> UIView & UIContentView { Content(self) }
        nonisolated func updated(for state: any UIConfigurationState) -> Self { self }
    }

    private final class Content: UIStackView, UIContentView {
        private let button = NavigationProfileButton(.sidebar)
        private var header: Header

        var configuration: any UIContentConfiguration {
            get { header }
            set {
                guard let next = newValue as? Header else { return }
                header.binding?.buttons.remove(button)
                header = next
                applyHeader()
            }
        }

        init(_ header: Header) {
            self.header = header
            super.init(frame: .zero)
            addArrangedSubview(button)
            applyHeader()
        }

        @available(*, unavailable)
        required init(coder: NSCoder) { fatalError() }

        private func applyHeader() {
            guard let binding = header.binding else { button.reset(); return }
            binding.buttons.add(button)
            binding.configure(button)
        }
    }
}

final class NavigationProfileButton: UIButton {
    enum Placement { case sidebar, chat }
    private let placement: Placement
    private let avatar = UIImageView()
    private let name = UILabel()
    private var source: String?
    private var request: UIKitCoverPipeline.CoverRequest?
    private var loadGeneration: UInt64 = 0
    private var onTap: (() -> Void)?
    private var diameter: CGFloat { placement == .sidebar ? 56 : 30 }

    init(_ placement: Placement) {
        self.placement = placement
        super.init(frame: .zero)
        accessibilityTraits.insert(.button)
        avatar.clipsToBounds = true
        avatar.layer.cornerRadius = diameter / 2
        avatar.isAccessibilityElement = false
        addSubview(avatar)
        if placement == .sidebar {
            name.lineBreakMode = .byTruncatingTail
            name.isAccessibilityElement = false
            addSubview(name)
            updateFont()
        }
        addTarget(self, action: #selector(open), for: .touchUpInside)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self,
                                 UITraitPreferredContentSizeCategory.self, UITraitLayoutDirection.self]) {
            (button: NavigationProfileButton, _) in
            button.updateFont()
            button.updateAvatar()
            button.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, url: String?, onTap: @escaping () -> Void) {
        self.onTap = onTap
        source = url?.trimmingCharacters(in: .whitespacesAndNewlines)
        name.text = title
        accessibilityLabel = title
        isEnabled = true
        updateAvatar()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    @objc private func open() { onTap?() }

    private func updateFont() {
        guard placement == .sidebar else { return }
        name.font = UIKitFeedFont.systemFont(textStyle: .title3, weight: .semibold, traitCollection: traitCollection)
        invalidateIntrinsicContentSize()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateAvatar()
    }

    private func updateAvatar() {
        let next = UIKitCoverPipeline.avatarRequest(urlString: source, pointSize: diameter,
                                                    scale: traitCollection.displayScale)
        let remote = next.url != nil
        avatar.layer.borderWidth = remote ? 0.5 : 0
        avatar.layer.borderColor = UIColor.label.withAlphaComponent(placement == .sidebar ? 0.17 : 0.1)
            .resolvedColor(with: traitCollection).cgColor
        avatar.backgroundColor = remote ? .secondarySystemBackground : .clear
        guard request != next || window == nil else { return }
        if request != nil {
            loadGeneration &+= 1
            avatar.kf.cancelDownloadTask()
            avatar.kf.setImage(with: nil as URL?)
            request = nil
        }
        avatar.tintColor = placement == .sidebar ? .secondaryLabel : nil
        let fallback = UIImage(systemName: placement == .sidebar ? "person.crop.circle.fill" : "person.circle.fill")
        guard window != nil, remote else {
            avatar.contentMode = .scaleAspectFit
            avatar.image = fallback
            return
        }
        loadGeneration &+= 1
        let generation = loadGeneration
        UIKitCoverPipeline.apply(to: avatar, request: next, activeRequest: &request, setsDefaultBackground: false) {
            [weak self] state in
            guard case .failed = state, let self, self.loadGeneration == generation else { return }
            self.avatar.image = fallback
            self.avatar.contentMode = .scaleAspectFit
        }
    }

    func reset() {
        onTap = nil
        isEnabled = false
        source = nil
        accessibilityLabel = nil
        name.text = nil
        updateAvatar()
    }

    override var intrinsicContentSize: CGSize {
        if placement == .chat { return CGSize(width: 44, height: 44) }
        return CGSize(width: diameter + 12 + name.intrinsicContentSize.width,
                      height: max(diameter, ceil(name.font.lineHeight)) + 16)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if placement == .chat {
            let size: CGFloat = source?.isEmpty == false ? diameter : 22
            avatar.frame = CGRect(x: bounds.midX - size / 2, y: bounds.midY - size / 2, width: size, height: size)
            return
        }
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        avatar.frame = CGRect(x: rtl ? bounds.width - diameter : 0, y: bounds.midY - diameter / 2,
                              width: diameter, height: diameter)
        name.frame = CGRect(x: rtl ? 0 : diameter + 12, y: 0,
                            width: max(0, bounds.width - diameter - 12), height: bounds.height)
    }
}
