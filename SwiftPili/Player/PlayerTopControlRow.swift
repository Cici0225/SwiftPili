import Observation
import UIKit

@MainActor
final class PlayerTopControlContainer: UIView {
	enum Panel { case danmaku, subtitles, playlist }

	struct PanelScope: Equatable {
		let player: ObjectIdentifier
		let lease: PlayerOwnerLease
	}

	private final class Mount {
		let scope: PanelScope
		var superseded = false
		init(_ scope: PanelScope) { self.scope = scope }
	}

	// A reset task retains its mount until cleanup, even after the view is gone.
	private static let mounts = NSHashTable<Mount>.weakObjects()
	private var mount: Mount?

	struct Panels {
		var fullscreen, enabled, queueGone, danmaku, subtitles, playlist: Bool
		let ownsControls: @MainActor () -> Bool
		let close: @MainActor (Panel) -> Void
		let hold: @MainActor (Bool) -> Void
		var scope: PanelScope? = nil

		@MainActor func apply(after old: Self) {
			let switched = old.fullscreen != fullscreen
			let disable = old.enabled && !enabled
			let lostQueue = !old.queueGone && queueGone
			if switched || disable { close(.danmaku) }
			if switched { close(.subtitles) }
			if switched || lostQueue { close(.playlist) }
			guard switched || disable || lostQueue || old.danmaku != danmaku
					|| old.subtitles != subtitles || old.playlist != playlist,
				  ownsControls() else { return }
			hold(!switched && ((danmaku && !disable) || subtitles || (playlist && !lostQueue)))
		}

		@MainActor func disappear() {
			close(.playlist)
			guard ownsControls() else { return }
			close(.danmaku)
			close(.subtitles)
			hold(false)
		}
	}

	private var panels: Panels?
	private var applied: Panels?
	private(set) var panelUpdate: Task<Void, Never>?

	func updatePanels(_ next: Panels) {
		panels = next
		if window != nil { schedulePanels() }
	}

	override func didMoveToWindow() {
		super.didMoveToWindow()
		if panels != nil { schedulePanels() }
	}

	// Defer binding writes past updateUIView and coalesce transient window moves.
	private func schedulePanels() {
		panelUpdate?.cancel()
		if window != nil, let panels {
			if applied == nil { applied = panels }
			if mount?.scope != panels.scope {
				mount = panels.scope.map { scope in
					for old in Self.mounts.allObjects where old.scope == scope {
						old.superseded = true
					}
					let next = Mount(scope)
					Self.mounts.add(next)
					return next
				}
			}
		}
		panelUpdate = Task { @MainActor [weak self] in
			guard !Task.isCancelled, let self, let next = self.panels,
				  let previous = self.applied else { return }
			if self.window == nil {
				self.applied = nil
				let mount = self.mount
				self.mount = nil
				guard mount?.superseded != true else { return }
				next.disappear()
			} else {
				self.applied = next
				guard self.mount?.superseded != true else { return }
				next.apply(after: previous)
			}
		}
	}

	struct Layout {
		let fullscreen: Bool
		let top: CGFloat
		let horizontal: CGFloat
		private let buttonSize: CGFloat
		let expansionWidth: CGFloat

		func isExpanded(width: CGFloat) -> Bool {
			width >= expansionWidth
		}

		@MainActor
		init(fullscreen: Bool, top: CGFloat, horizontal: CGFloat) {
			self.fullscreen = fullscreen
			self.top = top
			self.horizontal = horizontal
			buttonSize = PlayerPageNavigationButtons.buttonSize
			expansionWidth = PlayerTopControlRow.expansionWidth(fullscreen: fullscreen) + 2 * horizontal
		}

		var height: CGFloat { top + buttonSize }

		func rowFrame(width: CGFloat) -> CGRect {
			CGRect(x: horizontal, y: top, width: max(0, width - 2 * horizontal),
				   height: buttonSize)
		}
	}

	let row = PlayerTopControlRow()
	private let more = PlayerMoreUIKitButton(triggerStyle: .playerChrome)
	private var configureMore: ((PlayerMoreUIKitButton, Bool) -> Void)?
	private var moreExpanded: Bool?
	private var controlsRevision: UInt64 = 0
	private var refresh: ((PlayerTopControlContainer) -> Void)?
	private var controlsVisible = true

	func setControlsVisible(_ visible: Bool) {
		guard controlsVisible != visible else { return }
		controlsVisible = visible
		row.setControlsVisible(visible)
		if !visible {
			controlsRevision &+= 1
		} else if let refresh {
			observeControls(refresh)
		}
	}

