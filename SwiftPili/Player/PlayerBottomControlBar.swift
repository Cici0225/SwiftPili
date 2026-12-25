import SwiftUI
import UIKit

// Stable across clock samples; only changes to the transport inputs rebuild the actions.
@MainActor
final class PlayerBottomChromeContent {
	let scope: PlayerBottomChromeOwner
	let showsTransport: Bool
	let showNetworkSpeed: Bool
	let leading: [PlayerChromeItem]
	let trailing: [PlayerChromeItem]
	let fullscreen: Bool
	let locked: Bool

	init(actions: PlayerBottomChromeActions, showsTransport: Bool, showNetworkSpeed: Bool) {
		scope = actions.scope
		self.showsTransport = showsTransport
		self.showNetworkSpeed = showNetworkSpeed
		leading = showsTransport ? actions.leadingItems : []
		trailing = showsTransport ? actions.trailingItems : []
		fullscreen = actions.player.isFullscreen
		locked = actions.player.controlsLocked
	}
}

final class PlayerControlsContainer: UIView {
	let bottom = PlayerBottomChromeView()
	let side = PlayerFullscreenSideControlsView()
	private var onlineText: String?
	private var onlineKey: String?
	private var onlineTask: Task<Void, Never>?
	private(set) var top: PlayerTopControlContainer?
	private var topHeight: CGFloat = 0
	private var inlineControls = false
	private weak var lastContent: PlayerBottomChromeContent?
	private var lastLayout: PlayerBottomChromeLayout?
	let seekRuntime = SeekStripRuntime()
	private let controlsBinder = ObservationBinder<(PlayerTopControlContainer.Layout, PlayerBottomChromeContent)>()
	private let stripBinder = ObservationBinder<(SeekStripRuntime.Session.Plan, PlayerBottomChromeView.Strip?)>()
	private var stripStartGeneration: UInt64 = 0
	private var controlsVisible = true

	func setControlsVisible(_ visible: Bool) {
		guard controlsVisible != visible else { return }
		controlsVisible = visible
		top?.setControlsVisible(visible)
		if visible, window != nil {
			controlsBinder.resume()
			stripBinder.resume()
		} else if !visible {
			controlsBinder.suspend()
			stripBinder.suspend()
			seekRuntime.sample(every: nil)
		}
	}

	struct Preferences {
		let danmaku: Binding<Bool>
		let highEnergy: Bool
		let loading: String
		let persistence: String
		let legacySpeed: Bool
		var resolvedShowNetworkSpeed: Bool {
			guard let mode = PlayerLoadingDisplayMode(rawValue: loading) else { return legacySpeed }
			return mode == .seekBarCapsule
		}

		@MainActor static func current() -> Self { PlayerStagePreferences.shared.currentControls() }
	}

