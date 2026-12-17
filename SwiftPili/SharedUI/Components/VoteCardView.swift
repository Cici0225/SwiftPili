import UIKit

@MainActor
final class UIKitVoteCardView: UIStackView {
    struct Configuration: Hashable, Sendable {
        let id: Int
        var title: String?
        var joinNum: Int?
        var endTime: Int?
        var choiceCount: Int?
        var ownerID: String?
    }

    struct Dependencies {
        var load: @MainActor (Int) async throws -> VoteInfo = { try await VoteAPI.getInfo(voteId: $0) }
        var submit: @MainActor (Int, [Int]) async throws -> Void = { try await VoteAPI.vote(voteId: $0, choices: $1) }
        var isLoggedIn: @MainActor () -> Bool = { AuthManager.shared.isLoggedIn }
        var session: @MainActor () -> UUID = { AuthManager.shared.sessionGeneration }
        var now: @MainActor () -> TimeInterval = { Date().timeIntervalSince1970 }
    }

    var onHeightChange: (() -> Void)?
    private let dependencies: Dependencies
    private var configuration: Configuration?
    private var metadata: Configuration?
    private var previousDetail: Configuration?
    private var session: UUID?
    private var info: VoteInfo?
    private var selection: Set<Int> = []
    private var accepted: Set<Int> = []
    private var submitted: Set<Int> {
        guard let votes = info?.myVotes, !votes.isEmpty else { return accepted }
        return Set(votes)
    }
    private var request: Task<Void, Never>?
    private var needsLoad = true
    private var deadline: Task<Void, Never>?
    private var isSubmitting = false
    private var loadFailed = false
    private var errorText: String?
    private var accent: UIColor { .biliAccent }

    init(dependencies: Dependencies = .init()) {
        self.dependencies = dependencies
        super.init(frame: .zero)
        accessibilityIdentifier = "dynamic.poll"
        axis = .vertical
        spacing = 10
        isLayoutMarginsRelativeArrangement = true
        directionalLayoutMargins = .init(top: 12, leading: 12, bottom: 12, trailing: 12)
        backgroundColor = .tertiarySystemFill
        layer.cornerRadius = AppRadius.card
        layer.cornerCurve = .continuous
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UIKitVoteCardView, _) in
            view.render()
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    deinit {
        request?.cancel()
        deadline?.cancel()
    }

    func configure(_ value: Configuration) {
        let currentSession = dependencies.session()
        guard value != configuration || currentSession != session else {
            if ended != renderedEnded { render() }
            return
        }
        if configuration?.id != value.id || configuration?.ownerID != value.ownerID || currentSession != session {
            reset()
            session = currentSession
            metadata = value
            previousDetail = value
        } else {
            // Apply feed changes immediately without discarding the user's outstanding ballot.
            if configuration?.title != value.title { metadata?.title = value.title }
            if configuration?.joinNum != value.joinNum { metadata?.joinNum = value.joinNum }
            if configuration?.endTime != value.endTime { metadata?.endTime = value.endTime }
            if configuration?.choiceCount != value.choiceCount { metadata?.choiceCount = value.choiceCount }
        }
        configuration = value
        loadFailed = false
        reconcileSelection()
        reload()
    }

    func prepareForReuse() {
        onHeightChange = nil
        reset()
        arrangedSubviews.forEach { $0.removeFromSuperview() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            deadline?.cancel()
            // A POST may already have reached the server. Don't restart it on reattachment.
            if !isSubmitting {
                request?.cancel()
                request = nil
            }
            return
        }
        guard let configuration else { return }
        if session != dependencies.session() {
            configure(configuration)
        } else if needsLoad || (ended && !renderedEnded && !loadFailed) {
            reload()
        } else {
            // Comment rows detach and reattach their extras on ordinary reconfiguration.
            scheduleDeadline()
        }
    }

    private func reset() {
        request?.cancel()
        request = nil
        needsLoad = true
        deadline?.cancel()
        deadline = nil
        session = nil
        configuration = nil
        metadata = nil
        previousDetail = nil
        info = nil
        selection.removeAll()
        accepted.removeAll()
        isSubmitting = false
        loadFailed = false
        errorText = nil
    }