	func observeControls(_ update: @escaping (PlayerTopControlContainer) -> Void) {
		refresh = update
		controlsRevision &+= 1
		guard controlsVisible else {
			update(self)
			return
		}
		let token = controlsRevision
		withObservationTracking {
			update(self)
		} onChange: { [weak self] in
			Task { @MainActor in
				guard let self, self.controlsVisible, self.controlsRevision == token,
					  let refresh = self.refresh else { return }
				self.observeControls(refresh)
			}
		}
	}
	private var metrics: Layout?
	private var content: PlayerTopControlRow.Content?
	private var compactTools: [PlayerChromeItem] = []
	private var lastWidth: CGFloat?

	override init(frame: CGRect) {
		super.init(frame: frame)
		addSubview(row)
		more.accessibilityIdentifier = "player.more"
		more.isHidden = true
		addSubview(more)
		registerForTraitChanges([UITraitLayoutDirection.self]) { (view: PlayerTopControlContainer, _) in
			view.setNeedsLayout()
		}
	}

	/// Programmatically open the more menu (screenshot button, layout v4).
	func presentMoreMenu() {
		guard !more.isHidden, more.window != nil, more.isEnabled else { return }
		more.performPrimaryAction()
	}

	func bindMore(_ configure: @escaping (PlayerMoreUIKitButton, Bool) -> Void) {
		configureMore = configure
		moreExpanded = nil
		setNeedsLayout()
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	func configure(_ layout: Layout, content: PlayerTopControlRow.Content, compactTools: [PlayerChromeItem]) {
		metrics = layout
		self.content = content
		self.compactTools = compactTools
		lastWidth = nil
		setNeedsLayout()
	}

	func reset() {
		if applied != nil, let panels {
			panelUpdate?.cancel()
			panelUpdate = Task { @MainActor [mount] in
				guard !Task.isCancelled, mount?.superseded != true else { return }
				panels.disappear()
			}
		}
		mount = nil
		panels = nil
		applied = nil
		controlsRevision &+= 1
		refresh = nil
		configureMore = nil
		moreExpanded = nil
		more.isHidden = true
		more.detachSession()
		lastWidth = nil
		metrics = nil
		content = nil
		compactTools = []
		row.reset()
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		guard let metrics, var content else { return }
		let frame = metrics.rowFrame(width: bounds.width)
		let expanded = metrics.isExpanded(width: bounds.width)
		if let configureMore {
			let width = min(frame.width, PlayerPageNavigationButtons.buttonSize)
			let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
			more.frame = CGRect(x: rtl ? frame.minX : frame.maxX - width, y: frame.minY,
								width: width, height: frame.height)
			more.isHidden = width == 0
			if moreExpanded != expanded {
				moreExpanded = expanded
				configureMore(more, expanded)
			}
		}
		guard lastWidth != bounds.width else { return }
		lastWidth = bounds.width
		row.frame = frame
		content.fullscreen = metrics.fullscreen
		content.expanded = expanded
		content.showsStatus = metrics.fullscreen && bounds.width >= 400
		if !content.fullscreen && !content.expanded { content.tools = compactTools }
		row.configure(content)
	}

	override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
		let hit = super.hitTest(point, with: event)
		return hit === self ? nil : hit
	}
}

/// The More button owns its own presentations. Keep its trailing slot clear, even
/// when the page supplies navigation above the player instead of inside the row.
@MainActor
final class PlayerTopControlRow: UIView {
	static func isExpanded(width: CGFloat, fullscreen: Bool) -> Bool {
		width >= expansionWidth(fullscreen: fullscreen)
	}

	static func expansionWidth(fullscreen: Bool) -> CGFloat {
		let base = fullscreen ? PlayerChromeInsets.fullscreenHorizontalFloor : PlayerPageNavigationButtons.inlineHorizontalPadding
		return 540 - 2 * base
	}

	struct Content {
		var navigation: [PlayerChromeItem] = []
		var reservesNavigation = false
		var playback: [PlayerChromeItem] = []
		var tools: [PlayerChromeItem] = []
		var fullscreen = false
		var expanded = false
		var showsStatus = false
		/// Fullscreen layout v4 centered title; nil keeps the inline layout.
		var title: String? = nil
	}

	private let navigation = PlayerChromeButtonRow()
	private let toolbar = PlayerChromeButtonRow()
	private let titleView = PlayerMarqueeTitleView()
	private var statusView: PlayerLandscapeStatusView?
	private var controlsVisible = true
	private let sizingRow = PlayerChromeButtonRow()
	private var measuredWidths: [CGFloat] = []
	private var content: Content?
	private var lastWidth: CGFloat?

