import UIKit

extension SMSLoginViewModel: CaptchaLoginModel {
    func verified(_ validation: CaptchaValidation) async {
        await sendCode(captcha: validation)
    }
}

final class SMSLoginView: CaptchaLoginController<SMSLoginViewModel> {
    let phone = LoginForm.field(String(localized: "Phone number"), type: .telephoneNumber)
    let code = LoginForm.field(String(localized: "Verification code"), type: .oneTimeCode)
    private lazy var codeGroup = LoginForm.group(code)
    private let region = UIControl()
    private let regionValue = LoginForm.label(.body, color: .secondaryLabel)
    private let prefix = LoginForm.label(.body, color: .secondaryLabel)
    private var countryTask: Task<Void, Never>?
    private weak var picker: LoginRegionPicker?

    convenience init() { self.init(model: SMSLoginViewModel()) }

    override func buildForm() {
        let title = LoginForm.label(.body)
        title.text = String(localized: "Region")
        title.setContentHuggingPriority(.required, for: .horizontal)
        title.setContentCompressionResistancePriority(.init(751), for: .horizontal)
        regionValue.textAlignment = .right
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
        chevron.preferredSymbolConfiguration = .init(textStyle: .caption1)
        chevron.tintColor = .secondaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let labels = UIStackView(arrangedSubviews: [title, regionValue, chevron])
        labels.spacing = 8
        labels.alignment = .center
        labels.isUserInteractionEnabled = false
        labels.translatesAutoresizingMaskIntoConstraints = false
        region.addSubview(labels)
        let standardHeight = region.heightAnchor.constraint(equalToConstant: 44)
        standardHeight.priority = .defaultLow
        NSLayoutConstraint.activate([
            region.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            standardHeight,
            labels.leadingAnchor.constraint(equalTo: region.leadingAnchor),
            labels.trailingAnchor.constraint(equalTo: region.trailingAnchor),
            labels.centerYAnchor.constraint(equalTo: region.centerYAnchor),
            labels.topAnchor.constraint(greaterThanOrEqualTo: region.topAnchor, constant: 8),
        ])
        region.isAccessibilityElement = true
        region.accessibilityLabel = title.text
        region.accessibilityTraits = .button
        region.addAction(UIAction { [weak self] _ in self?.selectRegion() }, for: .touchUpInside)
        prefix.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        prefix.setContentCompressionResistancePriority(.required, for: .horizontal)
        prefix.widthAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        let divider = UIView()
        divider.backgroundColor = .separator
        divider.widthAnchor.constraint(equalToConstant: AppStroke.hairlineWidth).isActive = true
        let row = UIStackView(arrangedSubviews: [prefix, divider, phone])
        divider.heightAnchor.constraint(equalTo: prefix.heightAnchor).isActive = true
        row.spacing = 12
        row.alignment = .center
        stack.addArrangedSubview(LoginForm.group(region, row))
        stack.addArrangedSubview(codeGroup)
        phone.keyboardType = .phonePad
        code.keyboardType = .numberPad
        for field in [phone, code] {
            field.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.model.phoneNumber = self.phone.text ?? ""
                self.model.smsCode = self.code.text ?? ""
                self.render()
            }, for: .editingChanged)
        }
        super.buildForm()
    }

    override func activate() {
        guard !active else { return }
        super.activate()
        guard active, model.countryCodes.isEmpty else { return }
        countryTask = Task { [model] in
            guard !Task.isCancelled else { return }
            await model.loadCountryCodes()
        }
    }

    override func deactivate() {
        super.deactivate()
        countryTask?.cancel()
        countryTask = nil
    }

    override func tearDown() {
        super.tearDown()
        code.text = nil
        model.smsCode = ""
    }

    override func render() {
        regionValue.text = "\(model.countryName) +\(model.countryCode)"
        region.accessibilityValue = regionValue.text
        prefix.text = "+\(model.countryCode)"
        let countries = model.countryCodes
        picker?.countries = countries
        region.isEnabled = !model.isLoading
        phone.isEnabled = !model.isLoading
        code.isEnabled = !model.isLoading
        code.isHidden = !model.codeSent
        codeGroup.isHidden = code.isHidden
        if model.codeSent {
            updateButton(title: String(localized: "Login"), enabled: !model.smsCode.isEmpty)
        } else {
            let title = model.cooldown > 0 ? String(localized: "Resend (\(model.cooldown)s)") : String(localized: "Send Code")
            updateButton(title: title, enabled: !model.phoneNumber.isEmpty && model.cooldown == 0)
        }
    }

    override func submitForm() {
        guard submit.isEnabled else { return }
        if model.codeSent {
            run { await $0.login() }
        } else {
            super.submitForm()
        }
    }

    private func selectRegion() {
        let picker = LoginRegionPicker(style: .insetGrouped)
        picker.countries = model.countryCodes
        picker.selectedCode = model.countryCode
        picker.onSelect = { [weak self, weak picker] country in
            guard let self, let picker, sheet?.viewControllers.first === picker else { return }
            closeSheet { [weak self] in
                self?.model.countryCode = Int(country.countryId) ?? 86
                self?.model.countryName = country.cname
            }
        }
        self.picker = picker
        showSheet(picker)
    }
}

final class LoginRegionPicker: UITableViewController, UISearchResultsUpdating {
    typealias Country = CountryCodeResult.CountryCode
    var countries: [Country] = [] { didSet { filter() } }
    var selectedCode = 86
    var onSelect: ((Country) -> Void)?
    private let search = UISearchController(searchResultsController: nil)
    private var filtered: [Country] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Select Region")
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = String(localized: "Search country")
        search.searchResultsUpdater = self
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "country")
    }

    func updateSearchResults(for searchController: UISearchController) { filter() }

    private func filter() {
        let query = search.searchBar.text ?? ""
        filtered = countries.filter {
            query.isEmpty || $0.cname.localizedCaseInsensitiveContains(query) || $0.countryId.contains(query)
        }
        if isViewLoaded { tableView.reloadData() }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { filtered.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let country = filtered[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "country", for: indexPath)
        var content = UIListContentConfiguration.valueCell()
        content.text = country.cname
        content.secondaryText = "+\(country.countryId)"
        cell.contentConfiguration = content
        cell.accessoryType = Int(country.countryId) == selectedCode ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard filtered.indices.contains(indexPath.row) else { return }
        onSelect?(filtered[indexPath.row])
    }
}