	func bind(_ input: PlayerControlsInput, display: PlayerControlsDisplay, panels: PlayerMorePanelController,
			  preferences: Preferences = .current()) {
		isUserInteractionEnabled = display.enabled
		let player = input.player
		let toggle = Binding<Bool>(get: { preferences.danmaku.wrappedValue }, set: { [weak self] value in
			preferences.danmaku.wrappedValue = value
			self?.controlsBinder.invalidate(forceApply: true)
		})
		controlsBinder.start(derive: {
			let fullscreen = player.isFullscreen
			let layout = PlayerTopControlContainer.Layout(
				fullscreen: fullscreen, top: PlayerPageNavigationButtons.topPadding + input.chromeInsets.top,
				horizontal: input.chromeInsets.horizontal + (fullscreen ? 0 : PlayerPageNavigationButtons.inlineHorizontalPadding))
			let scope = PlayerBottomChromeOwner(owner: input.owner,
				lease: input.isCurrentOwner ? (input.screenLease ?? player.currentOwnerLease) : nil,
				sceneID: display.sceneID, receipt: input.presentationReceipt, hostIdentity: input.fullscreenHostIdentity)
			let actions = PlayerBottomChromeActions(player: player, scope: scope, danmakuEnabled: toggle.wrappedValue, danmakuToggle: toggle, danmakuPanelPresented: input.$danmakuPanelPresented, liveQualityControl: input.liveQualityControl, playlistPanelPresented: input.$playlistPanelPresented, subtitlePanelPresented: input.$subtitlePanelPresented,
				panels: panels, screenLease: input.screenLease, presentationReceipt: input.presentationReceipt,
				fullscreenHostIdentity: input.fullscreenHostIdentity,
				onOpenVideoEnhancementDrawer: input.onOpenVideoEnhancementDrawer,
				onOpenEqualizerDrawer: input.onOpenEqualizerDrawer)
			return (layout, PlayerBottomChromeContent(actions: actions,
				showsTransport: input.transportPlacement == .playerBottomEdge && !input.suppressTransportRow,
				showNetworkSpeed: preferences.resolvedShowNetworkSpeed))
		}, apply: { [weak self] snapshot, _ in
			guard let self else { return }
			let (layout, content) = snapshot
			let bar = input.topInput(sceneID: display.sceneID, enabled: toggle, panels: panels)
			self.inlineControls = !layout.fullscreen
			let installedTop = self.installTop(height: layout.height)
			installedTop.setControlsVisible(self.controlsVisible)
			installedTop.bind(bar, layout: layout)
			self.applySideControls(player: player, content: content, top: installedTop,
								   horizontalInset: input.chromeInsets.horizontal)
			let session = SeekStripRuntime.Session(runtime: self.seekRuntime, player: player, owner: input.owner,
				isCurrentOwner: input.isCurrentOwner, gestureDisplay: input.gestureDisplay, chromeInsets: input.chromeInsets,
				containerHeight: input.containerHeight, suppressScrubPreview: input.suppressScrubPreview,
				embeddedInBottomBar: true, controlsVisible: self.controlsVisible,
				controlAnimation: input.controlAnimation, bottomChrome: content,
				highEnergyBarEnabled: preferences.highEnergy, loadingDisplayModeRaw: preferences.loading,
				speedCapsulePersistenceRaw: preferences.persistence, legacyShowNetworkSpeed: preferences.legacySpeed)
			// Subscribe the mounted strip to playback time outside the parent
			// page's observation scope. A newer bind or reset supersedes this one.
			self.stripStartGeneration &+= 1
			let startToken = self.stripStartGeneration
			let shouldDefer = display.active && input.isCurrentOwner && self.window != nil && self.controlsVisible
			if shouldDefer || !self.controlsVisible || self.window == nil { self.stripBinder.suspend() }
			self.stripBinder.start(derive: {
				let plan = session.plan(active: display.active, scale: display.scale)
				return (plan, plan.bottomStrip())
			}, apply: { [weak self] stripSnapshot, _ in
				guard let self else { return }
				let (plan, strip) = stripSnapshot
				self.bindBottom(player: player, gestureDisplay: input.gestureDisplay, content: content,
								layout: plan.layout, strip: strip, lifecycle: plan.lifecycle, display: display)
			})
			if !self.controlsVisible || self.window == nil {
				self.stripBinder.suspend()
				self.seekRuntime.sample(every: nil)
			} else if shouldDefer {
				Task { @MainActor [weak self] in
					guard let self, self.stripStartGeneration == startToken,
						  self.window != nil, self.controlsVisible else { return }
					self.stripBinder.resume()
				}
			} else if self.window != nil {
				self.stripBinder.resume()
			}
		})
		if !controlsVisible || window == nil {
			controlsBinder.suspend()
			stripBinder.suspend()
			seekRuntime.sample(every: nil)
		}
	}

	func bindBottom(player: PlayerViewModel, gestureDisplay: PlayerGestureDisplay,
					content: PlayerBottomChromeContent, layout: PlayerBottomChromeLayout?,
					strip: PlayerBottomChromeView.Strip?, lifecycle: SeekStripRuntime.Lifecycle,
					display: PlayerControlsDisplay) {
		let view = bottom
		guard let layout else {
			lastLayout = nil
			view.reset()
			return
		}
		view.onFlexibleCollapsedChanged = { [weak player] collapsed in
			player?.fullscreenComposeInMore = collapsed
		}
		if lastContent !== content || lastLayout != layout {
			lastContent = content
			lastLayout = layout
			view.configure(layout: layout, leading: content.leading, trailing: content.trailing)
		}
		view.mount.bind(lifecycle, to: view)
		view.readout.bind(PlayerTransportTimeRow(
			player: player, owner: content.scope, gestureDisplay: gestureDisplay, showNetworkSpeed: content.showNetworkSpeed,
			accessibilityEnabled: display.accessibilityEnabled, localeIdentifier: display.localeIdentifier,
			accent: display.accent, reduceMotion: display.motion.reduceMotion
		))
		var next = strip
		next?.bar.accent = display.accent
		next?.bar.reduceMotion = display.motion.reducesGeometry
		if !display.enabled { next?.bar.enabled = false }
		view.updateStrip(next)
	}