	override init(frame: CGRect) {
		super.init(frame: frame)
		addSubview(navigation)
		addSubview(toolbar)
		titleView.isHidden = true
		addSubview(titleView)
		sizingRow.isHidden = true
		addSubview(sizingRow)
		registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (row: PlayerTopControlRow, _) in
			guard let content = row.content else { return }
			row.measure(content)
			row.lastWidth = nil
			row.setNeedsLayout()
		}
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	func configure(_ content: Content) {
		self.content = content
		titleView.configure(text: content.title)
		measure(content)
		navigation.configure(leading: content.navigation, trailing: [], spacing: PlayerPageNavigationButtons.spacing)
		lastWidth = nil
		layoutControls(content)
		setNeedsLayout()
	}

	func setControlsVisible(_ visible: Bool) {
		controlsVisible = visible
		toolbar.setStatusActive(visible)
		statusView?.setActive(visible)
		titleView.isActive = visible
	}

	func reset() {
		content = nil
		titleView.configure(text: nil)
		titleView.isHidden = true
		statusView?.removeFromSuperview()
		statusView = nil
		measuredWidths = []
		sizingRow.reset()
		navigation.reset()
		toolbar.reset()
	}

	private func measure(_ content: Content) {
		let items = content.playback + content.tools
		let variable = items.filter { $0.title != nil || $0.style == .playbackMenu }
		// Measure before the visible row compacts titles or moves items into its menu.
		sizingRow.configure(leading: [], trailing: variable, spacing: 0)
		let minimum = PlayerPageNavigationButtons.buttonSize
		measuredWidths = items.map { item in
			guard item.title != nil || item.style == .playbackMenu,
				  let button = sizingRow.subviews.first(where: { $0.accessibilityIdentifier == item.id })
			else { return minimum }
			return max(minimum, ceil(button.intrinsicContentSize.width))
		}
	}

	override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
		let hit = super.hitTest(point, with: event)
		return hit === self ? nil : hit
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		guard let content else { return }
		layoutControls(content)
	}

	private func layoutControls(_ content: Content) {
		let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
		let direction: UISemanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
		if navigation.semanticContentAttribute != direction {
			navigation.semanticContentAttribute = direction
			toolbar.semanticContentAttribute = direction
			navigation.setNeedsLayout()
			toolbar.setNeedsLayout()
		}
		if content.fullscreen, let title = content.title, !title.isEmpty {
			layoutFullscreenTitle(content, rtl: rtl)
			return
		}
		titleView.isHidden = true
		statusView?.isHidden = true
		let button = PlayerPageNavigationButtons.buttonSize
		let more = min(bounds.width, button)
		let navWidth: CGFloat
		if content.fullscreen {
			navWidth = button
		} else {
			navWidth = content.reservesNavigation || !content.navigation.isEmpty ? PlayerPageNavigationButtons.slotWidth : 0
		}
		let leading = min(navWidth, bounds.width - more)
		let available = bounds.width - more - leading
		let gap: CGFloat = content.fullscreen && content.expanded ? 12 : 8
		let count = measuredWidths.count
		let required = measuredWidths.reduce(0, +) + CGFloat(max(0, count - 1)) * gap
		// The visible row can drop titles with a symbol and reduce gaps
		// before moving actions into a menu. Keep every hit target intact.
		let compactWidth = zip(content.playback + content.tools, measuredWidths)
			.reduce(CGFloat.zero) { $0 + ($1.0.symbol == nil ? $1.1 : button) }
		let group = (!content.tools.isEmpty && content.fullscreen && !content.expanded)
			|| (count > 1 && compactWidth > available)
		var direct = count
		var used = required
		if group {
			direct = 0
			used = button
			for width in measuredWidths.prefix(content.playback.count) {
				guard used + gap + width <= available else { break }
				used += gap + width
				direct += 1
			}
		}
		let spare = max(0, available - used)
		let trailingGap = min(gap, spare)
		let leadingGap = leading > 0 ? min(gap, spare - trailingGap) : 0
		let width = available - leadingGap - trailingGap
		navigation.frame = CGRect(x: rtl ? bounds.width - leading : 0, y: 0, width: leading, height: button)
		toolbar.frame = CGRect(x: rtl ? more + trailingGap : leading + leadingGap, y: 0, width: width, height: button)
		guard lastWidth != bounds.width else { return }
		lastWidth = bounds.width
		var items = content.playback + content.tools
		if group {
			let menu = Array(items.dropFirst(direct))
			items = Array(items.prefix(direct))
			items.append(.init(id: "player.tools", label: String(localized: "Player Tools"),
							   symbol: "slider.horizontal.3", action: .menu { menu.map { $0.menuElement() } }))
		}
		toolbar.configure(leading: [], trailing: items, spacing: gap, showsStatus: content.showsStatus)
	}

	/// Layout v4: back, time/battery, centered scrolling title, tools, more.
	private func layoutFullscreenTitle(_ content: Content, rtl: Bool) {
		let button = PlayerPageNavigationButtons.buttonSize
		let more = min(bounds.width, button)
		let gap: CGFloat = bounds.width >= 700 ? 12 : 8
		let tools = content.playback + content.tools
		let toolsWidth = measuredWidths.reduce(0, +) + gap * CGFloat(max(0, tools.count - 1))
		navigation.frame = CGRect(x: rtl ? bounds.width - button : 0, y: 0, width: button, height: button)
		// Tools sit left of the more button; cap so the toolbar's own
		// collapse logic takes over on very narrow widths.
		let maxTools = max(button, bounds.width - more - button - 2 * gap)
		let toolbarWidth = min(toolsWidth, maxTools)
		let toolbarX = bounds.width - more - gap - toolbarWidth
		toolbar.frame = CGRect(x: rtl ? more + gap : toolbarX, y: 0, width: toolbarWidth, height: button)
		var titleX = button + gap
		if bounds.width >= 400 {
			let status = statusView ?? PlayerLandscapeStatusView()
			if statusView == nil {
				statusView = status
				status.setActive(controlsVisible)
				addSubview(status)
			}
			status.isHidden = false
			let statusWidth = status.reservedWidth
			status.frame = CGRect(x: rtl ? bounds.width - titleX - statusWidth : titleX,
								  y: 0, width: statusWidth, height: button)
			titleX += statusWidth + gap
		} else {
			statusView?.isHidden = true
		}
		let titleWidth = toolbarX - gap - titleX
		titleView.isHidden = titleWidth < 80
		if !titleView.isHidden {
			titleView.frame = CGRect(x: rtl ? bounds.width - titleX - titleWidth : titleX,
									 y: 0, width: titleWidth, height: button)
		}
		guard lastWidth != bounds.width else { return }
		lastWidth = bounds.width
		toolbar.configure(leading: [], trailing: tools, spacing: gap, showsStatus: false)
	}
}

