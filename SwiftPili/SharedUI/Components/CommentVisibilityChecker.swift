import Foundation

/// Checks whether a posted comment is publicly visible. Feedback goes through `AppNoticeCenter`;
/// the anonymous probe stays behind the `commentTools` gate.
@MainActor
enum CommentVisibilityChecker {
	enum Outcome: Equatable {
		case visible
		case hidden
		case unavailable
		case failed
	}

	@discardableResult
	static func checkOwnComment(
		oid: Int, type: Int, rpid: Int, root: Int? = nil
	) async -> Outcome {
		guard let access = ExperimentalSettingsStore.shared.captureAccess(.commentTools) else {
			AppNoticeCenter.shared.show(
				String(localized: "Comment tools are unavailable. Enable them in Settings to check visibility."),
				style: .warning
			)
			return .unavailable
		}
		AppNoticeCenter.shared.show(String(localized: "Checking comment visibility…"), style: .progress)
		let outcome = await probe(oid: oid, type: type, rpid: rpid, root: root, access: access, delays: [0, 4])
		report(outcome)
		return outcome
	}

	static func verifyAfterPosting(
		oid: Int, type: Int, rpid: Int, root: Int? = nil,
		verification: ExperimentalAutoVerifyReceipt?,
		isStillRelevant: (@MainActor () -> Bool)? = nil,
		present: (@MainActor (String, ToastMessage.Style) -> Void)? = nil
	) {
		guard let verification,
			  ExperimentalSettingsStore.shared.isCurrentAutoVerification(verification),
			  isStillRelevant?() ?? true else { return }
		let show: @MainActor (String, ToastMessage.Style) -> Void = present ?? { text, style in
			AppNoticeCenter.shared.show(text, style: style)
		}
		show(String(localized: "Comment posted. Checking visibility…"), .progress)
		Task { @MainActor in
			let isCurrent: @MainActor () -> Bool = {
				ExperimentalSettingsStore.shared.isCurrentAutoVerification(verification)
					&& (isStillRelevant?() ?? true)
			}
			let outcome = await probe(
				oid: oid, type: type, rpid: rpid, root: root,
				access: verification.access, permit: verification.permit,
				delays: [3, 12, 30],
				isCurrent: isCurrent
			)
			guard isCurrent() else { return }
			report(outcome, present: show)
		}
	}

	private static func report(
		_ outcome: Outcome,
		present: @MainActor (String, ToastMessage.Style) -> Void = { AppNoticeCenter.shared.show($0, style: $1) }
	) {
		switch outcome {
		case .visible:
			present(String(localized: "Comment is publicly visible"), .success)
		case .hidden:
			present(String(localized: "Comment is hidden for others (shadow ban)"), .warning)
		case .failed:
			present(String(localized: "Visibility check failed"), .warning)
		case .unavailable:
			break
		}
	}

	private static func probe(
		oid: Int, type: Int, rpid: Int, root: Int?,
		access: ExperimentalAccessReceipt,
		permit: ExperimentalAccessPermit? = nil,
		delays: [Double],
		isCurrent: @MainActor () -> Bool = { true }
	) async -> Outcome {
		var sawUnknown = false
		for delay in delays {
			if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
			guard !Task.isCancelled, isCurrent() else { return .failed }
			let visibility = await CommentAPI.checkCommentVisibleAnonymously(
				oid: oid, rpid: rpid, root: root, type: type, access: access, operation: permit
			)
			guard isCurrent() else { return .failed }
			switch visibility {
			case .visible: return .visible
			case .hidden: break
			case .unknown: sawUnknown = true
			}
		}
		return sawUnknown ? .failed : .hidden
	}
}
