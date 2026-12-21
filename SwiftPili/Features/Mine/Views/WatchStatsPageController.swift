import Charts
import Observation
import SwiftUI
import UIKit

/// Local watch statistics and the daily limit, opened from Watch History.
@MainActor
final class WatchStatsPageController: UITableViewController {
	enum Section: Int, CaseIterable {
		case summary, subjects, kinds, limit, reset
	}

	private let store: WatchTimeStore
	private let binder = ObservationBinder<Int>()
	private var week: [WatchTimeStore.DayRecord] = []
	private var subjects: [WatchTimeStore.SubjectTally] = []
	private var kinds: [(kind: WatchKind, seconds: Double)] = []

	init(store: WatchTimeStore = .shared) {
		self.store = store
		super.init(style: .insetGrouped)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func viewDidLoad() {
		super.viewDidLoad()
		title = String(localized: "Watch Statistics")
		navigationItem.largeTitleDisplayMode = .never
		tableView.backgroundColor = .systemGroupedBackground
		tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
		binder.start(derive: { [store] in
			var hasher = Hasher()
			hasher.combine(store.days.count)
			hasher.combine(store.today().seconds.rounded())
			hasher.combine(store.dailyLimitMinutes)
			hasher.combine(store.limitAction)
			return hasher.finalize()
		}, apply: { [weak self] _, _ in self?.reload() })
	}

	override func viewWillAppear(_ animated: Bool) {
		super.viewWillAppear(animated)
		store.flush()
		binder.resume()
	}

	override func viewWillDisappear(_ animated: Bool) {
		super.viewWillDisappear(animated)
		binder.suspend()
		store.save(force: true)
	}

	func reload() {
		week = store.recentDays(7)
		subjects = store.topSubjects(in: week)
		kinds = store.kindTotals(in: week)
		tableView.reloadData()
	}

	override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

	override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
		switch Section(rawValue: section) {
		case .summary: 1
		case .subjects: max(1, subjects.count)
		case .kinds: max(1, kinds.count)
		case .limit: store.dailyLimitMinutes > 0 ? 2 : 1
		case .reset: 1
		case nil: 0
		}
	}

