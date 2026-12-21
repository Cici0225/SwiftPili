import UIKit

@MainActor
final class DuoCoverActionRailView: UIView {
	private let stack = UIStackView()
	private var currentButtons: [UIView] = []

	override init(frame: CGRect) {
		super.init(frame: frame)
		backgroundColor = .clear
		stack.axis = .vertical
		stack.alignment = .fill
		stack.distribution = .fillEqually
		stack.spacing = 6
		addSubview(stack)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	func setButtons(_ buttons: [UIView]) {
		guard buttons.count != currentButtons.count
			|| zip(buttons, currentButtons).contains(where: { $0 !== $1 }) else { return }
		for view in currentButtons {
			stack.removeArrangedSubview(view)
			view.removeFromSuperview()
		}
		currentButtons = buttons
		for view in buttons {
			stack.addArrangedSubview(view)
		}
		setNeedsLayout()
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		let visibleCount = currentButtons.filter { !$0.isHidden }.count
		guard bounds.width > 0, bounds.height > 0, visibleCount > 0 else {
			stack.frame = .zero
			return
		}
		let idealItemHeight: CGFloat = 58
		let idealHeight = CGFloat(visibleCount) * idealItemHeight + CGFloat(max(0, visibleCount - 1)) * stack.spacing
		let height = min(bounds.height, idealHeight)
		let y = max(0, ((bounds.height - height) * 0.42).rounded())
		stack.frame = CGRect(x: 2, y: y, width: max(0, bounds.width - 4), height: height)
	}

	static func railFrame(in host: UIView, safeArea: UIEdgeInsets) -> CGRect {
		let rtl = host.effectiveUserInterfaceLayoutDirection == .rightToLeft
		let railWidth = rtl ? max(0, safeArea.left) : max(0, safeArea.right)
		guard railWidth > 0, host.bounds.width > railWidth else { return .zero }
		let top = max(VideoDetailLayoutMetrics.panelClearance(in: host), 148)
		let bottom = max(safeArea.bottom + 12, 34)
		let height = max(0, host.bounds.height - top - bottom)
		let x = rtl ? host.bounds.minX : host.bounds.maxX - railWidth
		return CGRect(x: x, y: top, width: railWidth, height: height)
	}
}

@MainActor
final class VideoCoverActionRailView: UIView {
	private let rail = DuoCoverActionRailView()
	private let likePill = TripleComboPillControl()
	private let dislikePill = DetailActionPillControl()
	private let coinPill = DetailActionPillControl()
	private let favPill = DetailActionPillControl()
	private let sharePill = DetailActionPillControl()
	private let watchPill = DetailActionPillControl()

	private var currentModel: UIKitVideoCreatorActionsCell.Model?
	private var actions: UIKitVideoDetailActions?
	private var onCoinTap: ((UIView?) -> Void)?
	private var onShareTap: (() -> Void)?
	private var isPreviewingTripleCharge = false

	var coinAnchorView: UIView { coinPill }

