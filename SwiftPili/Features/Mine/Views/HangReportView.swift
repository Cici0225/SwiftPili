import Observation
import UIKit

@MainActor @Observable
final class HangReportPageState {
    private(set) var entries: [HangReportStore.Entry] = []
    private(set) var copied = false
    private(set) var revision = 0

    func refresh() {
        copied = false
        revision &+= 1
    }

    func load(read: @MainActor () async -> [HangReportStore.Entry] = {
        await Task.detached(priority: .userInitiated) { HangReportStore.shared.entries() }.value
    }) async {
        let requested = revision
        let loaded = await read()
        guard !Task.isCancelled, requested == revision else { return }
        if entries != loaded {
            copied = false
            entries = loaded
        }
    }

    func copyAll(_ write: (String) -> Void) {
        guard !entries.isEmpty else { return }
        write(entries.map { "captured \($0.capturedAt.formatted(date: .abbreviated, time: .standard))\n\($0.text)" }
            .joined(separator: "\n\n----\n\n"))
        copied = true
    }
}

@MainActor
final class HangReportPageController: UITableViewController {
    private var entries: [HangReportStore.Entry] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.allowsSelection = false
        tableView.separatorStyle = .none
        tableView.estimatedRowHeight = 180
        tableView.register(HangReportCell.self, forCellReuseIdentifier: "report")
        updateEmptyState()
    }

    func display(_ loaded: [HangReportStore.Entry]) {
        guard entries != loaded else { return }
        entries = loaded
        guard isViewLoaded else { return }
        updateEmptyState()
        tableView.reloadData()
    }

    private func updateEmptyState() {
        guard entries.isEmpty else { contentUnavailableConfiguration = nil; return }
        var empty = UIContentUnavailableConfiguration.empty()
        empty.image = UIImage(systemName: "checkmark.shield")
        empty.text = String(localized: "No App Reports")
        empty.secondaryText = String(localized: "No hang, crash, or exit reports recorded.")
        contentUnavailableConfiguration = empty
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { entries.count }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let dequeued = tableView.dequeueReusableCell(withIdentifier: "report", for: path)
        guard let cell = dequeued as? HangReportCell, entries.indices.contains(path.row) else { return dequeued }
        cell.configure(entries[path.row], last: path.row == entries.count - 1)
        return cell
    }
}

@MainActor
private final class HangReportCell: UITableViewCell {
    private let timestamp = UILabel()
    private let report = UITextView()
    private let divider = UIView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        timestamp.font = .preferredFont(forTextStyle: .caption2)
        timestamp.adjustsFontForContentSizeCategory = true
        timestamp.textColor = .secondaryLabel
        timestamp.numberOfLines = 0
        report.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        report.isEditable = false
        report.isSelectable = true
        report.isScrollEnabled = false
        report.backgroundColor = .clear
        report.textContainerInset = .zero
        report.textContainer.lineFragmentPadding = 0
        divider.backgroundColor = AppDivider.standard.color
        for item in [timestamp, report, divider] {
            contentView.addSubview(item)
            item.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            timestamp.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            timestamp.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            timestamp.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            report.topAnchor.constraint(equalTo: timestamp.bottomAnchor, constant: 4),
            report.leadingAnchor.constraint(equalTo: timestamp.leadingAnchor),
            report.trailingAnchor.constraint(equalTo: timestamp.trailingAnchor),
            divider.topAnchor.constraint(equalTo: report.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: timestamp.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: timestamp.trailingAnchor),
            AppDivider.constraint(for: divider),
            divider.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ entry: HangReportStore.Entry, last: Bool) {
        timestamp.text = entry.capturedAt.formatted(date: .abbreviated, time: .standard)
        report.text = entry.text
        report.selectedRange = NSRange(location: 0, length: 0)
        divider.isHidden = last
    }
}