    private var renderedEnded = false
    private var maximum: Int { max(1, metadata?.choiceCount ?? 1) }
    private var ended: Bool {
        guard let end = metadata?.endTime, end > 0 else { return false }
        return Double(end) <= dependencies.now()
    }
    private var showsResults: Bool { ended || !submitted.isEmpty }
}

private extension UIKitVoteCardView {
    func checkSession() -> Bool {
        guard let configuration else { return false }
        if session == dependencies.session() { return true }
        configure(configuration)
        return false
    }

    func reload() {
        guard let configuration, checkSession() else { return }
        guard !isSubmitting else {
            render()
            return
        }
        request?.cancel()
        request = nil
        needsLoad = true
        loadFailed = false
        if window != nil {
            request = Task { [weak self, dependencies] in
                guard !Task.isCancelled, self?.checkSession() == true else { return }
                do {
                    let result = try await dependencies.load(configuration.id)
                    guard !Task.isCancelled, let self, checkSession() else { return }
                    apply(result)
                } catch {
                    guard !Task.isCancelled, let self, checkSession() else { return }
                    loadFailed = true
                }
                self?.needsLoad = false
                self?.request = nil
                self?.render()
            }
        }
        render()
    }

    func apply(_ result: VoteInfo) {
        guard let configuration, result.voteId == configuration.id, !result.options.isEmpty else {
            loadFailed = true
            return
        }
        // Only changed detail fields supersede a newer feed summary, including during the first GET.
        let detail = Configuration(
            id: result.voteId, title: result.title ?? configuration.title,
            joinNum: result.joinNum ?? configuration.joinNum, endTime: result.endTime ?? configuration.endTime,
            choiceCount: result.choiceCnt ?? configuration.choiceCount, ownerID: configuration.ownerID
        )
        if detail.title != previousDetail?.title { metadata?.title = detail.title }
        if detail.joinNum != previousDetail?.joinNum { metadata?.joinNum = detail.joinNum }
        if detail.endTime != previousDetail?.endTime { metadata?.endTime = detail.endTime }
        if detail.choiceCount != previousDetail?.choiceCount { metadata?.choiceCount = detail.choiceCount }
        previousDetail = detail
        info = result
        reconcileSelection()
    }

    func reconcileSelection() {
        if let info { selection.formIntersection(info.options.map(\.idx)) }
        if showsResults || selection.count > maximum { selection.removeAll() }
        if selection.isEmpty { errorText = nil }
    }

    func scheduleDeadline() {
        deadline?.cancel()
        guard window != nil, let end = metadata?.endTime, end > 0, !renderedEnded else { return }
        let delay = min(86_400, max(0, Double(end) - dependencies.now()))
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, checkSession() else { return }
            reconcileSelection()
            if ended && request == nil && !loadFailed {
                reload()
            } else {
                render()
            }
        }
    }

    func toggle(_ index: Int) {
        guard checkSession(), !isSubmitting, info?.options.contains(where: { $0.idx == index }) == true else { return }
        guard !showsResults else { render(); return }
        if selection.remove(index) == nil {
            if maximum == 1 {
                selection = [index]
            } else if selection.count < maximum {
                selection.insert(index)
            } else {
                return
            }
        }
        errorText = nil
        render()
    }

    func submit() {
        guard checkSession(), let id = configuration?.id, request == nil,
              !loadFailed, !selection.isEmpty else { return }
        guard !showsResults else { render(); return }
        guard dependencies.isLoggedIn() else {
            errorText = String(localized: "Login required")
            render()
            return
        }
        isSubmitting = true
        errorText = nil
        request = Task { [weak self, dependencies, selection] in
            guard !Task.isCancelled, self?.checkSession() == true else { return }
            guard self?.showsResults == false, self?.selection == selection else {
                self?.isSubmitting = false
                self?.request = nil
                self?.reload()
                return
            }
            do {
                try await dependencies.submit(id, selection.sorted())
                guard !Task.isCancelled, let self, checkSession() else { return }
                // Keep the accepted ballot locked even if the following GET fails or lags behind the POST.
                accepted = selection
                self.selection.removeAll()
                isSubmitting = false
                request = nil
                reload()
            } catch {
                guard !Task.isCancelled, let self, checkSession() else { return }
                isSubmitting = false
                request = nil
                switch error as? BiliError {
                case .authRequired, .apiError(code: -101, message: _):
                    errorText = String(localized: "Login required")
                default:
                    errorText = String(format: String(localized: "Vote failed: %@"), error.localizedDescription)
                }
                render()
            }
        }
        render()
    }
}

