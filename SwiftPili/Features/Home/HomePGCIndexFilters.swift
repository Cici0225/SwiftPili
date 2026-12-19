import Foundation
import UIKit

// MARK: - PGC Index Condition Models

enum PGCIndexSortDirection: String, CaseIterable, Hashable, Sendable {
    case descending = "0"
    case ascending = "1"

    static func normalize(_ raw: String?) -> String {
        guard let raw else { return descending.rawValue }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "asc", "ascending":
            return ascending.rawValue
        default:
            return descending.rawValue
        }
    }

    var toggled: Self {
        self == .descending ? .ascending : .descending
    }

    var label: String {
        switch self {
        case .descending: String(localized: "Descending")
        case .ascending: String(localized: "Ascending")
        }
    }

    var symbolName: String {
        switch self {
        case .descending: "arrow.down"
        case .ascending: "arrow.up"
        }
    }
}

struct PGCIndexOrderOption: Decodable, Equatable, Hashable, Sendable, Identifiable {
    let field: String
    let name: String
    let defaultSort: String?

    var id: String { field }

    enum CodingKeys: String, CodingKey {
        case field
        case name
        case sort
    }

    init(field: String, name: String, defaultSort: String? = nil) {
        self.field = field.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let defaultSort = defaultSort?.trimmingCharacters(in: .whitespacesAndNewlines),
           !defaultSort.isEmpty {
            self.defaultSort = PGCIndexSortDirection.normalize(defaultSort)
        } else {
            self.defaultSort = nil
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawField = Self.decodeFlexibleString(in: container, forKey: .field) ?? ""
        let rawName = (try? container.decode(String.self, forKey: .name)) ?? ""
        let rawSort = Self.decodeFlexibleString(in: container, forKey: .sort)
        self.init(field: rawField, name: rawName, defaultSort: rawSort)
    }

    private static func decodeFlexibleString(
        in container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> String? {
        if let stringValue = try? container.decodeIfPresent(String.self, forKey: key) {
            return stringValue
        }
        if let intValue = try? container.decodeIfPresent(Int.self, forKey: key) {
            return String(intValue)
        }
        return nil
    }
}

struct PGCIndexFilterValue: Decodable, Equatable, Hashable, Sendable, Identifiable {
    let keyword: String
    let name: String

    var id: String { keyword }
    var isAllOption: Bool {
        keyword.isEmpty || keyword == PGCIndexFilterSelection.allKeyword
    }

    enum CodingKeys: String, CodingKey {
        case keyword
        case id
        case name
    }

    init(keyword: String, name: String) {
        self.keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawKeyword = Self.decodeFlexibleString(in: container, forKey: .keyword)
            ?? Self.decodeFlexibleString(in: container, forKey: .id)
            ?? ""
        let rawName = (try? container.decode(String.self, forKey: .name)) ?? ""
        self.init(keyword: rawKeyword, name: rawName)
    }

    private static func decodeFlexibleString(
        in container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> String? {
        if let stringValue = try? container.decodeIfPresent(String.self, forKey: key) {
            return stringValue
        }
        if let intValue = try? container.decodeIfPresent(Int.self, forKey: key) {
            return String(intValue)
        }
        return nil
    }
}

struct PGCIndexFilterGroup: Decodable, Equatable, Hashable, Sendable, Identifiable {
    let field: String
    let name: String
    let values: [PGCIndexFilterValue]

    var id: String { field }

    var allOption: PGCIndexFilterValue? {
        values.first(where: \.isAllOption)
    }

    func value(for keyword: String) -> PGCIndexFilterValue? {
        values.first(where: { $0.keyword == keyword })
    }

    enum CodingKeys: String, CodingKey {
        case field
        case name
        case values
    }

    init(field: String, name: String, values: [PGCIndexFilterValue]) {
        self.field = field.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var seenKeywords: Set<String> = []
        self.values = values.filter { option in
            !option.keyword.isEmpty
                && !option.name.isEmpty
                && seenKeywords.insert(option.keyword).inserted
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawField = (try? container.decode(String.self, forKey: .field)) ?? ""
        let rawName = (try? container.decode(String.self, forKey: .name)) ?? ""
        let rawValues = (try? container.decodeIfPresent([PGCIndexFilterValue].self, forKey: .values)) ?? []
        self.init(field: rawField, name: rawName, values: rawValues)
    }
}

struct PGCIndexConditionResult: Decodable, Equatable, Hashable, Sendable {
    let order: [PGCIndexOrderOption]
    let filter: [PGCIndexFilterGroup]

    var defaultOrderOption: PGCIndexOrderOption? { order.first }
    var defaultOrderField: String? { order.first?.field }

    var usableFilterGroups: [PGCIndexFilterGroup] {
        filter.filter { !$0.field.isEmpty && !$0.name.isEmpty && !$0.values.isEmpty }
    }

    var hasOptions: Bool {
        !order.isEmpty || !usableFilterGroups.isEmpty
    }

    func orderOption(for field: String?) -> PGCIndexOrderOption? {
        if let trimmed = field?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmed.isEmpty,
           let matched = order.first(where: { $0.field == trimmed }) {
            return matched
        }
        return order.first
    }

    func filterGroup(for field: String) -> PGCIndexFilterGroup? {
        usableFilterGroups.first(where: { $0.field == field })
    }

    enum CodingKeys: String, CodingKey {
        case order
        case filter
    }

    init(
        order: [PGCIndexOrderOption] = [],
        filter: [PGCIndexFilterGroup] = []
    ) {
        var seenOrders: Set<String> = []
        self.order = order.filter { option in
            !option.field.isEmpty
                && !option.name.isEmpty
                && seenOrders.insert(option.field).inserted
        }
        var seenFields: Set<String> = []
        self.filter = filter.filter { group in
            !group.field.isEmpty
                && !group.name.isEmpty
                && !group.values.isEmpty
                && seenFields.insert(group.field).inserted
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawOrders = (try? container.decodeIfPresent([PGCIndexOrderOption].self, forKey: .order)) ?? []
        let rawFilters = (try? container.decodeIfPresent([PGCIndexFilterGroup].self, forKey: .filter)) ?? []
        self.init(order: rawOrders, filter: rawFilters)
    }
}

// MARK: - Filter Selection State

struct PGCIndexFilterSelection: Equatable, Hashable, Sendable {
    static let defaultSort = PGCIndexSortDirection.descending.rawValue
    static let ascendingSort = PGCIndexSortDirection.ascending.rawValue
    static let allKeyword = "-1"

    var order: String? {
        didSet {
            let trimmed = order?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = (trimmed?.isEmpty == false) ? trimmed : nil
            if order != normalized {
                order = normalized
            }
        }
    }

    var sort: String {
        didSet {
            let normalized = PGCIndexSortDirection.normalize(sort)
            if sort != normalized {
                sort = normalized
            }
        }
    }

    var selectedValues: [String: String] {
        didSet {
            let sanitized = Self.sanitizeValues(selectedValues)
            if selectedValues != sanitized {
                selectedValues = sanitized
            }
        }
    }

    init(
        order: String? = nil,
        sort: String = PGCIndexFilterSelection.defaultSort,
        selectedValues: [String: String] = [:]
    ) {
        let trimmedOrder = order?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.order = (trimmedOrder?.isEmpty == false) ? trimmedOrder : nil
        self.sort = PGCIndexSortDirection.normalize(sort)
        self.selectedValues = Self.sanitizeValues(selectedValues)
    }

    var sortDirection: PGCIndexSortDirection {
        PGCIndexSortDirection(rawValue: PGCIndexSortDirection.normalize(sort)) ?? .descending
    }

    var activeFilters: [String: String] {
        Self.sanitizeValues(selectedValues)
    }

    var activeFilterCount: Int {
        activeFilters.count
    }

    var isDefault: Bool {
        order == nil && sortDirection == .descending && activeFilterCount == 0
    }

    var isOrderCustomized: Bool {
        order != nil || sortDirection != .descending
    }

    var effectiveSortForQuery: String? {
        guard order != nil || sortDirection != .descending else { return nil }
        return sortDirection.rawValue
    }

    var queryParameters: [String: String] {
        var params = activeFilters
        if let order, !order.isEmpty {
            params["order"] = order
        }
        if let effectiveSort = effectiveSortForQuery {
            params["sort"] = effectiveSort
        }
        return params
    }

    var cacheKey: String {
        let filterPart = activeFilters
            .sorted(by: { $0.key < $1.key })
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "&")
        return "order=\(order ?? "")&sort=\(sortDirection.rawValue)&filters=\(filterPart)"
    }

    func resolvedOrderForQuery(with condition: PGCIndexConditionResult?) -> String? {
        if let order, !order.isEmpty {
            return order
        }
        if sortDirection != .descending {
            return condition?.defaultOrderField
        }
        return nil
    }

    func selectedValue(for field: String) -> String? {
        let key = field.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        return activeFilters[key]
    }

    mutating func setValue(_ keyword: String?, for field: String) {
        let key = field.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        guard let trimmed = keyword?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != Self.allKeyword else {
            selectedValues.removeValue(forKey: key)
            return
        }
        selectedValues[key] = trimmed
    }

    mutating func setOrder(_ field: String?, defaultOrder: String? = nil) {
        let trimmed = field?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty else {
            order = nil
            return
        }
        if let defaultOrder = defaultOrder?.trimmingCharacters(in: .whitespacesAndNewlines),
           trimmed == defaultOrder {
            order = nil
        } else {
            order = trimmed
        }
    }

    mutating func setSortDirection(_ direction: PGCIndexSortDirection) {
        sort = direction.rawValue
    }

    mutating func toggleSortDirection() {
        sort = sortDirection.toggled.rawValue
    }

    mutating func reset() {
        order = nil
        sort = Self.defaultSort
        selectedValues = [:]
    }

    func reconciled(with condition: PGCIndexConditionResult) -> PGCIndexFilterSelection {
        var next = self
        if !condition.order.isEmpty, let currentOrder = next.order {
            let validOrderFields = Set(condition.order.map(\.field))
            if !validOrderFields.contains(currentOrder) || currentOrder == condition.defaultOrderField {
                next.order = nil
            }
        }
        let groupsByField = Dictionary(
            uniqueKeysWithValues: condition.usableFilterGroups.map { ($0.field, $0) }
        )
        if !groupsByField.isEmpty {
            var retained: [String: String] = [:]
            for (field, keyword) in next.activeFilters {
                if let group = groupsByField[field],
                   group.values.contains(where: { $0.keyword == keyword && !$0.isAllOption }) {
                    retained[field] = keyword
                }
            }
            next.selectedValues = retained
        }
        return next
    }

    private static func sanitizeValues(_ raw: [String: String]) -> [String: String] {
        var cleaned: [String: String] = [:]
        cleaned.reserveCapacity(raw.count)
        for (rawKey, rawValue) in raw {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !value.isEmpty, value != allKeyword else { continue }
            cleaned[key] = value
        }
        return cleaned
    }
}

// MARK: - Quick Filter Prioritization

enum PGCIndexFilterBarLayout {
    static let quickFieldPriority: [String] = [
        "is_finish",
        "year",
        "release_date",
        "style_id",
        "area",
        "season_status",
        "season_version",
        "season_month",
        "spoken_language_type",
        "copyright",
    ]

    static func quickFilterGroups(
        from condition: PGCIndexConditionResult,
        selection: PGCIndexFilterSelection,
        maxCount: Int = 5
    ) -> [PGCIndexFilterGroup] {
        let groups = condition.usableFilterGroups
        guard maxCount > 0 else { return [] }
        guard groups.count > maxCount else { return groups }

        let priorityIndex: [String: Int] = Dictionary(
            uniqueKeysWithValues: quickFieldPriority.enumerated().map { ($1, $0) }
        )
        let sorted = groups.enumerated().sorted { lhs, rhs in
            let lhsActive = selection.selectedValue(for: lhs.element.field) != nil
            let rhsActive = selection.selectedValue(for: rhs.element.field) != nil
            if lhsActive != rhsActive { return lhsActive }

            let lhsRank = priorityIndex[lhs.element.field] ?? Int.max
            let rhsRank = priorityIndex[rhs.element.field] ?? Int.max
            if lhsRank != rhsRank { return lhsRank < rhsRank }

            return lhs.offset < rhs.offset
        }
        return Array(sorted.prefix(maxCount).map(\.element))
    }
}

// MARK: - Compact Horizontal Filter Bar

@MainActor
final class PGCIndexFilterBar: UIStackView {
    var onSelectionChange: ((PGCIndexFilterSelection) -> Void)?
    var onOpen: (() -> Void)?
    private let order = UIButton(type: .system)
    private let reset = UIButton(type: .system)
    private let filters = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        trackDivisionLayout()
        spacing = AppSpacing.block
        isLayoutMarginsRelativeArrangement = true
        let inset = UIKitFeedLayoutMetrics.horizontalInset
        directionalLayoutMargins = .init(top: 0, leading: inset, bottom: 0, trailing: inset)
        for item in [order, reset, UIView(), filters] { addArrangedSubview(item) }
        for button in [order, reset, filters] {
            button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        }
        order.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        order.showsMenuAsPrimaryAction = true
        filters.accessibilityIdentifier = "pgcIndex.allFilters"
        reset.accessibilityIdentifier = "pgcIndex.resetFilters"
        filters.addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .touchUpInside)
        reset.addAction(UIAction { [weak self] _ in self?.onSelectionChange?(.init()) }, for: .touchUpInside)
        configure(condition: nil, selection: .init())
    }

    required init(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        setFeedMargins(FeedColumnPolicy.feedMargin(for: bounds.width, divided: activeVerticalDivision != nil))
        super.layoutSubviews()
    }

    func configure(condition: PGCIndexConditionResult?, selection: PGCIndexFilterSelection) {
        let available = condition?.hasOptions == true
        order.isHidden = available && condition?.order.isEmpty == true
        filters.isHidden = available && condition?.usableFilterGroups.isEmpty == true
        order.isEnabled = available
        filters.isEnabled = available
        reset.isHidden = !available || selection.isDefault
        reset.configuration = chip(String(localized: "Reset"), icon: "arrow.counterclockwise")
        let count = selection.activeFilterCount
        let title = String(localized: "Filters")
        filters.configuration = chip(count > 0 ? "\(title) \(count)" : title, icon: "slider.horizontal.3", active: count > 0)
        let current = condition?.orderOption(for: selection.order)
        order.configuration = chip(current?.name ?? String(localized: "Sort"), icon: selection.sortDirection.symbolName,
                                   active: selection.isOrderCustomized)
        order.accessibilityValue = selection.sortDirection.label
        guard let condition, !condition.order.isEmpty else { order.menu = nil; return }
        let orders = condition.order.map { option in
            UIAction(title: option.name, state: option.field == current?.field ? .on : .off) { [weak self] _ in
                var next = selection
                next.setOrder(option.field, defaultOrder: condition.defaultOrderField)
                self?.onSelectionChange?(next)
            }
        }
        let directions = PGCIndexSortDirection.allCases.map { direction in
            UIAction(title: direction.label, image: UIImage(systemName: direction.symbolName),
                     state: direction == selection.sortDirection ? .on : .off) { [weak self] _ in
                var next = selection
                next.setSortDirection(direction)
                self?.onSelectionChange?(next)
            }
        }
        order.menu = UIMenu(children: [
            UIMenu(title: String(localized: "Sort By"), options: .displayInline, children: orders),
            UIMenu(title: String(localized: "Sort Direction"), options: .displayInline, children: directions),
        ])
    }

    private func chip(_ title: String, icon: String, active: Bool = false) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.image = UIImage(systemName: icon)
        config.preferredSymbolConfigurationForImage = .init(textStyle: .caption2)
        config.imagePadding = 5
        config.baseForegroundColor = active ? .biliAccent : .secondaryLabel
        config.contentInsets = .init(top: 6, leading: 2, bottom: 6, trailing: 2)
        config.titleLineBreakMode = .byTruncatingTail
        config.titleTextAttributesTransformer = .init { incoming in
            var attributes = incoming
            attributes.font = UIFont.preferredFont(forTextStyle: .footnote)
            return attributes
        }
        return config
    }
}

// MARK: - Full Filter Sheet

@MainActor
final class PGCIndexFilterSheet: UIViewController {
    private let condition: PGCIndexConditionResult
    private(set) var draft: PGCIndexFilterSelection
    private let done: () -> Void
    private let scroll = UIScrollView()
    private var groups: [(title: UILabel, options: [UIButton])] = []

