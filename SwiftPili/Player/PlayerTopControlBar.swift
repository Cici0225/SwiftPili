import SwiftUI
import UIKit

extension PlayerTopControlContainer {
	func bind(_ bar: PlayerTopControlsInput, layout: Layout) {
		observeControls { host in
			let (content, compactTools) = bar.toolbar(fullscreen: layout.fullscreen)
			host.configure(layout, content: content, compactTools: compactTools)
			host.updatePanels(bar.panels)
			let panels = bar.morePanels
			let menu = bar.moreControl()
			host.bindMore { button, expanded in
				var current = menu
				current.omitsExpandedToolbarDuplicates = layout.fullscreen && expanded
				current.bindNativeButton(button, panels: panels)
			}
		}
	}
}

enum PlayerPageNavigationButtons {
	static let buttonSize: CGFloat = 44
	static let spacing: CGFloat = 6
	static let slotWidth = 2 * buttonSize + spacing
	static let inlineHorizontalPadding: CGFloat = 12
	static let topPadding: CGFloat = 8

	@MainActor
	static func items(_ actions: PlayerPageNavigationActions) -> [PlayerChromeItem] {
		[PlayerChromeItem(id: "player.pageBack", label: String(localized: "Back"), symbol: NavigationButtonStyle.back,
						  style: .navigation, canCollapse: false, action: .tap(actions.onBack)),
		 PlayerChromeItem(id: "player.pageHome", label: String(localized: "Home"), symbol: "house",
						  style: .navigation, action: .tap(actions.onHome))]
	}
}

@MainActor
struct PlayerTopControlsInput {
	let player: PlayerViewModel
	let screenLease: PlayerOwnerLease?
	let presentationReceipt: PlayerPresentationReceipt?
	let fullscreenHostIdentity: UUID?
	let liveQualityControl: LiveQualityControl?
	let pageNavigationActions: PlayerPageNavigationActions?
	let showsAnimeOptions: Bool
	let chromeInsets: PlayerChromeInsets
	@Binding var danmakuPanelPresented: Bool
	@Binding var subtitlePanelPresented: Bool
	@Binding var showSponsorBlock: Bool
	@Binding var playlistPanelPresented: Bool
	var onOpenComments: (() -> Void)? = nil
	var onOpenVideoEnhancementDrawer: ((PlayerVideoEnhancementPresentation) -> Void)? = nil
	var onOpenEqualizerDrawer: ((PlayerEqualizerDrawerRequest) -> Void)? = nil
	@Binding var danmakuEnabled: Bool
	let appSceneID: UUID?
	let morePanels: PlayerMorePanelController
	var onOpenDanmakuList: (() -> Void)? = nil


	private var hasDanmakuSupport: Bool {
		player.supportsDanmakuControls
			|| (player.mode == .offline && player.hasRegisteredOfflineDanmaku)
	}

	private var supportsCasting: Bool {
		player.mode != .offline
	}

	fileprivate var panels: PlayerTopControlContainer.Panels {
		.init(fullscreen: player.isFullscreen, enabled: danmakuEnabled,
			  queueGone: !player.hasDrawerQueue && player.activePlaylistQueue == nil,
			  danmaku: danmakuPanelPresented, subtitles: subtitlePanelPresented,
			  playlist: playlistPanelPresented, ownsControls: { ownsControls },
			  close: { panel in
				  switch panel {
				  case .danmaku: danmakuPanelPresented = false
				  case .subtitles: subtitlePanelPresented = false
				  case .playlist: playlistPanelPresented = false
				  }
			  }, hold: { player.setDanmakuSettingsHold($0) },
			  scope: screenLease.map { .init(player: ObjectIdentifier(player), lease: $0) })
	}

	fileprivate func moreControl() -> PlayerMoreControl {
		PlayerMoreControl(
			player: player, screenLease: screenLease,
			presentationReceipt: presentationReceipt, fullscreenHostIdentity: fullscreenHostIdentity,
			showsAnimeOptions: showsAnimeOptions,
			onOpenComments: onOpenComments,
			onDownload: pageNavigationActions?.onDownload,
			onReport: pageNavigationActions?.onReport,
			onHideVideo: pageNavigationActions?.onHideVideo,
			onBlockOwner: pageNavigationActions?.onBlockOwner,
			onDanmakuSettings: (hasDanmakuSupport && danmakuEnabled) ? { openDanmakuSettingsPanel() } : nil,
			onSubtitleSettings: { openSubtitleSettingsPanel() },
			onSponsorBlock: showsSponsorBlockControl ? { showSponsorBlock = true } : nil,
			onCast: supportsCasting ? { PlayerCastingController.shared.presentPicker() } : nil,
			onOpenVideoEnhancementDrawer: onOpenVideoEnhancementDrawer,
			onOpenEqualizerDrawer: onOpenEqualizerDrawer,
			onDanmakuList: (hasDanmakuSupport && danmakuEnabled) ? onOpenDanmakuList : nil,
			onSendDanmaku: showsSendDanmakuInMore ? { [player, appSceneID] in
				if AuthManager.shared.isLoggedIn {
					player.fullscreenDanmakuComposerPresented = true
				} else {
					player.requestLoginFromFullscreen(sceneID: appSceneID)
				}
			} : nil,
			sendDanmakuNeedsLogin: !AuthManager.shared.isLoggedIn
		)
	}

