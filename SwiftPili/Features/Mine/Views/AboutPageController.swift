import UIKit

@MainActor
final class AboutPageController: UITableViewController {
    private enum Section: Int, CaseIterable {
        case header, project, updates, version, credits

        var title: String? {
            switch self {
            case .header: nil
            case .project: String(localized: "Project & Feedback")
            case .updates: String(localized: "Updates & Sideload Source")
            case .version: String(localized: "Version")
            case .credits: String(localized: "Acknowledgments")
            }
        }
    }

    private enum Row {
        case header, repository, share, issues, license
        case check, checking, failed, release(RemoteAppRelease, newer: Bool)
        case copySource, installer(SideloadInstallerTarget)
        case version, build, commit, date, credit(OpenSourceCreditItem)
    }

    private let info = AppBuildInfo.current
    private var update: AboutUpdateViewModel.State = .idle
    private var copied = false
    private var retired = false
    private var feedbackTask: Task<Void, Never>?
    private(set) var checkTask: Task<Void, Never>?
    private(set) var installerTask: Task<Void, Never>?
    var openLink: ((URL) -> Void)?
    var checkRelease: @MainActor (AppBuildInfo) async -> AboutUpdateViewModel.State = { info in
        let model = AboutUpdateViewModel()
        await model.checkLatestRelease(info: info)
        return model.state
    }
    var openInstaller: @MainActor (URL) async -> Bool = { await UIApplication.shared.open($0) }
    var copySource: (String) -> Void = { source in
        UIPasteboard.general.string = source
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    init() { super.init(style: .insetGrouped) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "About")
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.estimatedRowHeight = 52
        tableView.tintColor = .biliAccent
    }

    func tearDown() {
        retired = true
        openLink = nil
        checkTask?.cancel()
        installerTask?.cancel()
        feedbackTask?.cancel()
    }

    private func rows(in section: Section) -> [Row] {
        switch section {
        case .header: return [.header]
        case .project: return [.repository, .share, .issues, .license]
        case .updates:
            var rows: [Row] = [.check]
            switch update {
            case .idle: break
            case .checking: rows.append(.checking)
            case .failed: rows.append(.failed)
            case .resolved(.upToDate(let item)): rows.append(.release(item, newer: false))
            case .resolved(.updateAvailable(let item)): rows.append(.release(item, newer: true))
            }
            rows.append(.copySource)
            rows += SideloadInstallerTarget.allCases.map(Row.installer)
            return rows
        case .version: return [.version, .build, .commit, .date]
        case .credits: return SwiftPiliProjectLinks.openSourceCredits.map(Row.credit)
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows(in: Section.allCases[section]).count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section.allCases[section].title
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard Section(rawValue: section) == .credits else { return nil }
        return String(localized: "Made by haikiseven. SwiftPili is a native BiliBili client inspired by PiliPlus.")
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        typealias Cells = AboutPageCells
        switch rows(in: Section.allCases[path.section])[path.row] {
        case .header: return AboutPageHeader(info: info)
        case .repository:
            return Cells.link(String(localized: "GitHub Repository & Star"), subtitle: "haikiseven/SwiftPili",
                              symbol: "star.circle", tint: .systemYellow)
        case .share:
            return Cells.button(String(localized: "Share SwiftPili"), symbol: "square.and.arrow.up", tint: .systemBlue)
        case .issues:
            return Cells.link(String(localized: "Report Issue & Suggestions"), symbol: "exclamationmark.bubble", tint: .systemOrange)
        case .license: return Cells.license()
        case .check: return Cells.check(update)
        case .checking: return Cells.notice(String(localized: "Checking Releases…"), link: false)
        case .failed: return Cells.notice(String(localized: "Unable to check releases right now."), link: true)
        case .release(let item, let newer):
            return Cells.release(item, newer: newer, width: tableView.bounds.width)
        case .copySource: return Cells.copySource(copied: copied)
        case .installer(let target): return Cells.installer(target)
        case .version: return Cells.value(String(localized: "Version"), info.version)
        case .build: return Cells.value(String(localized: "Build"), info.build)
        case .commit:
            return Cells.value(String(localized: "Commit"), info.gitCommit, monospaced: true, modified: info.gitDirty == true)
        case .date:
            return Cells.value(String(localized: "Build Date"), info.buildDate?.formatted(.dateTime.year().month().day().hour().minute()))
        case .credit(let item):
            return Cells.link(item.name, subtitle: String(localized: String.LocalizationValue(item.roleKey)))
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        guard !retired, let section = Section(rawValue: path.section) else { return }
        let current = rows(in: section)
        guard current.indices.contains(path.row) else { return }
        tableView.deselectRow(at: path, animated: true)
        switch current[path.row] {
        case .repository: openLink?(SwiftPiliProjectLinks.repositoryURL)
        case .issues: openLink?(SwiftPiliProjectLinks.issuesURL)
        case .license: openLink?(SwiftPiliProjectLinks.licenseURL)
        case .credit(let item): openLink?(item.url)
        case .share:
            guard presentedViewController == nil else { return }
            let sheet = UIActivityViewController(activityItems: shareItems, applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = tableView
            sheet.popoverPresentationController?.sourceRect = tableView.rectForRow(at: path)
            present(sheet, animated: true)
        case .check: checkForUpdate()
        case .failed: openLink?(SwiftPiliProjectLinks.releasesURL)
        case .release(let item, _): openLink?(item.htmlURL)
        case .copySource: copyAndConfirm()
        case .installer(let target): install(target)
        case .header, .checking, .version, .build, .commit, .date: break
        }
    }

    var shareItems: [Any] {
        [String(localized: "SwiftPili — Native iOS / iPadOS Bilibili Client"),
         SwiftPiliLinkActivityItemSource(url: SwiftPiliProjectLinks.repositoryURL)]
    }

    private func refreshUpdates() {
        tableView.reloadSections(IndexSet(integer: Section.updates.rawValue), with: .none)
    }

    private func checkForUpdate() {
        guard update != .checking else { return }
        update = .checking
        refreshUpdates()
        checkTask = Task { [weak self, checkRelease, info] in
            guard !Task.isCancelled else { return }
            let result = await checkRelease(info)
            guard let self, !Task.isCancelled, !retired else { return }
            update = result
            refreshUpdates()
        }
    }

    private func copyAndConfirm() {
        copySource(SwiftPiliProjectLinks.altSourceURLString)
        feedbackTask?.cancel()
        copied = true
        refreshUpdates()
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled, !retired else { return }
            copied = false
            refreshUpdates()
        }
    }

    private func install(_ target: SideloadInstallerTarget) {
        installerTask?.cancel()
        guard let url = target.deepLinkURL() else { copyAndConfirm(); return }
        installerTask = Task { [weak self, openInstaller] in
            guard !Task.isCancelled else { return }
            let opened = await openInstaller(url)
            guard let self, !Task.isCancelled, !retired, !opened else { return }
            copyAndConfirm()
            guard viewIfLoaded?.window != nil, presentedViewController == nil else { return }
            let alert = UIAlertController(title: String(localized: "Source URL copied to clipboard"),
                                          message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
            present(alert, animated: true)
        }
    }
}