	override init(frame: CGRect) {
		super.init(frame: frame)
		addSubview(rail)
		rail.setButtons([likePill, dislikePill, coinPill, favPill, sharePill, watchPill])
		for button in [dislikePill, coinPill, favPill, sharePill, watchPill] {
			button.setHorizontalPill(false)
		}
		likePill.setHorizontalPill(false)
		likePill.onTap = { [weak self] in self?.actions?.onToggleLike() }
		likePill.onTripleCombo = { [weak self] in self?.actions?.onTripleCombo() }
		likePill.onHoldProgressChanged = { [weak self] progress in
			self?.applyTripleChargePreview(progress: progress)
		}
		dislikePill.addAction(UIAction { [weak self] _ in
			self?.actions?.onToggleDislike?()
		}, for: .touchUpInside)
		coinPill.addAction(UIAction { [weak self] _ in
			guard let self else { return }
			self.onCoinTap?(self.coinPill)
		}, for: .touchUpInside)
		favPill.addAction(UIAction { [weak self] _ in
			self?.actions?.onPresentFavorite()
		}, for: .touchUpInside)
		let favHold = UILongPressGestureRecognizer(target: self, action: #selector(handleFavoriteLongPress(_:)))
		favHold.minimumPressDuration = 0.45
		favPill.addGestureRecognizer(favHold)
		sharePill.accessibilityIdentifier = "videoDetail.sideRail.share"
		sharePill.addAction(UIAction { [weak self] _ in
			UIImpactFeedbackGenerator(style: .light).impactOccurred()
			self?.onShareTap?()
		}, for: .touchUpInside)
		watchPill.addAction(UIAction { [weak self] _ in
			self?.actions?.onToggleWatchLater()
		}, for: .touchUpInside)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func layoutSubviews() {
		super.layoutSubviews()
		rail.frame = bounds
	}

	func configure(
		model: UIKitVideoCreatorActionsCell.Model?,
		actions: UIKitVideoDetailActions?,
		onCoinTap: @escaping (UIView?) -> Void,
		onShareTap: @escaping () -> Void
	) {
		self.actions = actions
		self.onCoinTap = onCoinTap
		self.onShareTap = onShareTap
		guard let model else {
			isHidden = true
			currentModel = nil
			return
		}
		let previous = currentModel
		if previous?.videoKey != model.videoKey {
			likePill.cancelHold()
			isPreviewingTripleCharge = false
		}
		currentModel = model
		let sameVideo = previous?.videoKey == model.videoKey && previous != nil
		likePill.configure(
			label: FormatUtils.viewCount(model.likeCount),
			count: model.likeCount,
			isActive: model.isLiked,
			compact: true,
			bounce: sameVideo && previous?.isLiked != model.isLiked
		)
		dislikePill.configure(
			icon: model.isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown",
			label: String(localized: "Dislike"),
			isActive: model.isDisliked,
			showsCaption: true,
			compact: true,
			bounce: sameVideo && previous?.isDisliked != model.isDisliked,
			accessibilityLabel: model.isDisliked ? String(localized: "Remove Dislike") : String(localized: "Dislike"),
			accessibilityValue: nil
		)
		coinPill.configure(
			icon: ContentActionKind.coin.symbol(active: model.isCoined),
			label: FormatUtils.viewCount(model.coinCount),
			isActive: model.isCoined,
			showsCaption: true,
			compact: true,
			bounce: sameVideo && previous?.isCoined != model.isCoined,
			accessibilityLabel: ContentActionKind.coin.title,
			accessibilityValue: "\(model.coinCount)"
		)
		favPill.configure(
			icon: ContentActionKind.favorite.symbol(active: model.isFavorited),
			label: FormatUtils.viewCount(model.favoriteCount),
			isActive: model.isFavorited,
			showsCaption: true,
			compact: true,
			bounce: sameVideo && previous?.isFavorited != model.isFavorited,
			accessibilityLabel: ContentActionKind.favorite.title,
			accessibilityValue: "\(model.favoriteCount)"
		)
		sharePill.configure(
			icon: ContentActionKind.share.symbol(),
			label: model.shareCount > 0 ? FormatUtils.viewCount(model.shareCount) : ContentActionKind.share.title,
			isActive: model.hasShared,
			showsCaption: true,
			compact: true,
			bounce: sameVideo && previous?.hasShared != model.hasShared,
			accessibilityLabel: ContentActionKind.share.title,
			accessibilityValue: model.shareCount > 0 ? "\(model.shareCount)" : nil
		)
		watchPill.configure(
			icon: model.isInWatchLater ? "clock.fill" : "clock",
			label: String(localized: "Watch"),
			isActive: model.isInWatchLater,
			showsCaption: true,
			compact: true,
			bounce: sameVideo && previous?.isInWatchLater != model.isInWatchLater,
			accessibilityLabel: String(localized: "Watch Later")
		)
	}

	func reset() {
		likePill.cancelHold()
		currentModel = nil
		actions = nil
		onCoinTap = nil
		onShareTap = nil
		isPreviewingTripleCharge = false
	}

	private func applyTripleChargePreview(progress: CGFloat) {
		guard let model = currentModel else { return }
		let previewing = progress > 0.01
		guard previewing || isPreviewingTripleCharge else { return }
		isPreviewingTripleCharge = previewing
		let coinActive = previewing ? true : model.isCoined
		let favActive = previewing ? true : model.isFavorited
		coinPill.configure(
			icon: ContentActionKind.coin.symbol(active: coinActive),
			label: FormatUtils.viewCount(model.coinCount),
			isActive: coinActive,
			showsCaption: true,
			compact: true,
			accessibilityLabel: ContentActionKind.coin.title,
			accessibilityValue: "\(model.coinCount)"
		)
		favPill.configure(
			icon: ContentActionKind.favorite.symbol(active: favActive),
			label: FormatUtils.viewCount(model.favoriteCount),
			isActive: favActive,
			showsCaption: true,
			compact: true,
			accessibilityLabel: ContentActionKind.favorite.title,
			accessibilityValue: "\(model.favoriteCount)"
		)
	}

	@objc private func handleFavoriteLongPress(_ gesture: UILongPressGestureRecognizer) {
		guard gesture.state == .began else { return }
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
		(actions?.onLongPressFavorite ?? actions?.onPresentFavorite)?()
	}
}

@MainActor
final class OfflineCoverActionRailView: UIView {
	private let rail = DuoCoverActionRailView()
	private let timer = DetailActionPillControl()
	private let order = DetailActionPillControl()
	private let deleteAfter = DetailActionPillControl()
	private let original = DetailActionPillControl()
	private let more = DetailActionPillControl()
	private var onOpenOriginal: (() -> Void)?
	private var onToggleDeletion: (() -> Void)?

	override init(frame: CGRect) {
		super.init(frame: frame)
		addSubview(rail)
		let buttons = [timer, order, deleteAfter, original, more]
		for button in buttons {
			button.setHorizontalPill(false)
		}
		timer.accessibilityIdentifier = "offlinePlayer.sideRail.sleepTimer"
		order.accessibilityIdentifier = "offlinePlaylist.sideRail.orderMenu"
		deleteAfter.accessibilityIdentifier = "offlinePlayer.sideRail.deleteAfterWatching"
		original.accessibilityIdentifier = "offlinePlayer.sideRail.openOriginal"
		more.accessibilityIdentifier = "offlinePlayer.sideRail.more"
		for button in [timer, order, more] { button.showsMenuAsPrimaryAction = true }
		original.addAction(UIAction { [weak self] _ in self?.onOpenOriginal?() }, for: .touchUpInside)
		deleteAfter.addAction(UIAction { [weak self] _ in
			guard let toggle = self?.onToggleDeletion else { return }
			UIImpactFeedbackGenerator(style: .light).impactOccurred()
			toggle()
		}, for: .touchUpInside)
		rail.setButtons(buttons)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func layoutSubviews() {
		super.layoutSubviews()
		rail.frame = bounds
	}

	func configure(
		data: OfflineMetadata,
		sleepMenu: UIMenu,
		orderMenu: UIMenu,
		moreMenu: UIMenu
	) {
		onOpenOriginal = data.onOpenOriginal
		onToggleDeletion = data.onToggleDeleteAfterWatching
		timer.menu = sleepMenu
		order.menu = orderMenu
		more.menu = moreMenu
		timer.isEnabled = !sleepMenu.children.isEmpty
		order.isEnabled = !orderMenu.children.isEmpty
		more.isEnabled = !moreMenu.children.isEmpty
		deleteAfter.isEnabled = onToggleDeletion != nil
		original.isEnabled = onOpenOriginal != nil

		let active = data.sleepTimerOption != .off
		let timerName = String(localized: "Sleep Timer")
		let badge = active ? (data.sleepTimerBadge ?? data.sleepTimerOption.label) : nil
		let timerLabel = String(localized: "Timer")
		timer.configure(
			icon: active ? "moon.zzz.fill" : "moon.zzz",
			label: data.sleepTimerOption == .endOfVideo ? timerLabel : (badge ?? timerLabel),
			isActive: active, showsCaption: true, compact: true,
			accessibilityLabel: timerName, accessibilityValue: badge
		)
		order.configure(
			icon: data.orderOption.systemImage,
			label: String(localized: "Order"),
			isActive: data.orderOption != .sequential, showsCaption: true, compact: true,
			accessibilityLabel: String(localized: "Playback Order"),
			accessibilityValue: data.orderOption.label
		)
		let deleteLabel = String(localized: "Delete After")
		deleteAfter.configure(
			icon: data.deleteAfterWatching ? "clock.badge.checkmark.fill" : "clock.badge.xmark",
			label: String(localized: "Auto-Delete"),
			isActive: data.deleteAfterWatching, showsCaption: true, compact: true,
			accessibilityLabel: deleteLabel
		)
		let originalName = data.isBangumi ? String(localized: "Original Bangumi") : String(localized: "Original Video")
		original.configure(
			icon: "arrow.up.forward.square",
			label: String(localized: "Watch Online"),
			isActive: false, showsCaption: true, compact: true,
			accessibilityLabel: originalName
		)
		let moreLabel = String(localized: "More")
		more.configure(
			icon: "ellipsis",
			label: moreLabel,
			isActive: false, showsCaption: true, compact: true,
			accessibilityLabel: moreLabel
		)
	}

	func reset() {
		onOpenOriginal = nil
		onToggleDeletion = nil
		for button in [timer, order, more] { button.menu = nil }
	}
}

@MainActor
final class BangumiActionBarView: UIView {
	private let horizontalStack = UIStackView()
	private let verticalRail = DuoCoverActionRailView()
	private let followButton = DetailActionPillControl()
	private let episodesButton = DetailActionPillControl()
	private let downloadButton = DetailActionPillControl()
	private let shareButton = DetailActionPillControl()

	private var axis: NSLayoutConstraint.Axis = .horizontal
	var actions: BangumiDetailColumn.Actions?
	private var currentHeader: BangumiDetailColumnState.Header?
	private var currentShareURL: URL?

	override init(frame: CGRect) {
		super.init(frame: frame)
		backgroundColor = .clear
		horizontalStack.axis = .horizontal
		horizontalStack.alignment = .fill
		horizontalStack.distribution = .fillEqually
		horizontalStack.spacing = 0
		horizontalStack.insetsLayoutMarginsFromSafeArea = false
		addSubview(horizontalStack)
		addSubview(verticalRail)
		verticalRail.isHidden = true

		followButton.addAction(UIAction { [weak self] _ in
			guard let self, let header = self.currentHeader, header.canFollow, !header.updating, !header.followed else { return }
			self.actions?.onFollow()
		}, for: .touchUpInside)

		episodesButton.accessibilityIdentifier = "bangumi.episodes"
		episodesButton.addAction(UIAction { [weak self] _ in
			guard let self, !self.episodesButton.isHidden else { return }
			self.actions?.onEpisodes()
		}, for: .touchUpInside)

		downloadButton.accessibilityIdentifier = "bangumi.batchDownload"
		downloadButton.addAction(UIAction { [weak self] _ in
			guard let self, !self.downloadButton.isHidden else { return }
			self.actions?.onDownload()
		}, for: .touchUpInside)

		shareButton.accessibilityIdentifier = "bangumi.share"
		shareButton.addAction(UIAction { [weak self] _ in
			guard let self, let url = self.currentShareURL, self.shareButton.window != nil else { return }
			UIImpactFeedbackGenerator(style: .light).impactOccurred()
			ActivitySharePresenter.present(items: [url], sourceView: self.shareButton)
		}, for: .touchUpInside)

		installButtons(for: .horizontal)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	func setAxis(_ next: NSLayoutConstraint.Axis) {
		guard next != axis else { return }
		axis = next
		installButtons(for: next)
		setNeedsLayout()
	}

	private func installButtons(for axis: NSLayoutConstraint.Axis) {
		let buttons: [DetailActionPillControl] = [followButton, episodesButton, downloadButton, shareButton]
		for button in buttons {
			horizontalStack.removeArrangedSubview(button)
			button.removeFromSuperview()
			button.setHorizontalPill(false)
		}
		if axis == .vertical {
			horizontalStack.isHidden = true
			verticalRail.isHidden = false
			verticalRail.setButtons(buttons)
		} else {
			verticalRail.setButtons([])
			verticalRail.isHidden = true
			horizontalStack.isHidden = false
			for button in buttons {
				horizontalStack.addArrangedSubview(button)
			}
		}
	}

	var hasVisibleButtons: Bool {
		![followButton, episodesButton, downloadButton, shareButton].allSatisfy(\.isHidden)
	}

	func configure(
		header: BangumiDetailColumnState.Header?,
		hasEpisodes: Bool,
		canDownload: Bool,
		wide: Bool,
		actions: BangumiDetailColumn.Actions?
	) {
		self.actions = actions
		let previous = currentHeader
		currentHeader = header
		currentShareURL = header?.shareURL

		let compact = axis == .vertical || !wide
		for button in [followButton, episodesButton, downloadButton, shareButton] {
			button.setHorizontalPill(axis == .horizontal && wide)
		}
		if axis == .horizontal {
			horizontalStack.distribution = wide ? .fill : .fillEqually
			horizontalStack.spacing = wide ? 8 : 0
		}

		if let header, header.canFollow {
			followButton.isHidden = false
			followButton.isEnabled = !header.updating
			let seasonID = header.seasonID
			let followed = header.followed
			let label = followed ? (header.status?.label ?? String(localized: "Followed")) : String(localized: "Chase")
			let symbol = followed ? (header.status?.systemImage ?? "heart.fill") : "heart"
			let bounce = previous?.seasonID == seasonID && previous?.followed != followed
			followButton.configure(
				icon: symbol,
				label: label,
				isActive: followed,
				showsCaption: true,
				compact: compact,
				bounce: bounce,
				accessibilityLabel: label
			)
			if followed {
				followButton.accessibilityIdentifier = "bangumi.followMenu"
				let statuses = BangumiFollowStatus.allCases.map { status in
					UIAction(
						title: status.label,
						image: UIImage(systemName: status.systemImage),
						state: header.status == status ? .on : .off
					) { [weak self] _ in
						guard let self, let current = self.currentHeader,
							  current.seasonID == seasonID, current.canFollow, !current.updating, current.followed else { return }
						self.actions?.onStatus(status)
					}
				}
				let unfollow = UIAction(
					title: String(localized: "Unfollow"),
					image: UIImage(systemName: "heart.slash"),
					attributes: .destructive
				) { [weak self] _ in
					guard let self, let current = self.currentHeader,
						  current.seasonID == seasonID, current.canFollow, !current.updating, current.followed else { return }
					self.actions?.onUnfollow()
				}
				followButton.menu = UIMenu(children: [UIMenu(options: .displayInline, children: statuses), unfollow])
				followButton.showsMenuAsPrimaryAction = true
			} else {
				followButton.accessibilityIdentifier = "bangumi.followButton"
				followButton.menu = nil
				followButton.showsMenuAsPrimaryAction = false
			}
		} else {
			followButton.isHidden = true
			followButton.accessibilityIdentifier = nil
			followButton.menu = nil
			followButton.showsMenuAsPrimaryAction = false
		}

		episodesButton.isHidden = !hasEpisodes
		if hasEpisodes {
			let title = String(localized: "Episodes")
			episodesButton.configure(
				icon: "list.bullet.rectangle.portrait",
				label: title,
				isActive: false,
				showsCaption: true,
				compact: compact,
				accessibilityLabel: title
			)
		}

		downloadButton.isHidden = !canDownload
		if canDownload {
			let title = String(localized: "Download")
			downloadButton.configure(
				icon: "arrow.down.circle",
				label: title,
				isActive: false,
				showsCaption: true,
				compact: compact,
				accessibilityLabel: title
			)
		}

		shareButton.isHidden = header?.shareURL == nil
		if header?.shareURL != nil {
			shareButton.configure(
				icon: ContentActionKind.share.symbol(),
				label: ContentActionKind.share.title,
				isActive: false,
				showsCaption: true,
				compact: compact,
				accessibilityLabel: ContentActionKind.share.title
			)
		}
		verticalRail.setNeedsLayout()
		setNeedsLayout()
	}

	func reset() {
		actions = nil
		currentHeader = nil
		currentShareURL = nil
		followButton.menu = nil
		followButton.showsMenuAsPrimaryAction = false
	}

	override func sizeThatFits(_ size: CGSize) -> CGSize {
		guard hasVisibleButtons else { return .zero }
		if axis == .vertical {
			return size
		}
		let height: CGFloat = horizontalStack.distribution == .fill ? (ContentActionStyle.capsuleHeight + 4) : 56
		return CGSize(width: size.width, height: height)
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		if axis == .vertical {
			verticalRail.frame = bounds
		} else if horizontalStack.distribution == .fill {
			let visible = horizontalStack.arrangedSubviews.filter { !$0.isHidden }
			let contentWidth = visible.reduce(CGFloat(0)) { $0 + $1.intrinsicContentSize.width }
				+ horizontalStack.spacing * CGFloat(max(0, visible.count - 1))
			let width = min(bounds.width, ceil(contentWidth))
			horizontalStack.frame = CGRect(x: bounds.minX, y: bounds.minY, width: width, height: bounds.height)
		} else {
			horizontalStack.frame = bounds
		}
	}
}