/// Centered fullscreen title; scrolls (marquee) when it does not fit.
@MainActor
final class PlayerMarqueeTitleView: UIView {
	private let label = UILabel()
	private var text: String?
	private var animating = false
	var isActive = true {
		didSet { if isActive != oldValue { restart() } }
	}

	override init(frame: CGRect) {
		super.init(frame: frame)
		isUserInteractionEnabled = false
		clipsToBounds = true
		label.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
			for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 19)
		label.textColor = .white.withAlphaComponent(0.95)
		label.adjustsFontForContentSizeCategory = true
		label.shadowColor = UIColor.black.withAlphaComponent(0.45)
		label.shadowOffset = CGSize(width: 0, height: 1)
		label.lineBreakMode = .byClipping
		addSubview(label)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	func configure(text: String?) {
		guard text != self.text else { return }
		self.text = text
		label.text = text
		accessibilityLabel = text
		isAccessibilityElement = text != nil
		setNeedsLayout()
		restart()
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		let width = ceil(label.intrinsicContentSize.width)
		if width <= bounds.width {
			label.frame = CGRect(x: (bounds.width - width) / 2, y: 0,
								 width: width, height: bounds.height)
		} else if !animating {
			label.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
		}
		restart()
	}

	private func restart() {
		let width = ceil(label.intrinsicContentSize.width)
		let overflow = width - bounds.width
		guard isActive, window != nil, !isHidden, overflow > 0,
			  !UIAccessibility.isReduceMotionEnabled else {
			if animating {
				animating = false
				label.layer.removeAllAnimations()
				label.frame.origin.x = overflow > 0 ? 0 : (bounds.width - width) / 2
			}
			return
		}
		guard !animating else { return }
		animating = true
		label.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
		let distance = overflow + 24
		UIView.animate(withDuration: Double(distance) / 36, delay: 1.2,
					   options: [.curveLinear, .repeat, .autoreverse, .allowUserInteraction]) {
			self.label.frame.origin.x = -distance
		}
	}

	override func didMoveToWindow() {
		super.didMoveToWindow()
		restart()
	}
}