    init(condition: PGCIndexConditionResult, selection: PGCIndexFilterSelection, done: @escaping () -> Void) {
        self.condition = condition
        draft = selection
        self.done = done
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = String(localized: "All Filters")
        navigationItem.leftBarButtonItem = UIBarButtonItem(primaryAction: UIAction(title: String(localized: "Reset")) {
            [weak self] _ in self?.draft.reset(); self?.updateSelection()
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.done()
        })
        view.addSubview(scroll)
        if !condition.order.isEmpty {
            addGroup(String(localized: "Sort By"), condition.order, title: \.name, selected: { [condition] draft, option in
                condition.orderOption(for: draft.order)?.field == option.field
            }, choose: { [condition] draft, option in
                draft.setOrder(option.field, defaultOrder: condition.defaultOrderField)
            })
            addGroup(String(localized: "Sort Direction"), PGCIndexSortDirection.allCases, title: \.label,
                     selected: { $0.sortDirection == $1 }, choose: { $0.setSortDirection($1) })
        }
        for group in condition.usableFilterGroups {
            addGroup(group.name, group.values, title: \.name, selected: { draft, option in
                let value = draft.selectedValue(for: group.field)
                return value == nil ? option.isAllOption : value == option.keyword
            }, choose: { draft, option in
                let current = draft.selectedValue(for: group.field)
                draft.setValue(current == option.keyword ? nil : option.keyword, for: group.field)
            })
        }
        updateSelection()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (sheet: PGCIndexFilterSheet, _) in
            sheet.updateSelection()
        }
    }