	override init(frame: CGRect) {
		super.init(frame: frame)
		addSubview(bottom)
		side.isHidden = true
		addSubview(side)
	}

	private func applySideControls(player: PlayerViewModel, content: PlayerBottomChromeContent,
								   top: PlayerTopControlContainer, horizontalInset: CGFloat) {
		if !content.fullscreen {
			if player.controlsLocked { player.controlsLocked = false }
			if player.fullscreenComposeInMore { player.fullscreenComposeInMore = false }
		}
		side.isHidden = !content.fullscreen
		side.horizontalInset = max(12, horizontalInset)
		top.isHidden = content.locked
		bottom.isHidden = content.locked
		refreshOnline(player: player, fullscreen: content.fullscreen)
		let scope = content.scope
		side.configure(locked: content.locked, onlineText: onlineText, onToggleLock: { [weak player] in
			guard let player, player.isFullscreen, scope.isCurrent(for: player) else { return }
			player.controlsLocked.toggle()
			if player.controlsLocked {
				player.hideControlsTask?.cancel()
				player.hideControlsTask = nil
				player.showControls = true
			} else {
				player.scheduleHideControls()
			}
		}, onScreenshot: { [weak self, weak player] in
			guard let player, player.isFullscreen, !player.controlsLocked,
				  scope.isCurrent(for: player) else { return }
			player.captureScreenshot()
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak player] in
				guard let player, player.isFullscreen, !player.controlsLocked else { return }
				self?.top?.presentMoreMenu()
			}
		})
	}

	private func refreshOnline(player: PlayerViewModel, fullscreen: Bool) {
		guard fullscreen, player.mode.usesOnlineVODServices,
			  let aid = player.currentAid, let cid = player.currentCid else {
			onlineTask?.cancel()
			onlineTask = nil
			onlineKey = nil
			onlineText = nil
			return
		}
		let key = "\(aid)/\(cid)"
		guard key != onlineKey else { return }
		onlineKey = key
		onlineText = nil
		onlineTask?.cancel()
		onlineTask = Task { @MainActor [weak self, weak player] in
			let result = try? await VideoAPI.getOnlineTotal(aid: aid, cid: cid)
			guard !Task.isCancelled, let self, self.onlineKey == key,
				  player?.currentAid == aid, player?.currentCid == cid else { return }
			if let total = result?.total, !total.isEmpty {
				self.onlineText = String(localized: "\(total) watching")
				self.side.setOnlineText(self.onlineText)
			}
		}
	}

	required init?(coder: NSCoder) { nil }

	func installTop(height: CGFloat) -> PlayerTopControlContainer {
		let host = top ?? PlayerTopControlContainer(frame: .zero)
		if top == nil {
			top = host
			addSubview(host)
		}
		topHeight = height
		setNeedsLayout()
		return host
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		// Keep the dimming scrim full-bleed across the player frame so there is no
		// brightness seam under the cover display's vertical bar; only interactive
		// controls clear the vertical system controls.
		let area = inlineControls ? foldingInlineSafeFrame : bounds
		let controlInsets = UIEdgeInsets(
			top: 0,
			left: max(0, area.minX - bounds.minX),
			bottom: 0,
			right: max(0, bounds.maxX - area.maxX)
		)
		bottom.frame = bounds
		bottom.controlHorizontalInsets = controlInsets
		side.frame = bounds
		top?.frame = CGRect(x: area.minX, y: area.minY, width: area.width, height: topHeight)
	}

	override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
		let hit = super.hitTest(point, with: event)
		return hit === self ? nil : hit
	}

	override func didMoveToWindow() {
		super.didMoveToWindow()
		if window == nil || !controlsVisible {
			controlsBinder.suspend()
			stripBinder.suspend()
			seekRuntime.sample(every: nil)
		} else {
			controlsBinder.resume()
			stripBinder.resume()
		}
	}

	func reset() {
		stripStartGeneration &+= 1
		controlsBinder.stop()
		stripBinder.stop()
		lastContent = nil
		lastLayout = nil
		top?.reset()
		top?.removeFromSuperview()
		top = nil
		onlineTask?.cancel()
		onlineTask = nil
		onlineKey = nil
		onlineText = nil
		side.reset()
		side.isHidden = true
		bottom.isHidden = false
		bottom.reset()
	}
}

