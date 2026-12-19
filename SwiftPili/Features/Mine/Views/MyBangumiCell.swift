import UIKit

@MainActor
final class MyBangumiCell: UITableViewCell, ZoomCoverCellProviding {
    static let reuseID = "MyBangumiCell"
    var zoomCoverView: UIView { cover }
    private let cover = UIKitCoverBoxView()
    private let coverSize = CGSize(width: 78, height: 104)
    private let name = UILabel()
    private let badge = UILabel()
    private let capsule = UIStackView()
    private let episode = UILabel()
    private let play = UIImageView(image: UIImage(systemName: "play.fill"))
    private let progress = UILabel()
    let openButton = UIButton(type: .custom)
    let menuButton = ContentActionButton(type: .custom)
    private var onOpen: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        isAccessibilityElement = false
        cover.configureStyle(cornerRadius: AppRadius.thumbnail, scrim: .none, showsBorder: false)
        cover.imageView.backgroundColor = UIColor.secondaryLabel.withAlphaComponent(0.18)
        name.font = UIKitFeedFont.font(for: .rowTitle, weight: .semibold, traitCollection: traitCollection)
        name.numberOfLines = 2
        badge.font = UIKitFeedFont.systemFont(textStyle: .caption2, weight: .semibold, traitCollection: traitCollection)
        badge.textColor = .white
        capsule.addArrangedSubview(badge)
        capsule.isLayoutMarginsRelativeArrangement = true
        capsule.directionalLayoutMargins = .init(top: 2, leading: 6, bottom: 2, trailing: 6)
        let heading = UIStackView(arrangedSubviews: [name, capsule])
        heading.alignment = .top
        heading.spacing = 6
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        episode.font = UIKitFeedFont.font(for: .rowMeta, traitCollection: traitCollection)
        episode.textColor = .secondaryLabel
        play.preferredSymbolConfiguration = .init(textStyle: .caption2)
        play.setContentHuggingPriority(.required, for: .horizontal)
        for label in [episode, progress] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        for label in [name, badge, episode, progress] { label.adjustsFontForContentSizeCategory = true }
        let playback = UIStackView(arrangedSubviews: [play, progress])
        playback.alignment = .center
        playback.spacing = 4
        let details = UIStackView(arrangedSubviews: [heading, episode, UIView(), playback])
        details.axis = .vertical
        details.spacing = AppSpacing.tight

        let body = UIStackView(arrangedSubviews: [cover, details])
        body.alignment = .top
        body.spacing = AppSpacing.block
        body.isUserInteractionEnabled = false
        body.translatesAutoresizingMaskIntoConstraints = false
        openButton.addSubview(body)
        openButton.addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .primaryActionTriggered)
        openButton.configurationUpdateHandler = { button in button.alpha = button.isHighlighted ? 0.6 : 1 }
        menuButton.setImage(NavigationButtonStyle.moreImage, for: .normal)
        menuButton.tintColor = .secondaryLabel
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.accessibilityLabel = String(localized: "Follow Status")

        let card = UIStackView(arrangedSubviews: [openButton, menuButton])
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = AppRadius.card
        card.layer.cornerCurve = .continuous
        card.alignment = .top
        card.spacing = AppSpacing.micro
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = .init(top: 12, leading: 12, bottom: 12, trailing: 4)
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: AppSpacing.inset),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -AppSpacing.inset),
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: AppSpacing.compactRow / 2),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -AppSpacing.compactRow / 2),
            menuButton.widthAnchor.constraint(equalToConstant: 44),
            menuButton.heightAnchor.constraint(equalToConstant: 44),
            body.leadingAnchor.constraint(equalTo: openButton.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: openButton.trailingAnchor),
            body.topAnchor.constraint(equalTo: openButton.topAnchor),
            body.bottomAnchor.constraint(equalTo: openButton.bottomAnchor),
            cover.widthAnchor.constraint(equalToConstant: coverSize.width),
            cover.heightAnchor.constraint(equalToConstant: coverSize.height),
            details.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            capsule.widthAnchor.constraint(lessThanOrEqualTo: heading.widthAnchor, multiplier: 0.5),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        capsule.layer.cornerRadius = capsule.bounds.height / 2
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cover.resetCover()
        onOpen = nil
        menuButton.menu = nil
    }

    func configure(_ item: MyBangumiViewModel.Item, menu: UIMenu, onOpen: @escaping () -> Void) {
        self.onOpen = onOpen
        menuButton.menu = menu
        menuButton.accessibilityValue = item.followStatus.flatMap(BangumiFollowStatus.init(rawValue:))?.label
        if let url = item.cover, !url.isEmpty {
            cover.setCover(request: UIKitCoverPipeline.request(
                urlString: url.httpsURL, drawnBox: coverSize, requestsServerCrop: true,
                scale: UIKitCoverPipeline.resolvedDisplayScale(for: self)
            ))
        } else {
            cover.resetCover()
        }
        name.text = item.title
        badge.text = item.badge
        capsule.isHidden = item.badge?.isEmpty != false
        capsule.backgroundColor = .biliAccent
        episode.text = item.newEpShow
        episode.isHidden = item.newEpShow?.isEmpty != false
        let started = item.progressText?.isEmpty == false
        play.isHidden = !started
        play.tintColor = .biliAccent
        progress.text = started ? item.progressText : String(localized: "Not started")
        progress.textColor = started ? .biliAccent : .tertiaryLabel
        progress.font = UIKitFeedFont.systemFont(textStyle: .caption, weight: started ? .medium : .regular,
                                                 traitCollection: traitCollection)
        openButton.accessibilityLabel = [item.title, item.badge, item.newEpShow, progress.text]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