	/// Layout v4: only while the bottom composer is collapsed for width.
	private var showsSendDanmakuInMore: Bool {
		player.isFullscreen && player.fullscreenComposeInMore && danmakuEnabled
			&& player.mode.usesOnlineVODServices
	}

	private var ownsControls: Bool {
		guard let screenLease, player.isCurrentOwner(screenLease, in: appSceneID) else { return false }
		guard let presentationReceipt else { return !player.isFullscreen }
		guard let fullscreenHostIdentity, presentationReceipt.context.ownerLease == screenLease else { return false }
		return player.isCurrentPresentationReceipt(presentationReceipt, hostIdentity: fullscreenHostIdentity)
	}

	private func syncControlsHold() {
		guard ownsControls else { return }
		player.setDanmakuSettingsHold(
			danmakuPanelPresented
				|| subtitlePanelPresented
				|| playlistPanelPresented
		)
	}

	private func toggleSubtitleSettingsPanel() {
		subtitlePanelPresented.toggle()
		syncControlsHold()
	}

	private func openSubtitleSettingsPanel() {
		subtitlePanelPresented = true
		syncControlsHold()
	}

	private var showsSponsorBlockControl: Bool {
		player.mode.usesOnlineVODServices && SponsorBlockManager.shared.isEnabled
	}


	private func toggleDanmakuSettingsPanel() {
		danmakuPanelPresented.toggle()
		syncControlsHold()
	}

	private func openDanmakuSettingsPanel() {
		danmakuPanelPresented = true
		syncControlsHold()
	}

	fileprivate func toolbar(fullscreen: Bool) -> (PlayerTopControlRow.Content, [PlayerChromeItem]) {
		let generation = player.loadGeneration
		let account = AccountManager.shared.identityRevision
		let admit: @MainActor () -> Bool = {
			player.loadGeneration == generation && AccountManager.shared.identityRevision == account && ownsControls
		}
		var leading: [PlayerChromeItem] = []
		if player.isFullscreen {
			leading.append(.init(id: "player.exit", label: String(localized: "Exit fullscreen"), symbol: "chevron.left",
								 style: .navigation, canCollapse: false, action: .tap {
				guard admit() else { return }
				player.requestFullscreenTransition(target: false, source: .button)
			}))
		} else if let pageNavigationActions, !pageNavigationActions.pageOwnsInlineNavigation {
			leading = PlayerPageNavigationButtons.items(pageNavigationActions)
		}
		// Layout v4 fullscreen top bar: back + status, centered title, then
		// listen / cast / SponsorBlock / more. Quality, speed and the
		// danmaku toggle/settings live in the bottom row instead.
		if fullscreen {
			let portraitTitle = player.portraitFullscreenContext?.title
			let content = PlayerTopControlRow.Content(
				navigation: leading, reservesNavigation: false,
				playback: [], tools: [listenItem(admit: admit)] + toolItems(compactInline: false, admit: admit),
				title: player.nowPlayingMeta?.title ?? ((portraitTitle?.isEmpty == false) ? portraitTitle : nil)
			)
			return (content, [])
		}
		var items = playbackItems(admit: admit)
		if DetailDanmakuEntryPolicy.chromeShowsToggle(usesOnlineVODServices: hasDanmakuSupport,
													   hasOfflineDanmaku: player.hasRegisteredOfflineDanmaku) {
			items.append(.init(id: "player.danmaku", label: String(localized: "Danmaku"),
							   symbol: danmakuEnabled ? DanmakuSymbolIcon.activeSymbolName : DanmakuSymbolIcon.inactiveSymbolName,
							   value: danmakuEnabled ? String(localized: "On") : String(localized: "Off"),
							   color: danmakuEnabled ? .biliAccent : .white.withAlphaComponent(0.92), style: .danmaku, action: .tap {
				guard admit() else { return }
				danmakuEnabled.toggle()
			}))
		}
		let content = PlayerTopControlRow.Content(
			navigation: leading, reservesNavigation: pageNavigationActions?.pageOwnsInlineNavigation == true,
			playback: items, tools: toolItems(compactInline: false, admit: admit)
		)
		return (content, fullscreen ? [] : toolItems(compactInline: true, admit: admit))
	}

