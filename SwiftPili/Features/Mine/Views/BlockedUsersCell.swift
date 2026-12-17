import UIKit

@MainActor
final class BlockedUsersCell: UITableViewCell {
    private let avatar = UIImageView()
    private var request: UIKitCoverPipeline.CoverRequest?
    private let name = UILabel()
    private let date = UILabel()
    let unblock = UIButton(type: .system)
    private var onUnblock: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .secondarySystemGroupedBackground
        avatar.layer.cornerRadius = 21
        avatar.tintColor = .tertiaryLabel
        avatar.backgroundColor = .secondarySystemFill
        name.font = .preferredFont(forTextStyle: .body)
        date.font = .preferredFont(forTextStyle: .caption1)
        date.textColor = .secondaryLabel
        date.numberOfLines = 0
        for label in [name, date] {
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let text = UIStackView(arrangedSubviews: [name, date])
        text.axis = .vertical
        text.spacing = 2
        unblock.setContentCompressionResistancePriority(.required, for: .horizontal)
        unblock.setContentHuggingPriority(.required, for: .horizontal)
        unblock.addTarget(self, action: #selector(didTapUnblock), for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [avatar, text, unblock])
        row.spacing = AppSpacing.m
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 42),
            avatar.heightAnchor.constraint(equalToConstant: 42),
            unblock.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.topAnchor.constraint(equalTo: margins.topAnchor),
            row.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
        ])
        accessibilityTraits = .button
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (self: BlockedUsersCell, _) in self.styleButton()
        }
        styleButton()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func styleButton() {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = .tertiarySystemFill
        config.baseForegroundColor = .label
        config.cornerStyle = .capsule
        config.background.backgroundInsets = .init(top: 6, leading: 0, bottom: 6, trailing: 0)
        config.contentInsets = .init(top: 10, leading: AppSpacing.m, bottom: 10, trailing: AppSpacing.m)
        let font = UIKitFeedFont.font(for: .controlLabel, weight: .medium, traitCollection: traitCollection)
        config.attributedTitle = AttributedString(String(localized: "Unblock"), attributes: AttributeContainer([.font: font]))
        unblock.configuration = config
    }

    func configure(_ user: BlacklistResult.BlockedUser, busy: Bool, onUnblock: @escaping () -> Void) {
        self.onUnblock = onUnblock
        unblock.isEnabled = !busy
        name.text = user.uname ?? String(user.mid)
        date.text = user.mtime.flatMap { time in
            guard time > 0 else { return nil }
            return String(format: String(localized: "Blocked %@"), FormatUtils.timeAgo(from: time))
        }
        date.isHidden = date.text == nil
        accessibilityLabel = [name.text, date.text].compactMap { $0 }.joined(separator: ", ")
        UIKitCoverPipeline.apply(
            to: avatar,
            request: UIKitCoverPipeline.avatarRequest(urlString: user.face, pointSize: 42, scale: traitCollection.displayScale),
            activeRequest: &request, placeholderImage: UIImage(systemName: "person.crop.circle.fill")
        )
    }

    @objc private func didTapUnblock() { onUnblock?() }

    override func prepareForReuse() {
        super.prepareForReuse()
        onUnblock = nil
        UIKitCoverPipeline.cancel(on: avatar, activeRequest: &request)
    }
}