	override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
		switch Section(rawValue: section) {
		case .summary: String(localized: "Last 7 Days")
		case .subjects: String(localized: "Top Creators & Series")
		case .kinds: String(localized: "Content Types")
		case .limit: String(localized: "Daily Limit")
		case .reset, nil: nil
		}
	}

	override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
		switch Section(rawValue: section) {
		case .limit: String(localized: "Statistics stay on this device. Pausing at the limit allows 15 more minutes each time you resume.")
		default: nil
		}
	}

	override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
		let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
		cell.accessoryView = nil
		cell.accessoryType = .none
		cell.selectionStyle = .none
		switch Section(rawValue: indexPath.section) {
		case .summary:
			let today = store.today().seconds
			let total = week.reduce(0) { $0 + $1.seconds }
			let bars = week.map { WatchStatsChart.Bar(day: Self.weekday($0.day), minutes: $0.seconds / 60) }
			cell.contentConfiguration = UIHostingConfiguration {
				WatchStatsChart(today: today, weekTotal: total, bars: bars)
			}
		case .subjects:
			var config = UIListContentConfiguration.valueCell()
			if subjects.indices.contains(indexPath.row) {
				let tally = subjects[indexPath.row]
				config.text = tally.title.isEmpty ? String(localized: "Unknown") : tally.title
				config.secondaryText = WatchTimeStore.formatted(tally.seconds)
				config.image = UIImage(systemName: "\(indexPath.row + 1).circle.fill")
				config.imageProperties.tintColor = .biliAccent
			} else {
				config.text = String(localized: "No data yet")
				config.textProperties.color = .secondaryLabel
			}
			cell.contentConfiguration = config
		case .kinds:
			var config = UIListContentConfiguration.valueCell()
			if kinds.indices.contains(indexPath.row) {
				let entry = kinds[indexPath.row]
				config.text = entry.kind.localizedTitle
				config.secondaryText = WatchTimeStore.formatted(entry.seconds)
				config.image = UIImage(systemName: entry.kind.symbol)
			} else {
				config.text = String(localized: "No data yet")
				config.textProperties.color = .secondaryLabel
			}
			cell.contentConfiguration = config
		case .limit:
			var config = UIListContentConfiguration.valueCell()
			if indexPath.row == 0 {
				config.text = String(localized: "Daily Limit")
				config.image = UIImage(systemName: "hourglass")
				cell.accessoryView = menuButton(
					title: Self.limitLabel(store.dailyLimitMinutes),
					actions: WatchTimeStore.limitChoices.map { minutes in
						UIAction(title: Self.limitLabel(minutes), state: minutes == store.dailyLimitMinutes ? .on : .off) {
							[store] _ in store.dailyLimitMinutes = minutes
						}
					}
				)
			} else {
				config.text = String(localized: "When Limit Is Reached")
				config.image = UIImage(systemName: "pause.circle")
				cell.accessoryView = menuButton(
					title: store.limitAction.localizedTitle,
					actions: WatchLimitAction.allCases.map { action in
						UIAction(title: action.localizedTitle, state: action == store.limitAction ? .on : .off) {
							[store] _ in store.limitAction = action
						}
					}
				)
			}
			cell.contentConfiguration = config
		case .reset:
			var config = UIListContentConfiguration.cell()
			config.text = String(localized: "Clear Statistics")
			config.textProperties.color = .systemRed
			config.textProperties.alignment = .center
			cell.selectionStyle = .default
			cell.contentConfiguration = config
		case nil:
			break
		}
		return cell
	}

	override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
		tableView.deselectRow(at: indexPath, animated: true)
		guard Section(rawValue: indexPath.section) == .reset else { return }
		let alert = UIAlertController(title: String(localized: "Clear all watch statistics?"), message: nil,
									  preferredStyle: .actionSheet)
		alert.addAction(UIAlertAction(title: String(localized: "Clear Statistics"), style: .destructive) { [store] _ in
			store.clear()
		})
		alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
		alert.popoverPresentationController?.sourceView = tableView.cellForRow(at: indexPath)
		present(alert, animated: true)
	}

	private func menuButton(title: String, actions: [UIAction]) -> UIButton {
		var configuration = UIButton.Configuration.plain()
		configuration.title = title
		configuration.image = UIImage(systemName: "chevron.up.chevron.down")
		configuration.imagePlacement = .trailing
		configuration.imagePadding = 4
		configuration.preferredSymbolConfigurationForImage = .init(textStyle: .caption2)
		let button = UIButton(configuration: configuration)
		button.menu = UIMenu(options: .singleSelection, children: actions)
		button.showsMenuAsPrimaryAction = true
		button.tintColor = .secondaryLabel
		button.sizeToFit()
		return button
	}

	static func limitLabel(_ minutes: Int) -> String {
		guard minutes > 0 else { return String(localized: "Off") }
		return WatchTimeStore.formatted(Double(minutes * 60))
	}

	private static func weekday(_ key: String) -> String {
		let parser = DateFormatter()
		parser.calendar = Calendar(identifier: .gregorian)
		parser.dateFormat = "yyyy-MM-dd"
		guard let date = parser.date(from: key) else { return key }
		return date.formatted(.dateTime.weekday(.abbreviated))
	}
}

struct WatchStatsChart: View {
	struct Bar: Identifiable {
		let day: String
		let minutes: Double
		var id: String { day }
	}

	let today: Double
	let weekTotal: Double
	let bars: [Bar]

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(alignment: .firstTextBaseline) {
				VStack(alignment: .leading, spacing: 2) {
					Text("Today")
						.font(.footnote)
						.foregroundStyle(.secondary)
					Text(WatchTimeStore.formatted(today))
						.font(.title2.weight(.semibold))
						.monospacedDigit()
				}
				Spacer()
				VStack(alignment: .trailing, spacing: 2) {
					Text("Daily Average")
						.font(.footnote)
						.foregroundStyle(.secondary)
					Text(WatchTimeStore.formatted(weekTotal / 7))
						.font(.headline)
						.monospacedDigit()
				}
			}
			Chart(bars) { bar in
				BarMark(x: .value("Day", bar.day), y: .value("Minutes", bar.minutes))
					.foregroundStyle(Color.biliAccent.gradient)
					.cornerRadius(4)
			}
			.chartYAxis {
				AxisMarks(position: .leading) { value in
					AxisGridLine()
					AxisValueLabel {
						if let minutes = value.as(Double.self) { Text(WatchTimeStore.formatted(minutes * 60)) }
					}
				}
			}
			.frame(height: 160)
			.accessibilityLabel(Text("Daily watch time for the last 7 days"))
		}
		.padding(.vertical, 6)
	}
}
