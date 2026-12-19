import UIKit

private final class PickerAvatar: UIImageView {
    private var request: UIKitCoverPipeline.CoverRequest?

    func configure(_ person: DynamicFollowingPerson, size: CGFloat, ring: Bool = false) {
        backgroundColor = .secondarySystemFill
        layer.cornerRadius = size / 2
        layer.borderWidth = ring ? 2 : 0
        layer.borderColor = UIColor.biliAccent.resolvedColor(with: traitCollection).cgColor
        let next = UIKitCoverPipeline.avatarRequest(
            urlString: person.face, pointSize: size, scale: traitCollection.displayScale
        )
        UIKitCoverPipeline.apply(to: self, request: next, activeRequest: &request)
    }

    func reset() {
        UIKitCoverPipeline.cancel(on: self, activeRequest: &request)
        layer.borderWidth = 0
        layer.cornerRadius = 0
    }
}

final class DynamicsFollowingPickerPersonCell: UITableViewCell {
    private let avatar = PickerAvatar()
    private let name = UILabel()
    private let icon = UIImageView(image: UIImage(systemName: "square.grid.2x2"))

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        tintColor = .biliAccent
        icon.tintColor = .secondaryLabel
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        name.numberOfLines = 0
        let row = UIStackView(arrangedSubviews: [icon, avatar, name])
        row.alignment = .center
        row.spacing = 12
        DynamicsFollowingPickerCells.embed(row, in: self)
        let width = avatar.widthAnchor.constraint(equalToConstant: 40)
        width.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            width, avatar.heightAnchor.constraint(equalToConstant: 40),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatar.reset()
    }

    func configure(person: DynamicFollowingPerson?, selected: Bool, traits: UITraitCollection) {
        icon.isHidden = person != nil
        avatar.isHidden = person == nil
        if let person { avatar.configure(person, size: 40) } else { avatar.reset() }
        name.text = person?.displayName ?? String(localized: "All Followed Dynamics")
        name.font = UIKitFeedFont.font(for: .messageBody, traitCollection: traits)
        accessoryType = selected ? .checkmark : .none
        isAccessibilityElement = true
        accessibilityLabel = name.text
        accessibilityValue = selected ? String(localized: "Selected") : nil
        accessibilityTraits = selected ? [.button, .selected] : .button
    }
}

@MainActor
enum DynamicsFollowingPickerCells {
    static func status(
        _ status: DynamicsFollowingPickerState.Status, recent: Bool, traits: UITraitCollection
    ) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.isAccessibilityElement = true
        cell.selectionStyle = status.action == nil ? .none : .default
        cell.accessibilityTraits = status.action == nil ? .staticText : .button
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        stack.alignment = .leading
        stack.distribution = .equalCentering
        embed(stack, in: cell)
        stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true

        func addText(_ text: String, role: AppTextRole, color: UIColor) {
            let label = UILabel()
            label.numberOfLines = 0
            label.font = UIKitFeedFont.font(for: role, traitCollection: traits)
            label.text = text
            label.textColor = color
            stack.addArrangedSubview(label)
        }

        switch status {
        case .retry(let message), .message(let message, _):
            if let message {
                if case .retry = status {
                    addText(message, role: .messageMeta, color: .secondaryLabel)
                } else {
                    addText(message, role: .messageBody, color: .label)
                }
            }
            if let action = status.action { addText(action, role: .messageBody, color: .biliAccent) }
            cell.accessibilityLabel = status.action ?? message
            cell.accessibilityValue = status.action == nil ? nil : message
        case .empty:
            stack.alignment = .center
            let icon = UIImageView(image: UIImage(systemName: "person.2"))
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44)
            icon.tintColor = .secondaryLabel
            stack.addArrangedSubview(icon)
            let title = String(localized: "No People You Follow")
            addText(title, role: .messageTitle, color: .label)
            cell.accessibilityLabel = title
        case .progress:
            stack.alignment = .center
            let indicator = UIActivityIndicatorView(style: .medium)
            indicator.startAnimating()
            stack.addArrangedSubview(indicator)
            cell.accessibilityLabel = String(localized: "Loading…")
        case .skeleton:
            stack.alignment = .fill
            stack.addArrangedSubview(placeholders(recent: recent))
            cell.accessibilityLabel = recent ? String(localized: "Loading recent people")
                : String(format: String(localized: "Loading %@"), String(localized: "All Following"))
        }
        return cell
    }

    static func embed(_ view: UIView, in cell: UITableViewCell) {
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(view)
        let margins = cell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            view.topAnchor.constraint(equalTo: margins.topAnchor),
            view.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
        ])
    }

    private static func placeholders(recent: Bool) -> UIView {
        func block(_ width: CGFloat?, _ height: CGFloat, _ radius: CGFloat) -> UIView {
            let view = UIView()
            view.backgroundColor = .secondarySystemFill
            view.layer.cornerRadius = radius
            if let width { view.widthAnchor.constraint(equalToConstant: width).isActive = true }
            view.heightAnchor.constraint(equalToConstant: height).isActive = true
            return view
        }
        let list = UIStackView()
        list.axis = recent ? .horizontal : .vertical
        list.spacing = recent ? 12 : 16
        for _ in 0..<(recent ? 5 : 6) {
            let item = UIStackView()
            item.alignment = .center
            if recent {
                item.axis = .vertical
                item.spacing = 6
                item.widthAnchor.constraint(equalToConstant: 76).isActive = true
                item.addArrangedSubview(block(48, 48, 24))
                item.addArrangedSubview(block(56, 10, AppRadius.badge))
            } else {
                item.spacing = 12
                item.addArrangedSubview(block(40, 40, 20))
                let lines = UIStackView(arrangedSubviews: [block(nil, 14, AppRadius.badge), block(nil, 12, AppRadius.badge)])
                lines.axis = .vertical
                lines.spacing = 6
                item.addArrangedSubview(lines)
            }
            list.addArrangedSubview(item)
        }
        guard recent else { return list }
        let clip = UIView()
        clip.clipsToBounds = true
        clip.heightAnchor.constraint(equalToConstant: 96).isActive = true
        list.translatesAutoresizingMaskIntoConstraints = false
        clip.addSubview(list)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            list.topAnchor.constraint(equalTo: clip.topAnchor, constant: 6),
        ])
        return clip
    }
}

