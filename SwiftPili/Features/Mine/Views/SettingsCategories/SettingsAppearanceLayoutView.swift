import UIKit

extension SettingsCategoryController {
    func appearanceSections() -> [SettingsFormSection] {
        let defaults = UserDefaults.standard
        let theme = AccentStore.shared.theme
        let appearance = SettingsFormSection(String(localized: "Theme & Appearance"), [
            .menu(String(localized: "Appearance Mode"), "circle.lefthalf.filled", values: AppearanceMode.allCases,
                  selected: SettingsHubSummary().appearanceMode, label: SettingsHubSummary.appearanceLabel) {
                defaults.set($0.rawValue, forKey: AppearanceMode.storageKey)
            },
            .init(String(localized: "Color"), "paintpalette",
                  value: theme.map { String(localized: String.LocalizationValue($0.rawValue)) } ?? String(localized: "System (accent)"),
                  .link(.colors)),
            .menu(String(localized: "Detail Page Transition"), "rectangle.portrait.and.arrow.right",
                  values: DetailTransitionStyle.allCases, selected: DetailTransitionStyle.current, label: \.label) {
                DetailTransitionStyle.current = $0
            },
            .init(String(localized: "Ambient Mode"), "sun.haze", .toggle(experiments.ambientModeEnabled) { [experiments] in
                _ = experiments.setAmbientModeEnabled($0)
            }),
        ])
        let layout = HomeLayoutMode(rawValue: defaults.string(forKey: HomeLayoutMode.storageKey) ?? "") ?? .grid
        var feed: [SettingsFormRow] = [
            .menu(String(localized: "Homepage Layout"), "square.grid.2x2", values: HomeLayoutMode.allCases, selected: layout,
                  label: { $0 == .grid ? String(localized: "Grid") : String(localized: "List") }) {
                defaults.set($0.rawValue, forKey: HomeLayoutMode.storageKey)
            },
            .init(String(localized: "Grid Columns"), "rectangle.split.3x1", .link(.gridLayout)),
            .preference(String(localized: "Show Large First Video Card"), "rectangle.topthird.inset.filled",
                        key: HomeLayoutMode.showsHeroKey, fallback: true),
            .init(String(localized: "Customize Home Channels"), "slider.horizontal.3",
                  value: String(format: String(localized: "%lld visible"), HomeChannelPreferences.shared.visibleSections.count),
                  .link(.channels)),
        ]
        if DeviceCapability.supportsPadDetailSplit {
            feed.append(.menu(String(localized: "iPad Detail Layout"), "rectangle.split.2x1", values: [false, true],
                              selected: defaults.bool(forKey: DetailStagePreferences.startsInStageKey),
                              label: { $0 ? String(localized: "Direct Stage") : String(localized: "Hero First") }) {
                defaults.set($0, forKey: DetailStagePreferences.startsInStageKey)
            })
        }
        feed.append(.menu(String(localized: "Cover Aspect"), "rectangle.on.rectangle", values: CoverAspect.allCases,
                          selected: CoverAspect.current, label: \.label) {
            CoverAspect.current = $0
            CoverPresentationStore.shared.reload()
        })
        feed.append(.menu(String(localized: "Cover Display"), "aspectratio", values: CoverDisplayMode.allCases,
                          selected: CoverDisplayMode.current, label: \.label) {
            CoverDisplayMode.current = $0
            CoverPresentationStore.shared.reload()
        })
        let style = ShareCardStyle(rawValue: defaults.string(forKey: "share_card_style") ?? "") ?? .ambientDark
        let share = SettingsFormSection(String(localized: "Share Card"), [
            .menu(String(localized: "Share Card Style"), "rectangle.portrait.on.rectangle.portrait.angled",
                  values: ShareCardStyle.allCases, selected: style,
                  label: { $0 == .ambientDark ? String(localized: "Dark Glow") : String(localized: "Light Card") }) {
                defaults.set($0.rawValue, forKey: "share_card_style")
            },
            .preference(String(localized: "Include Intro on Share Card"), "text.alignleft", key: "share_card_includes_desc", fallback: true),
        ])
        return [appearance, .init(String(localized: "Feed & Layout"), feed), share]
    }
}

final class FeedGridSettingsController: UITableViewController {
    private var profile = FeedGridProfile.phonePortrait
    private var geometry: CGSize = .zero
    private var pane: CGFloat?
    private var width: CGFloat = 0
    private var automatic = 0