	private func playbackItems(admit: @escaping @MainActor () -> Bool) -> [PlayerChromeItem] {
		var items: [PlayerChromeItem] = []
		if let live = liveQualityControl, !live.options.isEmpty {
			let title = live.currentLabel ?? String(localized: "Auto")
			items.append(.init(id: "player.liveQuality", label: String(localized: "Video quality \(title)"),
							   symbol: "chevron.down", title: title, style: .quality, action: .menu {
				PlayerPlaybackOptionsMenu.live(live, admit: admit)
			}))
		}
		if player.mode.supportsPlaybackRate {
			let offline = player.mode == .offline
			let quality = player.mode.usesOnlineVODServices && !player.availableQualities.isEmpty
			let title = quality ? (PlayerViewModel.qualityMap[player.currentQuality] ?? "\(player.currentQuality)")
				: (offline ? PlayerMoreUIMenuBuilder.speedLabel(Double(player.playbackRate)) : nil)
			items.append(.init(id: "player.playbackOptions", label: quality ? String(localized: "Resolution") : String(localized: "Speed"),
							   symbol: quality ? "chevron.down" : (offline ? "speedometer" : "slider.horizontal.3"),
							   title: title, value: title, style: quality ? .quality : .playbackMenu, action: .menu {
				PlayerPlaybackOptionsMenu.playback(player: player, admit: admit)
			}))
		} else {
			items.append(.init(id: "player.liveSleepTimer", label: String(localized: "Sleep Timer"),
							   symbol: player.sleepTimerOption == .off ? "moon.zzz" : "moon.zzz.fill",
							   title: player.sleepTimerMenuBadge, value: player.sleepTimerMenuBadge ?? String(localized: "Off"),
							   style: .timer, action: .menu { PlayerMoreUIMenuBuilder.sleepMenu(player: player, actionAdmission: admit).children }))
		}
		return items
	}

	/// Listen (background audio): no dedicated audio-only mode exists, so
	/// this toggles the existing background-audio continuation setting.
	private func listenItem(admit: @escaping @MainActor () -> Bool) -> PlayerChromeItem {
		let enabled = player.listenModeEnabled
		return .init(id: "player.listen", label: String(localized: "Background Audio"),
					symbol: "headphones",
					value: enabled ? String(localized: "On") : String(localized: "Off"),
					color: enabled ? .biliAccent : .white, action: .tap {
			guard admit() else { return }
			let next = !PlayerPlaybackPreferences.backgroundAudioEnabled
			PlayerPlaybackPreferences.backgroundAudioEnabled = next
			player.listenModeEnabled = next
			player.applyPlaybackContinuationSettings()
			player.showNotice(String(localized: "Background Audio") + ": "
				+ (next ? String(localized: "On") : String(localized: "Off")))
		})
	}

	private func toolItems(compactInline: Bool, admit: @escaping @MainActor () -> Bool) -> [PlayerChromeItem] {
		var tools: [PlayerChromeItem] = []
		let casting = PlayerCastingController.shared.isActiveCasting
		if supportsCasting && (!compactInline || casting) {
			tools.append(.init(id: "player.cast", label: String(localized: "Cast to TV"),
							   symbol: casting ? "tv.fill" : "airplayvideo", color: casting ? .biliAccent : .white,
							   action: .menu { PlayerPlaybackOptionsMenu.cast(admit: admit) }))
		}
		guard !compactInline else { return tools }
		if !player.isFullscreen, DetailDanmakuEntryPolicy.chromeShowsSettings(usesOnlineVODServices: hasDanmakuSupport,
			hasOfflineDanmaku: player.hasRegisteredOfflineDanmaku, danmakuEnabled: danmakuEnabled, isFullscreen: player.isFullscreen) {
			tools.append(.init(id: "player.danmakuSettings", label: String(localized: "Danmaku Settings"),
							   symbol: "slider.horizontal.3", action: .tap {
				guard admit(), hasDanmakuSupport, danmakuEnabled, DanmakuFeatureGate.isEnabled() else { return }
				toggleDanmakuSettingsPanel()
			}))
		}
		if showsSponsorBlockControl {
			tools.append(.init(id: "player.sponsorBlock", label: String(localized: "SponsorBlock"),
							   symbol: "shield.lefthalf.filled", action: .tap {
				guard admit(), showsSponsorBlockControl else { return }
				showSponsorBlock = true
			}))
		}
		return tools
	}
}