@MainActor
struct PlayerBottomChromeActions {
	let player: PlayerViewModel
	let scope: PlayerBottomChromeOwner
	let danmakuEnabled: Bool
	@Binding var danmakuToggle: Bool
	@Binding var danmakuPanelPresented: Bool
	let liveQualityControl: LiveQualityControl?
	@Binding var playlistPanelPresented: Bool
	@Binding var subtitlePanelPresented: Bool
	// Display & Audio entry: the same panel controller and presentation
	// identity the top bar's more menu binds, so both triggers
	// reserve/present through one owner.
	let panels: PlayerMorePanelController
	let screenLease: PlayerOwnerLease?
	let presentationReceipt: PlayerPresentationReceipt?
	let fullscreenHostIdentity: UUID?
	let onOpenVideoEnhancementDrawer: ((PlayerVideoEnhancementPresentation) -> Void)?
	let onOpenEqualizerDrawer: ((PlayerEqualizerDrawerRequest) -> Void)?

	private var moreControl: PlayerMoreControl {
		PlayerMoreControl(player: player, screenLease: screenLease,
						  presentationReceipt: presentationReceipt,
						  fullscreenHostIdentity: fullscreenHostIdentity,
						  onOpenVideoEnhancementDrawer: onOpenVideoEnhancementDrawer,
						  onOpenEqualizerDrawer: onOpenEqualizerDrawer)
			.bound(panels: panels)
	}

	private var hasDanmakuSupport: Bool {
		player.supportsDanmakuControls
			|| (player.mode == .offline && player.hasRegisteredOfflineDanmaku)
	}

	static func button(_ id: String, _ label: String, _ symbol: String, enabled: Bool = true,
					   required: Bool = false, title: String? = nil, style: PlayerChromeItem.Style = .transport,
					   perform: @escaping () -> Void) -> PlayerChromeItem {
		PlayerChromeItem(id: "player.\(id)", label: label, symbol: symbol, title: title,
						 color: enabled ? .white : .white.withAlphaComponent(0.35),
						 style: style, enabled: enabled, canCollapse: !required,
						 action: .tap { if enabled { perform() } })
	}

	private func transportItem(_ id: String, _ label: String, _ symbol: String, enabled: Bool = true,
							   required: Bool = false, title: String? = nil, style: PlayerChromeItem.Style = .transport,
							   perform: @escaping () -> Void) -> PlayerChromeItem {
		let generation = player.loadGeneration
		let fullscreen = player.isFullscreen
		let account = AccountManager.shared.identityRevision
		return Self.button(id, label, symbol, enabled: enabled, required: required, title: title, style: style) {
			guard scope.isCurrent(for: player), player.loadGeneration == generation,
				  account == AccountManager.shared.identityRevision,
				  player.isFullscreen == fullscreen else { return }
			perform()
		}
	}

	/// Menu item with the same admission snapshot as transportItem: a menu
	/// built for a superseded load/fullscreen state must not act.
	private func menuItem(_ id: String, _ label: String, _ symbol: String?, title: String? = nil,
						  build: @escaping @MainActor (@escaping @MainActor () -> Bool) -> [UIMenuElement])
		-> PlayerChromeItem {
		let generation = player.loadGeneration
		let fullscreen = player.isFullscreen
		let account = AccountManager.shared.identityRevision
		let ownerScope = scope
		let ownerPlayer = player
		let ownerPanels = panels
		return PlayerChromeItem(id: "player.\(id)", label: label, symbol: symbol, title: title,
								value: title, style: .transport, action: .menu {
			build {
				ownerScope.isCurrent(for: ownerPlayer)
					&& ownerPlayer.loadGeneration == generation
					&& account == AccountManager.shared.identityRevision
					&& ownerPlayer.isFullscreen == fullscreen
					&& !ownerPanels.occupied
			}
		})
	}

