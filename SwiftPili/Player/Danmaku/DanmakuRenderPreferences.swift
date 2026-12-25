import Foundation
import os

enum DanmakuPresentation: Sendable, Equatable {
	case inline
	case fullscreen
}

struct DanmakuRenderPreferences: Equatable, Sendable {
	private final class StandardCache: Sendable {
		struct Snapshot: Sendable {
			var preferences: DanmakuRenderPreferences?
			var smartMask: Bool?
		}

		static let shared = StandardCache()
		private let state = OSAllocatedUnfairLock(initialState: Snapshot())
		private nonisolated(unsafe) let observers: [NSObjectProtocol]

		private init() {
			let state = self.state
			let clear: @Sendable (Notification) -> Void = { _ in
				state.withLock {
					$0.preferences = nil
					$0.smartMask = nil
				}
			}
			let token1 = NotificationCenter.default.addObserver(
				forName: UserDefaults.didChangeNotification,
				object: UserDefaults.standard,
				queue: nil,
				using: clear
			)
			let token2 = NotificationCenter.default.addObserver(
				forName: .danmakuPreferencesCommit,
				object: nil,
				queue: nil,
				using: clear
			)
			observers = [token1, token2]
		}

		func invalidate() {
			state.withLock {
				$0.preferences = nil
				$0.smartMask = nil
			}
		}

		func preferences(loader: () -> DanmakuRenderPreferences) -> DanmakuRenderPreferences {
			if let cached = state.withLock({ $0.preferences }) {
				return cached
			}
			let loaded = loader()
			state.withLock { $0.preferences = loaded }
			return loaded
		}

		func smartMask(loader: () -> Bool) -> Bool {
			if let cached = state.withLock({ $0.smartMask }) {
				return cached
			}
			let loaded = loader()
			state.withLock { $0.smartMask = loaded }
			return loaded
		}
	}

	static let opacityKey = "danmaku_opacity"
	static let fontScaleKey = "danmaku_font_scale"
	static let fullscreenFontScaleKey = "danmaku_font_scale_fullscreen"

	static func setInlineFontScale(_ value: Double, in defaults: UserDefaults = .standard) {
		if defaults.object(forKey: fullscreenFontScaleKey) == nil {
			defaults.set(load(defaults).fullscreenFontScale, forKey: fullscreenFontScaleKey)
		}
		defaults.set(value, forKey: fontScaleKey)
		if defaults === UserDefaults.standard {
			StandardCache.shared.invalidate()
		}
	}
	static let scrollLifetimeKey = "danmaku_scroll_lifetime"
	static let displayAreaKey = "danmaku_display_area"
	static let showScrollKey = "danmaku_show_scroll"
	static let showTopKey = "danmaku_show_top"
	static let showBottomKey = "danmaku_show_bottom"
	static let avoidOverlapKey = "danmaku_avoid_overlap"
	static let smartMaskKey = "danmaku_smart_mask"
	static let defaultSmartMask = true
	static let blockKeywordsKey = "danmaku_block_keywords"
	static let blockSenderHashesKey = "danmaku_block_sender_hashes"
	static let mergeDuplicatesKey = "danmaku_merge_duplicates"
	static let defaultMergeDuplicates = true
	static let whitelistKeywordsKey = "danmaku_whitelist_keywords"
	static let whitelistSendersKey = "danmaku_whitelist_senders"

	static let opacityRange: ClosedRange<Double> = 0 ... 1
	static let fontScaleRange: ClosedRange<Double> = 0.5 ... 2
	static let scrollLifetimeRange: ClosedRange<Double> = 4 ... 16
	static let displayAreaRange: ClosedRange<Double> = 0.1 ... 1

	static func effectiveDisplayArea(_ value: Double) -> Double {
		guard value.isFinite else { return defaultDisplayArea }
		return min(displayAreaRange.upperBound, max(displayAreaRange.lowerBound, value))
	}

