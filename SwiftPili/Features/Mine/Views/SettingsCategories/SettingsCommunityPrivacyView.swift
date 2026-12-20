import Foundation

extension SettingsCategoryController {
	func communitySections() -> [SettingsFormSection] {
		let store = LocalContentFilterStore.shared
		let filterValue = store.isEnabled && store.activeRuleCount > 0 ? String(store.activeRuleCount) : SettingsFormRow.onOff(store.isEnabled)
		let filters = SettingsFormSection(String(localized: "Content Filtering"), [
			.init(String(localized: "Local Content Filter"), "line.3.horizontal.decrease.circle", value: filterValue, .link(.localFilter)),
			.init(String(localized: "AI Comment Filter"), "sparkle.magnifyingglass",
				  value: SettingsHubSummary().aiCommentFilterSummary, .link(.aiFilter)),
		])
		var comments: [SettingsFormRow] = [
			.init(String(localized: "Verify Posted Comments"), "text.badge.checkmark", enabled: experiments.storageError == nil,
				  .toggle(experiments.autoVerifyEnabled) { [experiments] in
					  guard experiments.storageError == nil else { return }
					  _ = experiments.setAutoVerifyEnabled($0)
				  }),
		]
		if experiments.captureAccess(.commentTools) != nil {
			comments.append(.init(String(localized: "Comment Check"), "eye.trianglebadge.exclamationmark", .link(.commentCheck)))
		}
		comments.append(.preference(String(localized: "Show Comment Ornaments"), "sparkles", key: "show_comment_ornaments"))
		let blocklist = BlocklistManager.shared
		let history = HistoryPrivacyStore.shared
		let spotlight = SpotlightIndexManager.shared
		let privacy = SettingsFormSection(String(localized: "Privacy & Safety"), [
			.init(String(localized: "Enable Blocking"), "hand.raised", .toggle(blocklist.isEnabled) { blocklist.isEnabled = $0 }),
			.init(String(localized: "Blocked Users"), "person.crop.circle.badge.xmark",
				  value: blocklist.blockedMids.isEmpty ? nil : String(blocklist.blockedMids.count), .link(.blocked)),
			.menu(
				String(localized: "Clipboard Link Detection"),
				"doc.on.clipboard",
				values: ClipboardLinkDetectionMode.allCases,
				selected: ClipboardLinkDetector.mode(),
				label: \.localizedTitle
			) { mode in
				ClipboardLinkDetector.setMode(mode)
			},
			.init(String(localized: "Pause Watch History"), "eye.slash", enabled: !history.isUpdating, .toggle(history.isPaused) { paused in
				Task {
					guard !history.isUpdating else { return }
					if await history.setPaused(paused), paused { await spotlight.clearDomain(.history) }
				}
			}),
			.init(String(localized: "Spotlight Indexing"), "magnifyingglass.circle", .toggle(spotlight.isEnabled) { spotlight.isEnabled = $0 }),
			.init(String(localized: "Clear Spotlight Index"), "trash", .destructive {
				Task {
					await spotlight.clearAllIndexes()
					AppNoticeCenter.shared.show(String(localized: "Spotlight index cleared"), style: .success)
				}
			}),
		])
		return [filters, .init(String(localized: "Comments & Community"), comments), translationSection(), privacy]
	}

	private func translationSection() -> SettingsFormSection {
		let translation = CommentTranslationStore.shared
		let enabled = translation.isEnabled
		return SettingsFormSection(String(localized: "Comment Translation"), [
			.init(String(localized: "Official Comment Translation"), "translate",
				  .toggle(enabled) { translation.isEnabled = $0 }),
			.menu(String(localized: "Show Translate Button"), "hand.tap", values: CommentTranslationScope.allCases,
				  selected: translation.scope, label: \.localizedTitle, enabled: enabled) { translation.scope = $0 },
			.menu(String(localized: "Translation Display"), "text.below.photo", values: CommentTranslationDisplayMode.allCases,
				  selected: translation.displayMode, label: \.localizedTitle, enabled: enabled) { translation.displayMode = $0 },
			.menu(String(localized: "Translate To"), "globe", values: CommentTranslationLanguage.allCases,
				  selected: translation.language, label: \.localizedTitle, enabled: enabled) { translation.language = $0 },
			.init(String(localized: "Auto-Translate Foreign Comments"), "wand.and.stars", enabled: enabled,
				  .toggle(translation.autoTranslate) { translation.autoTranslate = $0 }),
		])
	}
}
