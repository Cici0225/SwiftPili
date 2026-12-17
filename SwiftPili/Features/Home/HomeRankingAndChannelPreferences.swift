import Foundation
import Observation
import UIKit

enum HomeRankingPartition: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case anime
    case guochuang
    case music
    case dance
    case game
    case knowledge
    case tech
    case sports
    case car
    case life
    case food
    case animal
    case kichiku
    case fashion
    case entertainment
    case cinephile
    case original
    case rookie

    var id: String { rawValue }

    var rid: Int {
        switch self {
        case .all, .original, .rookie: 0
        case .anime: 1
        case .guochuang: 168
        case .music: 3
        case .dance: 129
        case .game: 4
        case .knowledge: 36
        case .tech: 188
        case .sports: 234
        case .car: 223
        case .life: 160
        case .food: 211
        case .animal: 217
        case .kichiku: 119
        case .fashion: 155
        case .entertainment: 5
        case .cinephile: 181
        }
    }

    var apiType: String {
        switch self {
        case .original: "origin"
        case .rookie: "rookie"
        default: "all"
        }
    }

    var label: String {
        switch self {
        case .all: String(localized: "All")
        case .anime: String(localized: "Anime")
        case .guochuang: String(localized: "Guochuang")
        case .music: String(localized: "Music")
        case .dance: String(localized: "Dance")
        case .game: String(localized: "Games")
        case .knowledge: String(localized: "Knowledge")
        case .tech: String(localized: "Tech")
        case .sports: String(localized: "Sports")
        case .car: String(localized: "Auto")
        case .life: String(localized: "Life")
        case .food: String(localized: "Food")
        case .animal: String(localized: "Animals")
        case .kichiku: String(localized: "Kichiku")
        case .fashion: String(localized: "Fashion")
        case .entertainment: String(localized: "Entertainment")
        case .cinephile: String(localized: "Cinephile")
        case .original: String(localized: "Original")
        case .rookie: String(localized: "Rookie")
        }
    }
}

@MainActor
@Observable
final class HomeChannelPreferences {
    static let orderDefaultsKey = "home_section_order_v1"
    static let hiddenDefaultsKey = "home_section_hidden_v1"
    static let shared = HomeChannelPreferences()

    private(set) var orderedSections: [HomeSection]
    private(set) var hiddenSections: Set<HomeSection>

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loadedOrder = Self.loadOrder(from: defaults)
        let loadedHidden = Self.loadHidden(from: defaults, order: loadedOrder)
        self.orderedSections = loadedOrder
        self.hiddenSections = loadedHidden
    }

    var visibleSections: [HomeSection] {
        let visible = orderedSections.filter { !hiddenSections.contains($0) }
        return visible.isEmpty ? [.recommend] : visible
    }

    func isVisible(_ section: HomeSection) -> Bool {
        !hiddenSections.contains(section)
    }

    func canHide(_ section: HomeSection) -> Bool {
        guard isVisible(section) else { return true }
        return visibleSections.count > 1
    }

    func setVisible(_ visible: Bool, for section: HomeSection) {
        if visible {
            hiddenSections.remove(section)
        } else {
            guard canHide(section) else { return }
            hiddenSections.insert(section)
        }
        persist()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !source.isEmpty, source.allSatisfy(orderedSections.indices.contains),
              (0...orderedSections.count).contains(destination) else { return }
        let moving = source.map { orderedSections[$0] }
        var remaining = orderedSections.enumerated().compactMap { source.contains($0.offset) ? nil : $0.element }
        remaining.insert(contentsOf: moving, at: destination - source.count(in: 0..<destination))
        orderedSections = remaining
        persist()
    }

    func resetToDefault() {
        orderedSections = HomeSection.allCases
        hiddenSections = []
        persist()
    }

    func reloadFromDefaults() {
        let order = Self.loadOrder(from: defaults)
        orderedSections = order
        hiddenSections = Self.loadHidden(from: defaults, order: order)
    }

    private func persist() {
        defaults.set(orderedSections.map(\.rawValue), forKey: Self.orderDefaultsKey)
        defaults.set(hiddenSections.map(\.rawValue).sorted(), forKey: Self.hiddenDefaultsKey)
    }

    private static func loadOrder(from defaults: UserDefaults) -> [HomeSection] {
        let saved = defaults.stringArray(forKey: orderDefaultsKey) ?? []
        var result: [HomeSection] = []
        var seen: Set<HomeSection> = []
        for raw in saved {
            if let section = HomeSection(rawValue: raw), seen.insert(section).inserted {
                result.append(section)
            }
        }
        for fallback in HomeSection.allCases where seen.insert(fallback).inserted {
            result.append(fallback)
        }
        return result
    }

    private static func loadHidden(
        from defaults: UserDefaults,
        order: [HomeSection]
    ) -> Set<HomeSection> {
        let saved = defaults.stringArray(forKey: hiddenDefaultsKey) ?? []
        var hidden = Set(saved.compactMap(HomeSection.init(rawValue:)))
        if order.allSatisfy({ hidden.contains($0) }) {
            hidden.remove(.recommend)
        }
        return hidden
    }
}

@MainActor
final class HomeChannelEditor: UITableViewController {
    private let preferences: HomeChannelPreferences
    var onDone: (() -> Void)?

    init(preferences: HomeChannelPreferences = .shared) {
        self.preferences = preferences
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Customize Home Channels")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.onDone?()
        })
        tableView.allowsSelectionDuringEditing = true
        tableView.isEditing = true
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? preferences.orderedSections.count : 1
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? String(localized: "Channels & Order") : nil
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0 ? String(localized: "Drag to reorder channels or toggle them off. At least one channel must remain visible.") : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        content.textProperties.numberOfLines = 0
        if path.section == 0 {
            let channel = preferences.orderedSections[path.row]
            content.text = channel.title
            content.image = UIImage(systemName: channel.icon)
            content.imageProperties.tintColor = .biliAccent
            cell.selectionStyle = .none
            cell.showsReorderControl = true
            let toggle = UISwitch()
            toggle.accessibilityLabel = channel.title
            toggle.isOn = preferences.isVisible(channel)
            toggle.isEnabled = !toggle.isOn || preferences.canHide(channel)
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let self, let toggle else { return }
                preferences.setVisible(toggle.isOn, for: channel)
                self.tableView.reloadData()
            }, for: .valueChanged)
            cell.editingAccessoryView = toggle
        } else {
            content.text = String(localized: "Reset to Default")
            content.textProperties.color = .systemRed
            cell.accessibilityTraits.insert(.button)
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard path.section == 1 else { return }
        preferences.resetToDefault()
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, editingStyleForRowAt path: IndexPath) -> UITableViewCell.EditingStyle { .none }
    override func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt path: IndexPath) -> Bool { false }
    override func tableView(_ tableView: UITableView, canMoveRowAt path: IndexPath) -> Bool { path.section == 0 }
    override func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt source: IndexPath,
                            toProposedIndexPath proposed: IndexPath) -> IndexPath {
        proposed.section == 0 ? proposed : IndexPath(row: preferences.orderedSections.count - 1, section: 0)
    }

    override func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to destination: IndexPath) {
        guard source.section == 0, destination.section == 0 else { return }
        preferences.move(fromOffsets: IndexSet(integer: source.row),
                         toOffset: destination.row + (source.row < destination.row ? 1 : 0))
    }
}