	static let defaultOpacity = 0.85
	static let defaultFontScale = 1.0
	static let defaultScrollLifetime = 9.0
	static let defaultDisplayArea = 0.5
	static let defaultAvoidOverlap = true
	private static let displayTuningMigrationV2Key = "danmaku_display_tuning_v2"

	static let referenceWireFontSize = 25
	static let fontPictureReference: Double = 360
	static let fontHeightAnchor: Double = 220
	static let bulletPointSizeRange: ClosedRange<Double> = 10 ... 48
	static let laneHeightFactor = 1.52

	static let inlineReferencePointSize: Double = 15
	static let fullscreenReferencePointSize: Double = 18.5

	static func referencePointSize(for presentation: DanmakuPresentation) -> Double {
		switch presentation {
		case .inline: inlineReferencePointSize
		case .fullscreen: fullscreenReferencePointSize
		}
	}

	static func verticalInset(for presentation: DanmakuPresentation) -> Double {
		switch presentation {
		case .inline: 6
		case .fullscreen: 12
		}
	}

	static let overlapClearFraction = 0.25

	var opacity: Double
	var fontScale: Double
	var fullscreenFontScale: Double
	var scrollLifetime: TimeInterval
	var displayArea: Double
	var showsScroll: Bool
	var showsTop: Bool
	var showsBottom: Bool
	var avoidsOverlap: Bool
	var blockedKeywords: [String] {
		didSet {
			foldedBlockedKeywords = Self.foldKeywords(blockedKeywords)
		}
	}
	var blockedSenderHashes: [String] {
		didSet {
			normalizedBlockedSenderHashes = Self.normalizeSenderHashes(blockedSenderHashes)
		}
	}
	/// Pakku-style duplicate merging (default on).
	var mergesDuplicates: Bool
	/// Whitelist: matching text or sender is exempt from keyword/sender
	/// blocking everywhere (VOD render, danmaku list, live chat).
	var whitelistKeywords: [String] {
		didSet { foldedWhitelistKeywords = Self.foldKeywords(whitelistKeywords) }
	}
	/// Sender hashes (VOD) or numeric UIDs (live), stored as strings.
	var whitelistSenders: [String] {
		didSet { normalizedWhitelistSenders = Self.normalizeSenderHashes(whitelistSenders) }
	}
	private var foldedBlockedKeywords: [String]
	private var normalizedBlockedSenderHashes: Set<String>
	private var foldedWhitelistKeywords: [String]
	private var normalizedWhitelistSenders: Set<String>

	init(
		opacity: Double,
		fontScale: Double,
		fullscreenFontScale: Double? = nil,
		scrollLifetime: TimeInterval,
		displayArea: Double,
		showsScroll: Bool,
		showsTop: Bool,
		showsBottom: Bool,
		avoidsOverlap: Bool = defaultAvoidOverlap,
		blockedKeywords: [String] = [],
		blockedSenderHashes: [String] = [],
		mergesDuplicates: Bool = defaultMergeDuplicates,
		whitelistKeywords: [String] = [],
		whitelistSenders: [String] = []
	) {
		self.opacity = opacity
		self.fontScale = fontScale
		self.fullscreenFontScale = fullscreenFontScale ?? fontScale
		self.scrollLifetime = scrollLifetime
		self.displayArea = displayArea
		self.showsScroll = showsScroll
		self.showsTop = showsTop
		self.showsBottom = showsBottom
		self.avoidsOverlap = avoidsOverlap
		self.blockedKeywords = blockedKeywords
		self.blockedSenderHashes = blockedSenderHashes
		self.mergesDuplicates = mergesDuplicates
		self.whitelistKeywords = whitelistKeywords
		self.whitelistSenders = whitelistSenders
		self.foldedBlockedKeywords = Self.foldKeywords(blockedKeywords)
		self.normalizedBlockedSenderHashes = Self.normalizeSenderHashes(blockedSenderHashes)
		self.foldedWhitelistKeywords = Self.foldKeywords(whitelistKeywords)
		self.normalizedWhitelistSenders = Self.normalizeSenderHashes(whitelistSenders)
	}

