import Observation
import UIKit

@MainActor
@Observable
final class CDNProviderPriorityState {
    private(set) var order: [CDNProvider]
    private let save: ([CDNProvider]) -> Void
    private let rerank: () -> Void
    var canReset: Bool { order != CDNProvider.defaultPriority }

    init(order: [CDNProvider] = CDNProvider.priority,
         save: @escaping ([CDNProvider]) -> Void = { CDNProvider.priority = $0 },
         rerank: @escaping () -> Void = { SmartCDNSelector.shared.providerPriorityChanged() }) {
        self.order = order
        self.save = save
        self.rerank = rerank
    }

    func move(from source: Int, to destination: Int) {
        guard source != destination, order.indices.contains(source), order.indices.contains(destination) else { return }
        var next = order
        let provider = next.remove(at: source)
        // UITableView supplies the final row, including when moving down.
        next.insert(provider, at: destination)
        persist(next)
    }

    func reset() {
        guard canReset else { return }
        persist(CDNProvider.defaultPriority)
    }

    private func persist(_ next: [CDNProvider]) {
        order = next
        save(next)
        rerank()
    }
}

@MainActor
final class CDNProviderPriorityController: UITableViewController {
    private let priority: CDNProviderPriorityState
    private var displayedOrder: [CDNProvider]

    init(priority: CDNProviderPriorityState) {
        self.priority = priority
        displayedOrder = priority.order
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = .clear
        tableView.allowsSelection = false
        setEditing(true, animated: false)
        observeOrder()
    }

    private func observeOrder() {
        withObservationTracking {
            _ = priority.order
            tableView.tintColor = .biliAccent
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeOrder() }
        }
        if displayedOrder != priority.order {
            // Reset (or another external change) has not already been applied by UIKit.
            displayedOrder = priority.order
            tableView.reloadData()
        } else {
            refreshRanks()
        }
    }

    private func refreshRanks() {
        guard let window = tableView.window, !window.isHidden, !tableView.bounds.isEmpty else { return }
        for case let cell as CDNProviderPriorityCell in tableView.visibleCells {
            cell.updateRank(in: priority.order)
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        priority.order.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = CDNProviderPriorityCell(provider: priority.order[indexPath.row])
        cell.updateRank(in: priority.order)
        return cell
    }

    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        (cell as? CDNProviderPriorityCell)?.updateRank(in: priority.order)
    }

    override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool { true }

    override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath)
        -> UITableViewCell.EditingStyle { .none }

    override func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        false
    }

    override func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to destination: IndexPath) {
        guard source.section == 0, destination.section == 0, displayedOrder == priority.order else { return }
        priority.move(from: source.row, to: destination.row)
        // The table owns the move. Update by identity, not transient index paths during the drag.
        displayedOrder = priority.order
        refreshRanks()
    }
}

private final class CDNProviderPriorityCell: UITableViewCell {
    private let provider: CDNProvider
    private let rank = UILabel()

    init(provider: CDNProvider) {
        self.provider = provider
        super.init(style: .default, reuseIdentifier: nil)
        showsReorderControl = true
        rank.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        )
        rank.adjustsFontForContentSizeCategory = true
        rank.textAlignment = .center
        rank.widthAnchor.constraint(greaterThanOrEqualToConstant: 20).isActive = true
        rank.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        rank.setContentCompressionResistancePriority(.required, for: .horizontal)
        var content = UIListContentConfiguration.subtitleCell()
        content.text = provider.title
        content.textProperties.font = .preferredFont(forTextStyle: .subheadline)
        content.textProperties.numberOfLines = 0
        content.secondaryText = String(localized: "\(provider.services.count) nodes")
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption2)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 0
        content.textToSecondaryTextVerticalPadding = 1
        content.directionalLayoutMargins = .zero
        installCDNStack([rank, provider.cdnMark(), UIListContentView(configuration: content)])
        accessibilityLabel = [content.text, content.secondaryText].compactMap { $0 }.joined(separator: ", ")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func updateRank(in order: [CDNProvider]) {
        guard let index = order.firstIndex(of: provider) else { return }
        rank.text = String(index + 1)
        rank.textColor = index == 0 ? .biliAccent : .secondaryLabel
        accessibilityValue = rank.text
    }
}
