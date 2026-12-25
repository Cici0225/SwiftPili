import UIKit

extension UITableViewCell {
	func installMineContent(_ child: UIView) {
		child.translatesAutoresizingMaskIntoConstraints = false
		contentView.addSubview(child)
		let guide = contentView.layoutMarginsGuide
		let bottom = child.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
		bottom.priority = UILayoutPriority(999)
		NSLayoutConstraint.activate([
			child.topAnchor.constraint(equalTo: guide.topAnchor), bottom,
			child.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
			child.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
		])
	}
}

@MainActor
enum MinePageContent {
	static func profile(_ user: UserInfo, stats counts: UserStatResult?, traits: UITraitCollection,
						edit: UIButton?, messages: UIButton? = nil,
						open: @escaping () -> Void, navigate: @escaping (Route) -> Void) -> UIView {
		let accessible = traits.preferredContentSizeCategory.isAccessibilityCategory
		let avatar = UIKitMessageAvatarView(size: 72)
		avatar.configure(urlString: user.face, onTap: nil)
		let name = label(user.name, style: .title2)
		name.numberOfLines = 2
		name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		name.font = UIKitFeedFont.systemFont(textStyle: .title2, weight: .bold, traitCollection: traits)
		let summary = UIStackView(arrangedSubviews: [name])
		summary.axis = .vertical
		summary.spacing = AppSpacing.tight
		summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		let badges = UIStackView()
		badges.axis = accessible ? .vertical : .horizontal
		badges.spacing = 6
		if let level = user.level {
			let levelLabel = label("LV\(level)", style: .caption1, tint: .secondaryLabel)
			levelLabel.font = UIKitFeedFont.font(for: .cardMeta, weight: .bold, monospacedDigit: true, traitCollection: traits)
			badges.addArrangedSubview(levelLabel)
		}
		if user.vip?.status == 1, let vip = user.vip?.label?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !vip.isEmpty {
			let membership = UILabel()
			membership.adjustsFontForContentSizeCategory = true
			membership.attributedText = ProfileBadge.membership(vip, traits: traits)
			membership.accessibilityLabel = vip
			badges.addArrangedSubview(membership)
		}
		if let coins = user.coins {
			let amount = String(format: coins.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.1f", coins)
			let balance = label(amount, style: .caption1, tint: .secondaryLabel, symbol: "b.circle")
			balance.font = UIKitFeedFont.font(for: .cardMeta, monospacedDigit: true, traitCollection: traits)
			badges.addArrangedSubview(balance)
		}
		if !badges.arrangedSubviews.isEmpty {
			if !accessible { badges.addArrangedSubview(UIView()) }
			summary.addArrangedSubview(badges)
		}
		if let sign = user.sign?.trimmingCharacters(in: .whitespacesAndNewlines), !sign.isEmpty {
			let text = label(sign, style: .footnote, tint: .secondaryLabel)
			text.numberOfLines = 2
			summary.addArrangedSubview(text)
		} else if edit != nil {
			// Reserve the signature line so the edit button still drops to where
			// the signature would sit instead of collapsing up to the badges.
			let placeholder = label(" ", style: .footnote, tint: .secondaryLabel)
			placeholder.isAccessibilityElement = false
			summary.addArrangedSubview(placeholder)
		}
		let row = UIStackView(arrangedSubviews: [avatar, summary])
		row.axis = accessible ? .vertical : .horizontal
		row.alignment = accessible ? .leading : .center
		row.spacing = AppSpacing.l
		row.isUserInteractionEnabled = false
		row.translatesAutoresizingMaskIntoConstraints = false
		let identity = UIControl()
		identity.addSubview(row)
		identity.isAccessibilityElement = true
		identity.accessibilityTraits = .button
		identity.accessibilityLabel = user.name
		let details = badges.arrangedSubviews.compactMap { ($0 as? UILabel)?.text }
		identity.accessibilityValue = (details + [user.sign ?? ""]).filter { !$0.isEmpty }.joined(separator: ", ")
		identity.accessibilityHint = String(localized: "View Personal Space")
		identity.addAction(UIAction { _ in open() }, for: .touchUpInside)
		NSLayoutConstraint.activate([
			row.leadingAnchor.constraint(equalTo: identity.leadingAnchor),
			row.trailingAnchor.constraint(equalTo: identity.trailingAnchor),
			row.topAnchor.constraint(equalTo: identity.topAnchor),
			row.bottomAnchor.constraint(equalTo: identity.bottomAnchor),
		])
		let top = UIStackView(arrangedSubviews: [identity])
		top.alignment = .fill
		top.spacing = AppSpacing.s
		if edit != nil || messages != nil {
			// The spacer reserves the trailing action column. The buttons overlay
			// it, pinned to the stack's top and bottom edges: with both present
			// their separation stretches the stack so the identity centers in it,
			// putting messages on the name line and edit on the signature line.
			let column = UIView()
			column.isAccessibilityElement = false
			column.setContentHuggingPriority(.required, for: .horizontal)
			column.widthAnchor.constraint(equalToConstant: 44).isActive = true
			top.addArrangedSubview(column)
			var constraints: [NSLayoutConstraint] = []
			if let messages {
				messages.translatesAutoresizingMaskIntoConstraints = false
				top.addSubview(messages)
				constraints += [
					messages.widthAnchor.constraint(equalToConstant: 44),
					messages.heightAnchor.constraint(equalToConstant: 44),
					messages.topAnchor.constraint(equalTo: top.topAnchor),
					messages.trailingAnchor.constraint(equalTo: top.trailingAnchor),
				]
			}
			if let edit {
				edit.translatesAutoresizingMaskIntoConstraints = false
				top.addSubview(edit)
				constraints += [
					edit.widthAnchor.constraint(equalToConstant: 44),
					edit.heightAnchor.constraint(equalToConstant: 44),
					edit.bottomAnchor.constraint(equalTo: top.bottomAnchor),
					edit.trailingAnchor.constraint(equalTo: top.trailingAnchor),
				]
				if let messages {
					constraints.append(edit.topAnchor.constraint(
						greaterThanOrEqualTo: messages.bottomAnchor, constant: AppSpacing.s))
					// Force the stack tall enough for both targets so the
					// identity centers between the name and signature lines.
					constraints.append(column.heightAnchor.constraint(
						greaterThanOrEqualToConstant: 44 + AppSpacing.s + 44))
				}
			}
			NSLayoutConstraint.activate(constraints)
		}
		let content = UIStackView(arrangedSubviews: [top, stats(counts, navigate: navigate)])
		content.axis = .vertical
		content.spacing = AppSpacing.l
		content.isLayoutMarginsRelativeArrangement = true
		content.directionalLayoutMargins = .init(top: AppSpacing.s, leading: 0, bottom: AppSpacing.xs, trailing: 0)
		return content
	}

	static func label(_ text: String, style: UIFont.TextStyle, tint: UIColor = .label, symbol: String? = nil) -> UILabel {
		let label = UILabel()
		label.font = .preferredFont(forTextStyle: style)
		label.adjustsFontForContentSizeCategory = true
		label.textColor = tint
		if let symbol, let icon = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: style)) {
			let title = NSMutableAttributedString(attachment: NSTextAttachment(image: icon.withTintColor(tint, renderingMode: .alwaysOriginal)))
			title.append(NSAttributedString(string: " " + text))
			label.attributedText = title
			label.accessibilityLabel = text
		} else { label.text = text }
		return label
	}

	static func stats(_ stats: UserStatResult?, navigate: @escaping (Route) -> Void) -> UIView {
		let entries: [(String, Int?, Route?)] = [
			(String(localized: "Following"), stats?.following, .following(mid: nil)),
			(String(localized: "Followers"), stats?.follower, .followers(mid: nil)),
			(String(localized: "Moments"), stats?.dynamicCount, nil),
		]
		let stack = UIStackView()
		stack.distribution = .fillEqually
		for (name, count, route) in entries {
			let value = label(FormatUtils.viewCount(count ?? 0), style: .headline)
			let caption = label(name, style: .caption1, tint: .secondaryLabel)
			caption.numberOfLines = 2
			caption.textAlignment = .center
			let column = UIStackView(arrangedSubviews: [value, caption])
			column.axis = .vertical
			column.alignment = .center
			column.spacing = 3
			if let route {
				let control = UIControl()
				control.addAction(UIAction { _ in navigate(route) }, for: .touchUpInside)
				control.isAccessibilityElement = true
				control.accessibilityLabel = name
				control.accessibilityValue = value.text
				control.accessibilityTraits = .button
				column.isUserInteractionEnabled = false
				column.translatesAutoresizingMaskIntoConstraints = false
				control.addSubview(column)
				NSLayoutConstraint.activate([
					column.leadingAnchor.constraint(equalTo: control.leadingAnchor), column.trailingAnchor.constraint(equalTo: control.trailingAnchor),
					column.centerYAnchor.constraint(equalTo: control.centerYAnchor), column.topAnchor.constraint(greaterThanOrEqualTo: control.topAnchor),
					control.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
				])
				stack.addArrangedSubview(control)
			} else { stack.addArrangedSubview(column) }
		}
		stack.alignment = .center
		return stack
	}

	static func shortcuts(_ navigate: @escaping (Route) -> Void) -> UIView {
		let stack = UIStackView()
		stack.distribution = .fillEqually
		stack.spacing = AppSpacing.xs
		for item in MineQuickAccessItem.allCases {
			let button = MineShortcutButton(item: item)
			button.addAction(UIAction { _ in navigate(item.route) }, for: .touchUpInside)
			button.accessibilityLabel = item.title
			stack.addArrangedSubview(button)
		}
		return stack
	}
}