	static let `default` = DanmakuRenderPreferences(
		opacity: defaultOpacity,
		fontScale: defaultFontScale,
		scrollLifetime: defaultScrollLifetime,
		displayArea: defaultDisplayArea,
		showsScroll: true,
		showsTop: true,
		showsBottom: true,
		avoidsOverlap: defaultAvoidOverlap
	)

	static func load(_ defaults: UserDefaults = .standard) -> DanmakuRenderPreferences {
		if defaults === UserDefaults.standard {
			return StandardCache.shared.preferences { loadUncached(defaults) }
		}
		return loadUncached(defaults)
	}

	private static func loadUncached(_ defaults: UserDefaults) -> DanmakuRenderPreferences {
		if defaults === UserDefaults.standard,
		   !defaults.bool(forKey: displayTuningMigrationV2Key) {
			defaults.set(true, forKey: displayTuningMigrationV2Key)
			if defaults.object(forKey: displayAreaKey) == nil || defaults.double(forKey: displayAreaKey) >= 0.99 {
				defaults.set(defaultDisplayArea, forKey: displayAreaKey)
			}
			if defaults.object(forKey: opacityKey) == nil || defaults.double(forKey: opacityKey) >= 0.99 {
				defaults.set(defaultOpacity, forKey: opacityKey)
			}
			if defaults.object(forKey: scrollLifetimeKey) == nil || defaults.double(forKey: scrollLifetimeKey) == 8.0 {
				defaults.set(defaultScrollLifetime, forKey: scrollLifetimeKey)
			}
			if defaults.object(forKey: avoidOverlapKey) == nil {
				defaults.set(defaultAvoidOverlap, forKey: avoidOverlapKey)
			}
		}
		let inlineScale = double(defaults, fontScaleKey, defaultFontScale, fontScaleRange)
		return DanmakuRenderPreferences(
			opacity: double(defaults, opacityKey, defaultOpacity, opacityRange),
			fontScale: inlineScale,
			fullscreenFontScale: double(defaults, fullscreenFontScaleKey, inlineScale, fontScaleRange),
			scrollLifetime: double(
				defaults,
				scrollLifetimeKey,
				defaultScrollLifetime,
				scrollLifetimeRange
			),
			displayArea: double(defaults, displayAreaKey, defaultDisplayArea, displayAreaRange),
			showsScroll: bool(defaults, showScrollKey, true),
			showsTop: bool(defaults, showTopKey, true),
			showsBottom: bool(defaults, showBottomKey, true),
			avoidsOverlap: bool(defaults, avoidOverlapKey, defaultAvoidOverlap),
			blockedKeywords: keywords(defaults),
			blockedSenderHashes: senderHashes(defaults),
			mergesDuplicates: bool(defaults, mergeDuplicatesKey, defaultMergeDuplicates),
			whitelistKeywords: stringList(defaults, whitelistKeywordsKey),
			whitelistSenders: stringList(defaults, whitelistSendersKey)
		)
	}

	static func bulletPointSize(
		wireFontSize: Int,
		pictureHeight: Double,
		fontScale: Double
	) -> Double {
		let height = pictureHeight.isFinite && pictureHeight > 0
			? pictureHeight
			: fontPictureReference
		let scale = fontScale.isFinite && fontScale > 0 ? fontScale : defaultFontScale
		let effective = (height * fontHeightAnchor).squareRoot()
		let raw = Double(wireFontSize) * (effective / fontPictureReference) * scale
		guard raw.isFinite else { return bulletPointSizeRange.lowerBound }
		return min(bulletPointSizeRange.upperBound, max(bulletPointSizeRange.lowerBound, raw))
	}