	var fullscreenItem: PlayerChromeItem {
		let fullscreen = player.isFullscreen
		return transportItem("fullscreen", fullscreen ? String(localized: "Exit fullscreen") : String(localized: "Enter fullscreen"),
							 fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
							 required: true) {
			player.requestFullscreenTransition(target: !fullscreen, source: .button)
		}
	}

	private var playPauseItem: PlayerChromeItem {
		let label = player.playbackEnded ? String(localized: "Replay")
			: (player.isPlaying ? String(localized: "Pause") : String(localized: "Play"))
		let symbol = player.playbackEnded ? "arrow.counterclockwise" : (player.isPlaying ? "pause.fill" : "play.fill")
		return transportItem("playPause", label, symbol, required: true) { player.togglePlayPause() }
	}

	private var previousItem: PlayerChromeItem? {
		guard player.onPreviousEpisode != nil else { return nil }
		return transportItem("previous", String(localized: "Previous Episode"), "backward.end.fill", style: .episode) {
			guard let previous = player.onPreviousEpisode else { return }
			player.cancelEndedAutoAdvance()
			previous()
		}
	}

	private var nextItem: PlayerChromeItem? {
		guard player.onNextEpisode != nil else { return nil }
		return transportItem("next", String(localized: "Next Episode"), "forward.end.fill", style: .episode) {
			guard let next = player.onNextEpisode else { return }
			player.cancelEndedAutoAdvance()
			next()
		}
	}

	private var composeItem: PlayerChromeItem? {
		let online = player.mode.usesOnlineVODServices
		let loggedIn = AuthManager.shared.isLoggedIn
		let send = DetailDanmakuEntryPolicy.chromeShowsSendEntry(usesOnlineVODServices: online,
			danmakuEnabled: danmakuEnabled, isLoggedIn: loggedIn, isFullscreen: player.isFullscreen)
		guard send || DetailDanmakuEntryPolicy.chromeShowsLoginToSend(usesOnlineVODServices: online,
			danmakuEnabled: danmakuEnabled, isLoggedIn: loggedIn, isFullscreen: player.isFullscreen)
		else { return nil }
		let title = send ? String(localized: "Send danmaku") : String(localized: "Log in to send danmaku")
		var item = transportItem(send ? "danmakuComposer" : "danmakuLoginToSend", title,
								   send ? "paperplane" : "person.crop.circle", title: title, style: .compose) {
			guard danmakuEnabled, DanmakuFeatureGate.isEnabled(), player.mode.usesOnlineVODServices,
				  AuthManager.shared.isLoggedIn == send else { return }
			if send { player.fullscreenDanmakuComposerPresented = true }
			else { player.requestLoginFromFullscreen(sceneID: scope.sceneID) }
		}
		// Layout v4: the composer stretches into the bottom row's spare
		// width; below 180pt it collapses into the top-right more menu.
		if player.isFullscreen { item.flexibleMinWidth = 180 }
		return item
	}

	private var playlistItem: PlayerChromeItem? {
		guard player.hasDrawerQueue, let queue = player.activeDrawerQueue else { return nil }
		let position = "\(queue.displayIndex)/\(queue.totalCount)"
		let label = queue.isPlaylist ? String(localized: "Playlist") : String(localized: "Episodes")
		return transportItem("playlist", label, "list.bullet.rectangle", title: position, style: .count) {
			guard player.hasDrawerQueue else { return }
			playlistPanelPresented = true
		}
	}

	private var subtitlesItem: PlayerChromeItem? {
		guard player.mode.usesOnlineVODServices || player.mode == .offline else { return nil }
		return transportItem("subtitles", String(localized: "Subtitles"),
							   player.hasAnyActiveSubtitle ? "captions.bubble.fill" : "captions.bubble") {
			subtitlePanelPresented.toggle()
		}
	}

	private var displayAudioItem: PlayerChromeItem {
		let control = moreControl
		return menuItem("displayAudio", String(localized: "Display & Audio"), "sparkles.tv") { admit in
			control.displayAndAudioMenuElements(admit: admit)
		}
	}

	private var speedItem: PlayerChromeItem? {
		guard player.mode.supportsPlaybackRate else { return nil }
		let title = PlayerMoreUIMenuBuilder.speedLabel(Double(player.playbackRate))
		return menuItem("speed", String(localized: "Speed"), nil, title: title) { admit in
			PlayerMoreUIMenuBuilder.speedMenu(player: player, showsCurrent: false,
											  actionAdmission: admit).children
		}
	}

