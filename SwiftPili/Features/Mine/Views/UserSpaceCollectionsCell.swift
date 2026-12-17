import UIKit

@MainActor
final class UserSpaceCollectionsCell: UITableViewCell {
    static let collectionID = "collection"
    static let archiveID = "archive"

    private let cover = UIKitCoverBoxView()
    private let coverSize: CGSize
    private let nameLabel = UILabel()
    private let subtitle = UILabel()
    private let badge = UILabel()
    private let capsule = UIStackView()
    private let count = UILabel()
    private let duration = UIKitDurationBadge()
    private let playIcon = UIImageView(image: UIImage(systemName: "play"))
    private let metadata = UIStackView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        let isArchive = reuseIdentifier == Self.archiveID
        coverSize = isArchive ? CGSize(width: 108, height: 64) : CGSize(width: 96, height: 60)
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = .button
        cover.configureStyle(cornerRadius: 8, scrim: .none, showsBorder: false)
        cover.backgroundColor = .clear
        cover.imageView.tintColor = .secondaryLabel
        cover.imageView.backgroundColor = UIColor.secondaryLabel.withAlphaComponent(0.15)
        nameLabel.font = UIKitFeedFont.systemFont(textStyle: .subheadline, weight: isArchive ? .medium : .semibold,
                                                traitCollection: traitCollection)
        nameLabel.numberOfLines = isArchive ? 2 : 1
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for label in [nameLabel, subtitle, badge, count] { label.adjustsFontForContentSizeCategory = true }
        subtitle.textColor = .secondaryLabel
        let text = UIStackView()
        text.axis = .vertical
        text.spacing = 4
        if isArchive { setupArchive(text) } else { setupCollection(text) }
        let row = UIStackView(arrangedSubviews: [cover, text])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        let padding: CGFloat = isArchive ? 3 : 4
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: coverSize.width),
            cover.heightAnchor.constraint(equalToConstant: coverSize.height),
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.topAnchor.constraint(equalTo: margins.topAnchor, constant: padding),
            row.bottomAnchor.constraint(equalTo: margins.bottomAnchor, constant: -padding)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupCollection(_ text: UIStackView) {
        accessoryType = .disclosureIndicator
        badge.font = UIKitFeedFont.systemFont(textStyle: .caption2, weight: .semibold, traitCollection: traitCollection)
        badge.textColor = .biliAccent
        badge.setContentHuggingPriority(.required, for: .horizontal)
        capsule.addArrangedSubview(badge)
        capsule.backgroundColor = UIColor.biliAccent.withAlphaComponent(0.14)
        capsule.isLayoutMarginsRelativeArrangement = true
        capsule.directionalLayoutMargins = .init(top: 2, leading: 6, bottom: 2, trailing: 6)
        let heading = UIStackView(arrangedSubviews: [capsule, nameLabel])
        heading.alignment = .center
        heading.spacing = 6
        subtitle.font = .preferredFont(forTextStyle: .caption1)
        count.font = UIKitFeedFont.systemFont(textStyle: .caption2, monospacedDigit: true, traitCollection: traitCollection)
        count.textColor = .tertiaryLabel
        text.addArrangedSubview(heading)
        text.addArrangedSubview(subtitle)
        text.addArrangedSubview(count)
    }

    private func setupArchive(_ text: UIStackView) {
        selectionStyle = .none
        duration.translatesAutoresizingMaskIntoConstraints = false
        duration.layer.cornerRadius = 4
        cover.addSubview(duration)
        NSLayoutConstraint.activate([
            duration.trailingAnchor.constraint(equalTo: cover.trailingAnchor, constant: -4),
            duration.bottomAnchor.constraint(equalTo: cover.bottomAnchor, constant: -4)
        ])
        count.font = .preferredFont(forTextStyle: .caption2)
        count.textColor = .secondaryLabel
        subtitle.font = count.font
        playIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption2)
        playIcon.tintColor = .secondaryLabel
        metadata.alignment = .center
        metadata.spacing = 8
        metadata.addArrangedSubview(playIcon)
        metadata.setCustomSpacing(4, after: playIcon)
        metadata.addArrangedSubview(count)
        metadata.addArrangedSubview(subtitle)
        metadata.addArrangedSubview(UIView())
        text.addArrangedSubview(nameLabel)
        text.addArrangedSubview(metadata)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if reuseIdentifier == Self.collectionID { capsule.layer.cornerRadius = capsule.bounds.height / 2 }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cover.resetCover()
        contentView.alpha = 1
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        if reuseIdentifier == Self.archiveID { contentView.alpha = highlighted ? 0.6 : 1 }
    }

    private func setCover(_ url: String?) {
        guard let url, !url.isEmpty else {
            cover.resetCover()
            cover.imageView.contentMode = .center
            cover.imageView.image = reuseIdentifier == Self.collectionID ? UIImage(systemName: "rectangle.stack.fill") : nil
            return
        }
        cover.setCover(request: UIKitCoverPipeline.request(
            urlString: url.httpsURL, drawnBox: coverSize, requestsServerCrop: true,
            scale: UIKitCoverPipeline.resolvedDisplayScale(for: self)
        ))
    }

    func configure(_ collection: UserSpaceCollection) {
        setCover(collection.cover)
        nameLabel.text = collection.name
        badge.text = collection.kind.badgeLabel
        let description = collection.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        subtitle.text = description.isEmpty ? nil : description
        subtitle.isHidden = description.isEmpty
        count.text = String(format: String(localized: "%lld videos"), collection.total)
        accessibilityLabel = [badge.text, nameLabel.text, subtitle.text, count.text].compactMap { $0 }.joined(separator: ", ")
    }

    func configure(_ item: UserSpaceCollectionArchive) {
        setCover(item.pic)
        nameLabel.text = item.title
        let time = item.duration.flatMap { $0 > 0 ? FormatUtils.duration($0) : nil }
        duration.configure(text: time, font: UIKitFeedFont.systemFont(
            textStyle: .caption2, weight: .semibold, monospacedDigit: true, traitCollection: traitCollection
        ))
        count.text = (item.stat?.view).map { FormatUtils.viewCount($0) }
        playIcon.isHidden = count.text == nil
        count.isHidden = playIcon.isHidden
        subtitle.text = item.pubdate.flatMap { $0 > 0 ? FormatUtils.timeAgo(from: $0) : nil }
        subtitle.isHidden = subtitle.text == nil
        metadata.isHidden = count.isHidden && subtitle.isHidden
        accessibilityLabel = [item.title, time, count.text, subtitle.text].compactMap { $0 }.joined(separator: ", ")
    }
}