	static func bulletPointSize(
		wireFontSize: Int,
		presentation: DanmakuPresentation,
		fontScale: Double
	) -> Double {
		let scale = fontScale.isFinite && fontScale > 0 ? fontScale : defaultFontScale
		let wireRatio = Double(wireFontSize) / Double(referenceWireFontSize)
		let raw = wireRatio * referencePointSize(for: presentation) * scale
		guard raw.isFinite else { return bulletPointSizeRange.lowerBound }
		return min(bulletPointSizeRange.upperBound, max(bulletPointSizeRange.lowerBound, raw))
	}

	func laneHeight(presentation: DanmakuPresentation) -> Double {
		let chosen = fontScale(for: presentation)
		let scale = chosen.isFinite && chosen > 0 ? chosen : Self.defaultFontScale
		let unscaled = Self.bulletPointSize(
			wireFontSize: Self.referenceWireFontSize,
			presentation: presentation,
			fontScale: Self.defaultFontScale
		)
		return unscaled * Self.laneHeightFactor * scale
	}

	func laneCount(forHeight height: Double, presentation: DanmakuPresentation) -> Int {
		guard height.isFinite, height > 0 else { return 1 }
		let stride = laneHeight(presentation: presentation)
		guard stride.isFinite, stride > 0 else { return 1 }
		let inset = Self.verticalInset(for: presentation)
		let usableHeight = max(stride, height - inset * 2)
		let fraction = regionFraction
		let span = usableHeight * fraction
		guard span.isFinite else { return 1 }
		let fitted = span / stride
		guard fitted.isFinite else { return 1 }
		let whole = fitted.rounded(.towardZero)
		guard let raw = Int(exactly: whole) else { return 1 }
		if presentation == .inline {
			let inlineCap = max(1, Int((6.0 * Self.effectiveDisplayArea(displayArea)).rounded()))
			return max(1, min(raw, inlineCap))
		}
		return max(1, raw)
	}

	func trackMetrics(
		width: Double,
		height: Double,
		presentation: DanmakuPresentation
	) -> DanmakuTrackLayout.Metrics {
		let safeHeight = height.isFinite ? max(0, height) : 0
		let lanes = laneCount(forHeight: safeHeight, presentation: presentation)
		let stride = laneHeight(presentation: presentation)
		let inset = safeHeight > stride + 12 ? Self.verticalInset(for: presentation) : 0
		let maxRegion = max(0, safeHeight - inset)
		let fitted = max(inset + max(0, safeHeight - inset * 2) * regionFraction, inset + Double(lanes) * stride)
		return DanmakuTrackLayout.Metrics(
			width: width.isFinite ? width : 1,
			laneCount: lanes,
			scrollLifetime: scrollLifetime,
			laneStride: stride,
			regionHeight: safeHeight > 0 ? min(maxRegion, fitted) : 0,
			topInset: inset
		)
	}

	func layoutChanged(from previous: DanmakuRenderPreferences) -> Bool {
		fontScale != previous.fontScale
			|| fullscreenFontScale != previous.fullscreenFontScale
			|| displayArea != previous.displayArea
			|| scrollLifetime != previous.scrollLifetime
			|| showsScroll != previous.showsScroll
			|| showsTop != previous.showsTop
			|| showsBottom != previous.showsBottom
			|| avoidsOverlap != previous.avoidsOverlap
			|| blockedKeywords != previous.blockedKeywords
			|| blockedSenderHashes != previous.blockedSenderHashes
			|| mergesDuplicates != previous.mergesDuplicates
			|| whitelistKeywords != previous.whitelistKeywords
			|| whitelistSenders != previous.whitelistSenders
	}

	func fontScale(for presentation: DanmakuPresentation) -> Double {
		switch presentation {
		case .inline: fontScale
		case .fullscreen: fullscreenFontScale
		}
	}

	var regionFraction: Double {
		let area = Self.effectiveDisplayArea(displayArea)
		let cap = avoidsOverlap ? (1 - Self.overlapClearFraction) : 1
		return area * cap
	}