    private func addGroup<T>(_ name: String, _ values: [T], title: KeyPath<T, String>,
                             selected: @escaping (PGCIndexFilterSelection, T) -> Bool,
                             choose: @escaping (inout PGCIndexFilterSelection, T) -> Void) {
        let label = UILabel()
        label.text = name
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.accessibilityTraits.insert(.header)
        scroll.addSubview(label)
        let buttons = values.map { value in
            let button = UIButton(type: .system)
            let name = value[keyPath: title]
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                choose(&draft, value)
                updateSelection()
            }, for: .touchUpInside)
            button.configurationUpdateHandler = { [weak self] button in
                guard let self else { return }
                let active = selected(draft, value)
                var config = active ? UIButton.Configuration.filled() : .gray()
                config.title = name
                config.cornerStyle = .capsule
                config.baseBackgroundColor = active ? .biliAccent : .secondarySystemFill
                config.baseForegroundColor = active ? .white : .label
                config.titleTextAttributesTransformer = .init { incoming in
                    var attributes = incoming
                    attributes.font = UIFont.preferredFont(forTextStyle: .subheadline)
                    return attributes
                }
                button.configuration = config
                if active { button.accessibilityTraits.insert(.selected) }
                else { button.accessibilityTraits.remove(.selected) }
            }
            scroll.addSubview(button)
            return button
        }
        groups.append((label, buttons))
    }

    private func updateSelection() {
        navigationItem.leftBarButtonItem?.isEnabled = !draft.isDefault
        for group in groups { for button in group.options { button.updateConfiguration() } }
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scroll.frame = view.bounds.inset(by: view.safeAreaInsets)
        let inset = AppSpacing.l
        let width = max(1, scroll.bounds.width - 2 * inset)
        let limit = CGSize(width: width, height: .greatestFiniteMagnitude)
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        var y = inset
        for (label, buttons) in groups {
            label.frame = CGRect(x: inset, y: y, width: width, height: ceil(label.sizeThatFits(limit).height))
            y = label.frame.maxY + AppSpacing.s
            var x: CGFloat = 0, rowHeight: CGFloat = 0
            for button in buttons {
                let size = button.sizeThatFits(limit)
                let w = min(width, ceil(size.width)), h = max(40, ceil(size.height))
                if x > 0, x + w > width {
                    x = 0
                    y += rowHeight + AppSpacing.s
                    rowHeight = 0
                }
                button.frame = CGRect(x: inset + (rtl ? width - x - w : x), y: y, width: w, height: h)
                rowHeight = max(rowHeight, h)
                x += w + AppSpacing.s
            }
            y += rowHeight + inset
        }
        scroll.contentSize = CGSize(width: scroll.bounds.width, height: y)
    }
}
