import Observation
import UIKit

final class InteractiveStoryTreeController: UITableViewController {
    private let story: InteractiveVideoController
    private let generation: UInt64
    private var nodes: [SteinEdgeInfo.StoryNode] = []
    private var currentIDs: Set<String> = []
    private var closed = false
    var onDismiss: (() -> Void)?

    init(story: InteractiveVideoController) {
        self.story = story
        generation = story.sessionGeneration
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Story Tree")
        navigationItem.largeTitleDisplayMode = .never
        let restart = UIBarButtonItem(image: UIImage(systemName: "arrow.counterclockwise"),
                                      style: .plain, target: self, action: #selector(restart))
        restart.accessibilityLabel = String(localized: "Restart")
        navigationItem.rightBarButtonItem = restart
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(close))
        tableView.register(StoryNodeCell.self, forCellReuseIdentifier: "node")
        tableView.estimatedRowHeight = 58
        observeStory()
    }

    private func observeStory() {
        guard !closed else { return }
        guard generation == story.sessionGeneration else { close(); return }
        let (next, selected, switching) = withObservationTracking {
            let list = story.storyList
            return (list, Set(list.filter { story.isCurrentStoryNode($0) }.map(\.id)), story.isSwitchingBranch)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStory() }
        }
        navigationItem.rightBarButtonItem?.isEnabled = !switching
        tableView.allowsSelection = !switching
        if next.isEmpty {
            var empty = UIContentUnavailableConfiguration.empty()
            empty.text = String(localized: "No Story Nodes Yet")
            empty.secondaryText = String(localized: "Choices you explore will appear here so you can jump back at any time.")
            empty.image = UIImage(systemName: "point.3.connected.trianglepath.dotted")
            contentUnavailableConfiguration = empty
        } else {
            contentUnavailableConfiguration = nil
        }
        let changed = next.map(\.id) != nodes.map(\.id)
        nodes = next
        currentIDs = selected
        if changed {
            tableView.reloadData()
        } else {
            tableView.reconfigureRows(at: tableView.indexPathsForVisibleRows ?? [])
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { nodes.count }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "node", for: path)
        let node = nodes[path.row]
        (cell as? StoryNodeCell)?.configure(node, index: path.row, current: currentIDs.contains(node.id))
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard !closed, generation == story.sessionGeneration, !story.isSwitchingBranch,
              nodes.indices.contains(path.row), story.storyList.indices.contains(path.row),
              story.storyList[path.row].id == nodes[path.row].id else { return }
        let node = story.storyList[path.row]
        if !story.isCurrentStoryNode(node) { story.jumpToStoryNode(node) }
        close()
    }

    @objc func restart() {
        guard !closed, generation == story.sessionGeneration, !story.isSwitchingBranch else { return }
        story.restartFromRoot()
        close()
    }

    @objc private func close() {
        let dismiss = onDismiss
        detach()
        dismiss?()
    }

    func detach() {
        closed = true
        onDismiss = nil
    }
}

private final class StoryNodeCell: UITableViewCell {
    private let badge = UILabel()
    private let cover = UIKitCoverBoxView()
    private let name = UILabel()
    private let currentLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        isAccessibilityElement = true
        accessoryType = .disclosureIndicator
        badge.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        badge.adjustsFontSizeToFitWidth = true
        badge.textAlignment = .center
        badge.layer.cornerRadius = 12
        badge.clipsToBounds = true
        cover.configureStyle(cornerRadius: 6, scrim: .none, showsBorder: false)
        name.numberOfLines = 2
        name.adjustsFontForContentSizeCategory = true
        currentLabel.font = .preferredFont(forTextStyle: .caption2)
        currentLabel.adjustsFontForContentSizeCategory = true
        currentLabel.text = String(localized: "Current")
        let labels = UIStackView(arrangedSubviews: [name, currentLabel])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [badge, cover, labels])
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        let width = cover.widthAnchor.constraint(equalToConstant: 64)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.topAnchor.constraint(equalTo: margins.topAnchor),
            row.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
            badge.widthAnchor.constraint(equalToConstant: 24), badge.heightAnchor.constraint(equalToConstant: 24),
            width, cover.heightAnchor.constraint(equalToConstant: 36)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        cover.resetCover()
    }

    func configure(_ node: SteinEdgeInfo.StoryNode, index: Int, current: Bool) {
        badge.text = String(index + 1)
        badge.backgroundColor = current ? .biliAccent : .tertiarySystemFill
        badge.textColor = current ? .white : .secondaryLabel
        if let source = node.cover, !source.isEmpty {
            cover.isHidden = false
            cover.setCover(request: UIKitCoverPipeline.request(urlString: source, drawnBox: CGSize(width: 64, height: 36),
                                                               scale: UIKitCoverPipeline.resolvedDisplayScale(for: cover)))
        } else {
            cover.resetCover()
            cover.isHidden = true
        }
        name.text = node.title.isEmpty ? String(localized: "Node \(index + 1)") : node.title
        name.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: current ? .semibold : .regular))
        currentLabel.isHidden = !current
        currentLabel.textColor = .biliAccent
        accessibilityLabel = name.text
        accessibilityValue = current ? currentLabel.text : nil
        accessibilityTraits = current ? [.button, .selected] : .button
    }
}