	func blocks(_ text: String) -> Bool {
		guard !foldedBlockedKeywords.isEmpty else { return false }
		if isWhitelisted(text: text) { return false }
		let haystack = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
		for folded in foldedBlockedKeywords {
			if haystack.contains(folded) { return true }
		}
		return false
	}

	/// True when the text matches a whitelist keyword or the sender
	/// (hash for VOD, UID string for live) is whitelisted.
	func isWhitelisted(text: String? = nil, sender: String? = nil) -> Bool {
		if let sender {
			let trimmed = sender.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			if !trimmed.isEmpty, normalizedWhitelistSenders.contains(trimmed) { return true }
		}
		guard let text, !foldedWhitelistKeywords.isEmpty else { return false }
		let haystack = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
		return foldedWhitelistKeywords.contains { haystack.contains($0) }
	}

	/// The single filter predicate shared by VOD rendering, the danmaku
	/// list and live chat: whitelisted text/senders are exempt, otherwise
	/// blocked keywords and blocked senders hide the message.
	func shouldHide(text: String, senderHash: String? = nil, senderUID: Int? = nil) -> Bool {
		if isWhitelisted(text: text, sender: senderHash) { return false }
		if let senderUID, isWhitelisted(sender: String(senderUID)) { return false }
		if let senderHash, !senderHash.isEmpty, blocksSender(senderHash) { return true }
		return blocks(text)
	}

	private static func foldKeywords(_ keywords: [String]) -> [String] {
		guard !keywords.isEmpty else { return [] }
		var folded: [String] = []
		folded.reserveCapacity(keywords.count)
		for keyword in keywords {
			let needle = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !needle.isEmpty else { continue }
			folded.append(needle.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
		}
		return folded
	}

	func blocksSender(_ midHash: String) -> Bool {
		guard !normalizedBlockedSenderHashes.isEmpty else { return false }
		let trimmed = midHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !trimmed.isEmpty else { return false }
		return normalizedBlockedSenderHashes.contains(trimmed)
	}

	private static func normalizeSenderHashes(_ hashes: [String]) -> Set<String> {
		guard !hashes.isEmpty else { return [] }
		var normalized: Set<String> = []
		normalized.reserveCapacity(hashes.count)
		for hash in hashes {
			let trimmed = hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			guard !trimmed.isEmpty else { continue }
			normalized.insert(trimmed)
		}
		return normalized
	}

	func admits(_ kind: DanmakuRenderKind) -> Bool {
		switch kind {
		case .scroll, .reverse:
			return showsScroll
		case .top:
			return showsTop
		case .bottom:
			return showsBottom
		case .advanced:
			return true
		case .unsupported:
			return false
		}
	}

	func admitsElement(_ item: DanmakuElem) -> Bool {
		let kind = item.renderKind
		guard kind != .unsupported else { return false }
		if item.isSelfSent { return true }
		guard admits(kind) else { return false }
		// Advanced danmaku text is checked again after script parsing in
		// the render controller; sender blocking still applies here.
		if kind == .advanced {
			return isWhitelisted(sender: item.midHash) || !blocksSender(item.midHash)
		}
		return !shouldHide(text: item.content, senderHash: item.midHash)
	}

	@discardableResult
	static func addBlockedSenderHash(
		_ midHash: String,
		in defaults: UserDefaults = .standard
	) -> Bool {
		let trimmed = midHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !trimmed.isEmpty else { return false }
		var existing = senderHashes(defaults)
		guard !existing.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
			return false
		}
		existing.append(trimmed)
		defaults.set(existing, forKey: blockSenderHashesKey)
		notifyStandardMutation(in: defaults)
		return true
	}

	@discardableResult
	static func removeBlockedSenderHash(
		_ midHash: String,
		in defaults: UserDefaults = .standard
	) -> Bool {
		let trimmed = midHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !trimmed.isEmpty else { return false }
		var existing = senderHashes(defaults)
		let originalCount = existing.count
		existing.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
		guard existing.count != originalCount else { return false }
		defaults.set(existing, forKey: blockSenderHashesKey)
		notifyStandardMutation(in: defaults)
		return true
	}