	private var qualityItem: PlayerChromeItem? {
		if let live = liveQualityControl, !live.options.isEmpty {
			let title = live.currentLabel ?? String(localized: "Auto")
			return menuItem("liveQuality", String(localized: "Video quality \(title)"), nil, title: title) { admit in
				PlayerPlaybackOptionsMenu.live(live, admit: admit)
			}
		}
		guard player.mode.usesOnlineVODServices, !player.availableQualities.isEmpty else { return nil }
		let title = PlayerViewModel.qualityMap[player.currentQuality] ?? "\(player.currentQuality)"
		return menuItem("quality", String(localized: "Resolution"), nil, title: title) { admit in
			var elements: [UIMenuElement] = [
				PlayerMoreUIMenuBuilder.resolutionMenu(player: player, showsCurrent: false,
													   actionAdmission: admit)
			]
			if player.availableAudioTiers.count > 1 {
				let tiers = player.availableAudioTiers.map { tier in
					UIAction(title: tier.label, state: tier == player.playingAudioTier ? .on : .off) { _ in
						Task { @MainActor in
							guard admit(), player.availableAudioTiers.contains(tier) else { return }
							await player.switchAudioQuality(tier)
						}
					}
				}
				elements.append(UIMenu(title: String(localized: "Audio Quality"),
									   image: UIImage(systemName: "waveform"), children: tiers))
			}
			return elements
		}
	}

	/// Bottom row, left group. Fullscreen layout v6: previous, play/pause,
	/// next, speed, danmaku toggle, danmaku settings (hidden while danmaku
	/// is off), then the flexible composer (centered by the row layout).
	var leadingItems: [PlayerChromeItem] {
		var items: [PlayerChromeItem] = []
		if let previousItem { items.append(previousItem) }
		items.append(playPauseItem)
		if let nextItem { items.append(nextItem) }
		if player.isFullscreen {
			if let speedItem { items.append(speedItem) }
			if DetailDanmakuEntryPolicy.chromeShowsToggle(usesOnlineVODServices: hasDanmakuSupport,
														  hasOfflineDanmaku: player.hasRegisteredOfflineDanmaku) {
				var toggle = transportItem("danmaku", String(localized: "Danmaku"),
					danmakuEnabled ? DanmakuSymbolIcon.activeSymbolName : DanmakuSymbolIcon.inactiveSymbolName) {
					danmakuToggle.toggle()
				}
				toggle.value = danmakuEnabled ? String(localized: "On") : String(localized: "Off")
				toggle.color = danmakuEnabled ? .biliAccent : .white.withAlphaComponent(0.92)
				items.append(toggle)
			}
			if DetailDanmakuEntryPolicy.chromeShowsSettings(usesOnlineVODServices: hasDanmakuSupport,
				hasOfflineDanmaku: player.hasRegisteredOfflineDanmaku, danmakuEnabled: danmakuEnabled,
				isFullscreen: true) {
				items.append(transportItem("danmakuSettings", String(localized: "Danmaku Settings"),
										   "slider.horizontal.3") {
					guard hasDanmakuSupport, danmakuEnabled, DanmakuFeatureGate.isEnabled() else { return }
					danmakuPanelPresented.toggle()
					player.setDanmakuSettingsHold(danmakuPanelPresented || subtitlePanelPresented
						|| playlistPanelPresented)
				})
			}
			if let composeItem { items.append(composeItem) }
			return items
		}
		// Inline v5: left keeps only previous / play-pause / next.
		return items
	}

	/// Bottom row, right group. Fullscreen v6: CC, Display & Audio,
	/// quality, playlist (speed moved left of the composer in v6; no
	/// exit-fullscreen button, leave via back/gesture).
	/// Inline v5: subtitles, enter fullscreen.
	var trailingItems: [PlayerChromeItem] {
		guard player.isFullscreen else {
			var items: [PlayerChromeItem] = []
			if let subtitlesItem { items.append(subtitlesItem) }
			items.append(fullscreenItem)
			return items
		}
		var items: [PlayerChromeItem] = []
		if let subtitlesItem { items.append(subtitlesItem) }
		items.append(displayAudioItem)
		if let qualityItem { items.append(qualityItem) }
		if let playlistItem { items.append(playlistItem) }
		return items
	}
}