private extension UIKitVoteCardView {
    func render() {
        guard let metadata else { return }
        renderedEnded = ended
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        let icon = UIImageView(image: UIImage(systemName: "chart.bar.fill",
                                             withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1)))
        icon.tintColor = accent
        let title = label(metadata.title ?? String(localized: "Poll"), .subheadline, weight: .semibold)
        title.accessibilityIdentifier = "dynamic.poll.title"
        title.numberOfLines = 2
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let badge = label(String(localized: "Poll"), .caption2, weight: .medium, color: accent)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        let chip = row([badge], vertical: 2, horizontal: 6)
        chip.backgroundColor = accent.withAlphaComponent(0.12)
        chip.layer.cornerRadius = ceil(badge.font.lineHeight / 2) + 2
        let header = row([icon, title, UIView(), chip])
        header.spacing = 6
        addArrangedSubview(header)

        if let info {
            renderOptions(info)
        } else if !loadFailed {
            for _ in 0..<2 {
                let placeholder = UIView()
                placeholder.backgroundColor = .quaternarySystemFill
                placeholder.layer.cornerRadius = AppRadius.thumbnail
                placeholder.heightAnchor.constraint(equalToConstant: 34).isActive = true
                addArrangedSubview(placeholder)
            }
        }
        if loadFailed {
            let message = label(String(localized: "Couldn't load poll"), .caption, color: .secondaryLabel)
            let retry = UIButton(type: .system)
            retry.setTitle(String(localized: "Retry"), for: .normal)
            retry.tintColor = accent
            retry.accessibilityIdentifier = "dynamic.poll.retry"
            retry.addAction(UIAction { [weak self] _ in self?.reload() }, for: .primaryActionTriggered)
            addArrangedSubview(row([message, UIView(), retry]))
        } else if let errorText, !showsResults {
            let message = label(errorText, .caption2, color: .systemRed)
            message.accessibilityIdentifier = "dynamic.poll.error"
            addArrangedSubview(message)
        }
        scheduleDeadline()
        invalidateIntrinsicContentSize()
        if window != nil { onHeightChange?() }
    }

    func renderOptions(_ info: VoteInfo) {
        let ballots = info.options.reduce(0.0) { $0 + Double(max(0, $1.cnt ?? 0)) }
        let participants = metadata?.joinNum ?? Int(exactly: ballots) ?? Int.max
        let denominator = maximum > 1 && (metadata?.joinNum ?? 0) > 0 ? Double(participants) : ballots
        let results = renderedEnded || !submitted.isEmpty
        for option in info.options {
            if results {
                let ratio = denominator > 0 ? min(1, max(0, Double(option.cnt ?? 0) / denominator)) : 0
                addArrangedSubview(resultRow(option, ratio: ratio))
            } else {
                addArrangedSubview(ballotButton(option))
            }
        }
        let joined = label(String(localized: "\(participants) joined"), .caption2, color: .tertiaryLabel)
        joined.accessibilityIdentifier = "dynamic.poll.joined"
        var details = [joined]
        if renderedEnded {
            let status = label(String(localized: "Poll ended"), .caption2, color: .tertiaryLabel)
            status.accessibilityIdentifier = "dynamic.poll.ended"
            details.append(status)
        } else if !results, maximum > 1 {
            details.append(label(String(localized: "Choose up to \(maximum)"), .caption2, color: .tertiaryLabel))
        }
        let captions = row(details)
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            captions.axis = .vertical
            captions.alignment = .leading
        }
        let footer = row([captions, UIView()])
        if !results { footer.addArrangedSubview(submitButton()) }
        addArrangedSubview(footer)
    }

    func ballotButton(_ option: VoteInfo.VoteOption) -> UIButton {
        let index = option.idx
        let selected = selection.contains(index)
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle",
                               withConfiguration: UIImage.SymbolConfiguration(textStyle: .body))
        config.baseForegroundColor = selected ? accent : .quaternaryLabel
        config.attributedTitle = AttributedString(option.desc ?? "", attributes: AttributeContainer([
            .font: UIKitFeedFont.systemFont(textStyle: .footnote, traitCollection: traitCollection),
            .foregroundColor: UIColor.label,
        ]))
        config.imagePadding = 8
        config.titleLineBreakMode = .byWordWrapping
        config.contentInsets = .init(top: 8, leading: 10, bottom: 8, trailing: 10)
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.toggle(index) })
        button.accessibilityIdentifier = "dynamic.poll.option.\(index)"
        button.contentHorizontalAlignment = .leading
        button.titleLabel?.numberOfLines = 0
        button.backgroundColor = selected ? accent.withAlphaComponent(0.10) : .quaternarySystemFill
        button.layer.cornerRadius = AppRadius.thumbnail
        button.isEnabled = !isSubmitting
        if selected { button.accessibilityTraits.insert(.selected) }
        return button
    }

    func submitButton() -> UIButton {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.contentInsets = .init(top: 5, leading: 16, bottom: 5, trailing: 16)
        config.baseBackgroundColor = selection.isEmpty ? .tertiarySystemFill : accent
        config.baseForegroundColor = selection.isEmpty ? .secondaryLabel : .white
        config.showsActivityIndicator = isSubmitting
        config.attributedTitle = AttributedString(String(localized: "Vote"), attributes: AttributeContainer([
            .font: UIKitFeedFont.systemFont(textStyle: .footnote, weight: .semibold, traitCollection: traitCollection),
        ]))
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.submit() })
        button.accessibilityIdentifier = "dynamic.poll.submit"
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.isEnabled = !selection.isEmpty && request == nil && !loadFailed
        return button
    }

    func resultRow(_ option: VoteInfo.VoteOption, ratio: Double) -> UIView {
        let mine = submitted.contains(option.idx)
        let percentage = label("\(Int((ratio * 100).rounded()))%", .caption, weight: .medium, color: .secondaryLabel)
        percentage.font = UIKitFeedFont.systemFont(textStyle: .caption, weight: .medium, monospacedDigit: true,
                                                   traitCollection: traitCollection)
        percentage.setContentCompressionResistancePriority(.required, for: .horizontal)
        let line = row([label(option.desc ?? "", .footnote)], vertical: 8, horizontal: 10)
        if mine {
            let checkmark = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
            checkmark.tintColor = accent
            line.addArrangedSubview(checkmark)
            line.accessibilityTraits.insert(.selected)
        }
        line.addArrangedSubview(UIView())
        line.addArrangedSubview(percentage)
        line.isAccessibilityElement = true
        line.accessibilityLabel = option.desc
        line.accessibilityValue = percentage.text
        line.accessibilityIdentifier = "dynamic.poll.result.\(option.idx)"
        line.backgroundColor = .quaternarySystemFill
        line.layer.cornerRadius = AppRadius.thumbnail
        line.clipsToBounds = true
        let fill = UIView()
        fill.backgroundColor = accent.withAlphaComponent(mine ? 0.22 : 0.12)
        fill.layer.cornerRadius = AppRadius.thumbnail
        fill.translatesAutoresizingMaskIntoConstraints = false
        line.insertSubview(fill, at: 0)
        let width = fill.widthAnchor.constraint(equalTo: line.widthAnchor, multiplier: CGFloat(ratio))
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            fill.leadingAnchor.constraint(equalTo: line.leadingAnchor),
            fill.topAnchor.constraint(equalTo: line.topAnchor),
            fill.bottomAnchor.constraint(equalTo: line.bottomAnchor),
            fill.widthAnchor.constraint(greaterThanOrEqualToConstant: 4), width,
        ])
        return line
    }

    func row(_ views: [UIView], vertical: CGFloat = 0, horizontal: CGFloat = 0) -> UIStackView {
        let row = UIStackView(arrangedSubviews: views)
        row.spacing = 8
        row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = .init(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal)
        return row
    }

    func label(_ text: String, _ style: AppTextStyle, weight: UIFont.Weight? = nil,
               color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.text = text
        label.textColor = color
        label.font = UIKitFeedFont.systemFont(textStyle: style, weight: weight, traitCollection: traitCollection)
        label.numberOfLines = 0
        return label
    }
}
