import Foundation

struct DanmakuTimeIndex: Sendable, Equatable {
	private(set) var elements: [DanmakuElem]
	/// Pakku-merged view precomputed per segment at index build time.
	private(set) var mergedElements: [DanmakuElem]

	var isEmpty: Bool { elements.isEmpty }
	var count: Int { elements.count }

	init(_ unsorted: [DanmakuElem]) {
		var sorted = unsorted
		sorted.sort { $0.progress < $1.progress }
		elements = sorted
		mergedElements = DanmakuDuplicateMerger.merge(sorted)
	}

	func elements(from: TimeInterval, to: TimeInterval, merged: Bool = false) -> ArraySlice<DanmakuElem> {
		let source = merged ? mergedElements : elements
		guard from < to, !source.isEmpty else { return [] }
		let lower = lowerBound(for: from, in: 0 ..< source.count, source: source)
		guard lower < source.count else { return [] }
		let upper = upperBoundGalloping(for: to, from: lower, source: source)
		guard lower < upper else { return [] }
		return source[lower ..< upper]
	}

	private func upperBoundGalloping(
		for time: TimeInterval, from start: Int, source: [DanmakuElem]
	) -> Int {
		let count = source.count
		if source[start].progress >= time { return start }
		var step = 1
		var probe = start + 1
		while probe < count, source[probe].progress < time {
			step <<= 1
			probe = start + step
		}
		return lowerBound(for: time, in: (start + (step >> 1)) ..< min(probe, count), source: source)
	}

	private func lowerBound(
		for time: TimeInterval, in range: Range<Int>, source: [DanmakuElem]
	) -> Int {
		var low = range.lowerBound
		var high = range.upperBound
		while low < high {
			let mid = low + (high - low) / 2
			if source[mid].progress < time {
				low = mid + 1
			} else {
				high = mid
			}
		}
		return low
	}
}

/// Pakku-style duplicate merging: within one segment, elements whose
/// normalized text matches inside a time window collapse into the earliest
/// element carrying `mergedCount` (rendered as "text ×N").
enum DanmakuDuplicateMerger {
	static let windowSeconds: TimeInterval = 10

	static func normalizedText(_ text: String) -> String {
		let folded = text.folding(
			options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
		var result = ""
		result.reserveCapacity(folded.count)
		var last: Character?
		var run = 0
		for character in folded {
			if character.isWhitespace || character.isPunctuation || character.isSymbol {
				continue
			}
			if character == last {
				run += 1
				// Collapse long repeats (哈哈哈哈 -> 哈哈) but keep pairs.
				if run > 2 { continue }
			} else {
				last = character
				run = 1
			}
			result.append(character)
		}
		return result
	}

	static func merge(_ sorted: [DanmakuElem]) -> [DanmakuElem] {
		guard sorted.count > 1 else { return sorted }
		var output: [DanmakuElem] = []
		output.reserveCapacity(sorted.count)
		// normalized text + kind -> index in output of the current anchor
		var anchors: [String: Int] = [:]
		for item in sorted {
			let kind = item.renderKind
			guard !item.isSelfSent, kind != .advanced, kind != .unsupported else {
				output.append(item)
				continue
			}
			let normalized = normalizedText(item.content)
			guard !normalized.isEmpty else {
				output.append(item)
				continue
			}
			let key = "\(kind)|\(normalized)"
			if let anchorIndex = anchors[key],
			   item.progress - output[anchorIndex].progress <= windowSeconds {
				output[anchorIndex].mergedCount += 1
				continue
			}
			anchors[key] = output.count
			output.append(item)
		}
		return output
	}
}