    func tearDown() {}

    override func viewDidLoad() {
        super.viewDidLoad()
        view.trackDivisionLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let canvas = view.window ?? view!
        let next = FeedGridProfile.current(view)
        let inset = FeedColumnPolicy.feedMargin(for: canvas.safeAreaLayoutGuide.layoutFrame.width,
                                                divided: canvas.activeVerticalDivision != nil)
        let bounds = canvas.safeAreaLayoutGuide.layoutFrame.insetBy(dx: inset, dy: 0)
        let half = canvas.activeVerticalDivision.map {
            min($0.minX - bounds.minX, bounds.maxX - $0.maxX) - AppSpacing.column / 2
        }.flatMap { $0 >= 150 ? $0 : nil }
        let count = FeedColumnPolicy.homeGridColumns(width: bounds.width, divided: half != nil, traits: canvas.traitCollection)
        guard next != profile || geometry != bounds.size || half != pane || count != automatic else { return }
        profile = next
        geometry = bounds.size
        width = bounds.width
        pane = half
        automatic = count
        tableView.reloadData()
    }

    private var choices: [Int] { [0] + profile.choices }

    override func numberOfSections(in tableView: UITableView) -> Int { 4 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 1 ? choices.count : 1
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard section == 1 else { return nil }
        switch profile {
        case .phonePortrait: return String(localized: "iPhone Portrait")
        case .phoneLandscape: return String(localized: "iPhone Landscape")
        case .padPortrait: return String(localized: "iPad Portrait")
        case .padLandscape: return String(localized: "iPad Landscape")
        case .cover: return String(localized: "Duo Folded")
        case .unfolded: return String(localized: "Duo Unfolded")
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 1 { return String(localized: "Home and Live share this setting. Narrow windows may show fewer columns. Accessibility text sizes use automatic layout.") }
        if section == 2 { return String(localized: "On iPad and unfolded Duo, pinch in for more columns or spread for fewer.") }
        return nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        let selected = profile.preferred()
        switch path.section {
        case 0:
            let count = profile.resolve(selected, automatic: max(1, automatic), width: width, pane: pane,
                                        accessibility: traitCollection.preferredContentSizeCategory.isAccessibilityCategory)
            let row = UIStackView()
            row.distribution = .fillEqually
            row.spacing = 5
            for _ in 0..<count {
                let card = UIView()
                card.backgroundColor = .tintColor.withAlphaComponent(0.35)
                card.layer.cornerRadius = 5
                row.addArrangedSubview(card)
            }
            let title = UILabel()
            title.font = .preferredFont(forTextStyle: .subheadline)
            title.text = String(format: String(localized: "Preview (%lld columns)"), count)
            let stack = UIStackView(arrangedSubviews: [title, row])
            stack.axis = .vertical
            stack.spacing = 10
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(stack)
            let guide = cell.contentView.layoutMarginsGuide
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
                stack.topAnchor.constraint(equalTo: guide.topAnchor),
                stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
                row.heightAnchor.constraint(equalToConstant: 52),
            ])
            cell.selectionStyle = .none
        case 1:
            let choice = choices[path.row]
            var content = cell.defaultContentConfiguration()
            content.text = choice == 0 ? String(localized: "Automatic") : String(format: String(localized: "%lld columns"), choice)
            cell.contentConfiguration = content
            cell.accessoryType = choice == selected ? .checkmark : .none
        case 3:
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Reset All Grid Layouts")
            content.textProperties.color = .tintColor
            cell.contentConfiguration = content
        default:
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Pinch to Adjust Columns")
            cell.contentConfiguration = content
            let toggle = UISwitch()
            toggle.isOn = UserDefaults.standard.object(forKey: FeedGridProfile.pinchKey) as? Bool ?? true
            toggle.addAction(UIAction { action in
                guard let sender = action.sender as? UISwitch else { return }
                UserDefaults.standard.set(sender.isOn, forKey: FeedGridProfile.pinchKey)
            }, for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        if path.section == 3 {
            for item in FeedGridProfile.allCases { UserDefaults.standard.removeObject(forKey: item.key) }
            NotificationCenter.default.post(name: FeedGridProfile.changed, object: UserDefaults.standard)
        } else if path.section == 1 {
            profile.save(choices[path.row])
        } else { return }
        tableView.reloadData()
    }
}
