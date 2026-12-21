import UIKit

@MainActor
final class MyBangumiCell: UIKitPosterCardCell {
	static let reuseID = "MyBangumiCell"
	override var textTrailingInset: CGFloat { AppSpacing.xl }
	let menuButton = ContentActionButton(type: .custom)
	let openButton = UIButton(type: .custom)
	private let progress = UILabel()
	private var item: MyBangumiViewModel.Item?
	private var onOpen: (() -> Void)?
	private var renderedWidth: CGFloat = 0

	override init(frame: CGRect) {
		super.init(frame: frame)
		isAccessibilityElement = false
		progress.translatesAutoresizingMaskIntoConstraints = false
		progress.textColor = .white
		progress.adjustsFontForContentSizeCategory = true
		progress.isAccessibilityElement = false
		coverBox.addSubview(progress)
		openButton.addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .primaryActionTriggered)
		openButton.configurationUpdateHandler = { [weak self] button in
			self?.coverBox.alpha = button.isHighlighted ? 0.82 : 1
		}
		menuButton.setImage(NavigationButtonStyle.moreImage, for: .normal)
		menuButton.contentHorizontalAlignment = .trailing
		menuButton.tintColor = .secondaryLabel
		menuButton.showsMenuAsPrimaryAction = true
		menuButton.accessibilityLabel = String(localized: "Follow Status")
		for button in [openButton, menuButton] {
			button.translatesAutoresizingMaskIntoConstraints = false
			contentView.addSubview(button)
		}
		NSLayoutConstraint.activate([
			progress.leadingAnchor.constraint(equalTo: coverBox.leadingAnchor, constant: AppSpacing.s),
			progress.trailingAnchor.constraint(equalTo: coverBox.trailingAnchor, constant: -AppSpacing.s),
			progress.bottomAnchor.constraint(equalTo: coverBox.bottomAnchor, constant: -AppSpacing.s),
			openButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			openButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			openButton.topAnchor.constraint(equalTo: contentView.topAnchor),
			openButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
			menuButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			menuButton.topAnchor.constraint(equalTo: coverBox.bottomAnchor, constant: -AppSpacing.tight),
			menuButton.widthAnchor.constraint(equalToConstant: NavigationButtonStyle.hitSize),
			menuButton.heightAnchor.constraint(equalToConstant: NavigationButtonStyle.hitSize),
		])
		accessibilityElements = [openButton, menuButton]
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func prepareForReuse() {
		super.prepareForReuse()
		item = nil
		onOpen = nil
		menuButton.menu = nil
		openButton.accessibilityLabel = nil
	}

	func configure(_ item: MyBangumiViewModel.Item, menu: UIMenu, onOpen: @escaping () -> Void) {
		self.item = item
		self.onOpen = onOpen
		menuButton.menu = menu
		menuButton.accessibilityValue = item.followStatus.flatMap(BangumiFollowStatus.init(rawValue:))?.label
		render(item, width: bounds.width)
	}

	override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
		super.apply(layoutAttributes)
		if let item, renderedWidth != layoutAttributes.size.width {
			render(item, width: layoutAttributes.size.width)
		}
	}

	private func render(_ item: MyBangumiViewModel.Item, width: CGFloat) {
		renderedWidth = width
		let started = item.progressText?.isEmpty == false
		progress.text = started ? item.progressText : nil
		progress.isHidden = !started
		progress.font = UIKitFeedFont.font(for: .overlayBadge, weight: .semibold, traitCollection: traitCollection)
		coverBox.configureStyle(cornerRadius: VideoCardMetrics.posterRadius,
								scrim: started ? .cardBottom : .none, showsBorder: true)
		let episode = item.newEpShow?.isEmpty == false ? item.newEpShow : nil
		let meta = episode ?? (started ? nil : String(localized: "Not started"))
		super.configure(.init(title: item.title ?? "", meta: meta, coverURL: item.cover?.httpsURL ?? "",
							  badge: item.badge, cardWidth: width))
		openButton.accessibilityLabel = [accessibilityLabel, progress.text]
			.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
	}
}