	static func clearBlockedSenderHashes(in defaults: UserDefaults = .standard) {
		defaults.set([String](), forKey: blockSenderHashesKey)
		notifyStandardMutation(in: defaults)
	}

	@discardableResult
	static func addBlockedKeyword(
		_ keyword: String,
		in defaults: UserDefaults = .standard
	) -> Bool {
		let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return false }
		var existing = keywords(defaults)
		guard !existing.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
			return false
		}
		existing.append(trimmed)
		defaults.set(existing, forKey: blockKeywordsKey)
		notifyStandardMutation(in: defaults)
		return true
	}

	@discardableResult
	static func addWhitelistKeyword(_ keyword: String, in defaults: UserDefaults = .standard) -> Bool {
		addToList(keyword, key: whitelistKeywordsKey, in: defaults)
	}

	@discardableResult
	static func removeWhitelistKeyword(_ keyword: String, in defaults: UserDefaults = .standard) -> Bool {
		removeFromList(keyword, key: whitelistKeywordsKey, in: defaults)
	}

	@discardableResult
	static func addWhitelistSender(_ sender: String, in defaults: UserDefaults = .standard) -> Bool {
		addToList(sender.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
				  key: whitelistSendersKey, in: defaults)
	}

	@discardableResult
	static func removeWhitelistSender(_ sender: String, in defaults: UserDefaults = .standard) -> Bool {
		removeFromList(sender, key: whitelistSendersKey, in: defaults)
	}

	private static func addToList(_ value: String, key: String, in defaults: UserDefaults) -> Bool {
		let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return false }
		var existing = stringList(defaults, key)
		guard !existing.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
			return false
		}
		existing.append(trimmed)
		defaults.set(existing, forKey: key)
		notifyStandardMutation(in: defaults)
		return true
	}

	private static func removeFromList(_ value: String, key: String, in defaults: UserDefaults) -> Bool {
		var existing = stringList(defaults, key)
		let originalCount = existing.count
		existing.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
		guard existing.count != originalCount else { return false }
		defaults.set(existing, forKey: key)
		notifyStandardMutation(in: defaults)
		return true
	}

	private static func notifyStandardMutation(in defaults: UserDefaults) {
		guard defaults === UserDefaults.standard else { return }
		StandardCache.shared.invalidate()
		NotificationCenter.default.post(name: .danmakuPreferencesCommit, object: nil)
	}

	private static func keywords(_ defaults: UserDefaults) -> [String] {
		stringList(defaults, blockKeywordsKey)
	}

	private static func stringList(_ defaults: UserDefaults, _ key: String) -> [String] {
		let raw = defaults.stringArray(forKey: key) ?? []
		return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
	}

	private static func senderHashes(_ defaults: UserDefaults) -> [String] {
		let raw = defaults.stringArray(forKey: blockSenderHashesKey) ?? []
		return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
	}

	private static func double(
		_ defaults: UserDefaults,
		_ key: String,
		_ fallback: Double,
		_ range: ClosedRange<Double>
	) -> Double {
		guard defaults.object(forKey: key) != nil else { return fallback }
		let value = defaults.double(forKey: key)
		guard value.isFinite else { return fallback }
		return min(range.upperBound, max(range.lowerBound, value))
	}

	static func smartMaskEnabled(_ defaults: UserDefaults = .standard) -> Bool {
		if defaults === UserDefaults.standard {
			return StandardCache.shared.smartMask {
				bool(defaults, smartMaskKey, defaultSmartMask)
			}
		}
		return bool(defaults, smartMaskKey, defaultSmartMask)
	}

	private static func bool(_ defaults: UserDefaults, _ key: String, _ fallback: Bool) -> Bool {
		guard defaults.object(forKey: key) != nil else { return fallback }
		return defaults.bool(forKey: key)
	}
}