private final class MineShortcutButton: UIButton {
	init(item: MineQuickAccessItem) {
		super.init(frame: .zero)
		let icon = UIImageView(image: UIImage(systemName: item.icon, withConfiguration:
			UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)))
		icon.tintColor = item.tint
		icon.contentMode = .center
		icon.backgroundColor = item.tint.withAlphaComponent(0.13)
		icon.layer.cornerRadius = 11
		icon.layer.cornerCurve = .continuous
		icon.clipsToBounds = true
		let title = MinePageContent.label(item.title, style: .caption1)
		title.adjustsFontSizeToFitWidth = true
		title.minimumScaleFactor = 0.8
		title.textAlignment = .center
		title.numberOfLines = 2
		let column = UIStackView(arrangedSubviews: [icon, title])
		column.isUserInteractionEnabled = false
		column.axis = .vertical
		column.alignment = .center
		column.spacing = 6
		column.translatesAutoresizingMaskIntoConstraints = false
		addSubview(column)
		NSLayoutConstraint.activate([
			icon.widthAnchor.constraint(equalToConstant: 38),
			icon.heightAnchor.constraint(equalToConstant: 38),
			column.leadingAnchor.constraint(equalTo: leadingAnchor),
			column.trailingAnchor.constraint(equalTo: trailingAnchor),
			column.topAnchor.constraint(equalTo: topAnchor),
			column.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
			heightAnchor.constraint(greaterThanOrEqualToConstant: 58),
		])
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	override var isHighlighted: Bool {
		didSet { alpha = isHighlighted ? 0.55 : 1 }
	}
}