final class DynamicsFollowingPickerRecentCell: UITableViewCell, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    typealias Status = DynamicsFollowingPickerState.Status
    var onSelect: (Int) -> Void = { _ in }
    var onLoad: () -> Void = {}

    private let collection: UICollectionView
    private let height: NSLayoutConstraint
    private var people: [DynamicFollowingPerson] = []
    private var selectedMID: Int?
    private var status: Status?
    private var font = UIFont.preferredFont(forTextStyle: .caption2)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 12
        layout.sectionInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        let collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        self.collection = collection
        height = collection.heightAnchor.constraint(equalToConstant: 96)
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        isAccessibilityElement = false
        collection.backgroundColor = .clear
        collection.showsHorizontalScrollIndicator = false
        collection.contentInsetAdjustmentBehavior = .never
        collection.register(RecentItem.self, forCellWithReuseIdentifier: "item")
        collection.dataSource = self
        collection.delegate = self
        DynamicsFollowingPickerCells.embed(collection, in: self)
        height.isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func resetScrollPosition() { collection.contentOffset = .zero }

    func configure(people: [DynamicFollowingPerson], selectedMID: Int?, status: Status?, traits: UITraitCollection) {
        let font = UIKitFeedFont.font(for: .messageMeta, traitCollection: traits)
        guard self.people != people || self.selectedMID != selectedMID || self.status != status || self.font != font else {
            return
        }
        self.people = people
        self.selectedMID = selectedMID
        self.status = status
        self.font = font
        height.constant = 12 + 48 + 6 + max(30, ceil(font.lineHeight * 2))
        collection.reloadData()
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        people.count + (status == nil ? 0 : 1)
    }

    func collectionView(
        _ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let width: CGFloat = indexPath.item < people.count ? 76 : (status == .progress ? 44 : 128)
        return CGSize(width: width, height: height.constant - 12)
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let dequeued = collectionView.dequeueReusableCell(withReuseIdentifier: "item", for: indexPath)
        guard let cell = dequeued as? RecentItem else { return dequeued }
        if people.indices.contains(indexPath.item) {
            let person = people[indexPath.item]
            cell.configure(person, selected: person.mid == selectedMID, font: font)
        } else if let status {
            cell.configure(status)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        if people.indices.contains(indexPath.item) {
            onSelect(people[indexPath.item].mid)
        } else if status?.action != nil {
            onLoad()
        }
    }
}

private final class RecentItem: UICollectionViewCell {
    private let avatar = PickerAvatar()
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        label.textAlignment = .center
        label.numberOfLines = 2
        for view in [avatar, label, spinner] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 48),
            avatar.heightAnchor.constraint(equalToConstant: 48),
            avatar.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            avatar.topAnchor.constraint(equalTo: contentView.topAnchor),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            label.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor),
            spinner.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: RecentItem, _) in
            self.avatar.layer.borderColor = UIColor.biliAccent.resolvedColor(with: self.traitCollection).cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private lazy var nameTop = label.topAnchor.constraint(equalTo: avatar.bottomAnchor, constant: 6)
    private lazy var actionCenter = label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)

    override func prepareForReuse() {
        super.prepareForReuse()
        avatar.reset()
        spinner.stopAnimating()
        accessibilityValue = nil
    }

    func configure(_ person: DynamicFollowingPerson, selected: Bool, font: UIFont) {
        actionCenter.isActive = false
        nameTop.isActive = true
        avatar.isHidden = false
        avatar.configure(person, size: 48, ring: selected)
        label.text = person.displayName
        label.textColor = .label
        label.font = font
        accessibilityLabel = person.displayName
        accessibilityValue = selected ? String(localized: "Selected") : nil
        accessibilityTraits = selected ? [.button, .selected] : .button
    }

    func configure(_ status: DynamicsFollowingPickerState.Status) {
        nameTop.isActive = false
        actionCenter.isActive = true
        avatar.isHidden = true
        label.text = status.action
        label.textColor = .biliAccent
        label.font = .preferredFont(forTextStyle: .body)
        if status == .progress { spinner.startAnimating() }
        accessibilityLabel = status.action ?? String(localized: "Loading…")
        accessibilityTraits = status.action == nil ? .staticText : .button
        if case let .retry(failure) = status { accessibilityValue = failure }
    }
}