final class MineHistoryCell: UITableViewCell {
	let cover = UIKitCoverBoxView()
	private let progress = UIKitWatchProgressBar()
	private let duration = UIKitDurationBadge()
	private let title = UILabel()
	private let meta = UILabel()
	private lazy var height = cover.heightAnchor.constraint(equalToConstant: 63)

	override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
		super.init(style: style, reuseIdentifier: reuseIdentifier)
		cover.configureStyle(cornerRadius: AppRadius.thumbnail, scrim: .cardBottom, showsBorder: true)
		for child in [progress, duration] {
			child.translatesAutoresizingMaskIntoConstraints = false
			cover.addSubview(child)
		}
		title.numberOfLines = 2
		title.textColor = .label
		title.adjustsFontForContentSizeCategory = true
		meta.numberOfLines = 2
		meta.textColor = .secondaryLabel
		meta.adjustsFontForContentSizeCategory = true
		applyFonts()
		let text = UIStackView(arrangedSubviews: [title, meta])
		text.axis = .vertical
		text.spacing = 6
		let stack = UIStackView(arrangedSubviews: [cover, text])
		stack.spacing = RowGeometry.coverToTextSpacing
		stack.alignment = .center
		installMineContent(stack)
		NSLayoutConstraint.activate([
			height, cover.widthAnchor.constraint(equalToConstant: 112),
			progress.leadingAnchor.constraint(equalTo: cover.leadingAnchor), progress.trailingAnchor.constraint(equalTo: cover.trailingAnchor),
			progress.bottomAnchor.constraint(equalTo: cover.bottomAnchor), progress.heightAnchor.constraint(equalToConstant: UIKitWatchProgressBar.height),
			duration.trailingAnchor.constraint(equalTo: cover.trailingAnchor, constant: -4),
			duration.bottomAnchor.constraint(equalTo: cover.bottomAnchor, constant: -4),
		])
		registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (cell: MineHistoryCell, _) in
			cell.applyFonts()
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	private func applyFonts() {
		title.font = UIKitFeedFont.font(for: .libraryRowTitle, weight: .semibold, traitCollection: traitCollection)
		meta.font = UIKitFeedFont.font(for: .libraryRowMeta, traitCollection: traitCollection)
	}

	override func prepareForReuse() {
		super.prepareForReuse()
		cover.resetCover()
		title.text = nil
		meta.text = nil
	}

	func configure(_ item: HistoryResult.HistoryItem) {
		applyFonts()
		let presentation = CoverPresentationStore.shared.presentation
		let targetHeight = presentation.height(forWidth: 112)
		if abs(height.constant - targetHeight) > 0.5 {
			height.constant = targetHeight
		}
		cover.setCover(request: UIKitCoverPipeline.request(sources: HistoryItemRouting.coverSources(for: item),
			drawnBox: CGSize(width: 112, height: targetHeight), presentation: presentation,
			scale: UIKitCoverPipeline.resolvedDisplayScale(for: self)))
		duration.configure(duration: item.duration, traits: traitCollection)
		let fraction = item.duration > 0 && item.progress != 0
			? FormatUtils.historyProgressFraction(progress: item.progress, duration: item.duration) : nil
		progress.configure(progress: fraction)
		accessibilityValue = UIKitWatchProgressBar.spokenProgress(fraction)
		title.text = item.title
		meta.text = [item.attribution, item.viewAt > 0 ? FormatUtils.timeAgo(from: item.viewAt) : ""]
			.filter { !$0.isEmpty }.joined(separator: "  ")
		meta.isHidden = meta.text?.isEmpty == true
		isUserInteractionEnabled = HistoryItemRouting.destination(for: item) != nil
	}
}
