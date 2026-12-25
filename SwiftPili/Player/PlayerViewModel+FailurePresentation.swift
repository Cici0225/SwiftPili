import AVFoundation
import Foundation
import UIKit

extension PlayerViewModel {

	struct TerminalFailurePayload {
		let message: String
		var unavailability: PlaybackUnavailability? = nil
		var retireStreamRecoveryReason: String? = "terminal-failure"
		var startupTraceAbortLabel: String? = nil
		var logMessage: String? = nil
	}

	/// Clears the auto-retry / auto-downgrade counters and cancels any
	/// pending step. Called when playback demonstrably works again
	/// (first rendered frame) and when different content is loaded, so
	/// a failure streak never leaks into the next video. Reloads that
	/// an auto-downgrade step itself triggers must NOT call this —
	/// see `autoDowngradeLoadPending` in performLoadVOD.
	func resetAutoRetryLadder(reason: String) {
		guard autoDowngradeStep > 0 || autoRetryAttempts > 0
			|| autoRetryTask != nil || autoDowngradeLoadPending else { return }
		PlayerLog.log(
			"[Player] auto-downgrade ladder reset (\(reason)) "
				+ "step=\(autoDowngradeStep) autoRetryAttempts=\(autoRetryAttempts)"
		)
		autoRetryTask?.cancel()
		autoRetryTask = nil
		autoRetryAttempts = 0
		autoDowngradeStep = 0
		autoDowngradeLoadPending = false
		autoDowngradeTerminalPayload = nil
	}

	/// One rung of the online-VOD auto-downgrade ladder.
	private enum AutoDowngradeAction {
		case retry
		case switchCDN
		case lowerQuality(Int)

		var label: String {
			switch self {
			case .retry: "plain retry"
			case .switchCDN: "switch CDN"
			case .lowerQuality(let quality): "lower quality to \(quality)"
			}
		}
	}

	/// Schedules the next ladder step for a retryable online-VOD
	/// failure: step 1 plain retry, step 2 CDN switch, steps 3...5
	/// drop one quality rung each (max 3 drops, stopping at the
	/// lowest available quality). Returns false when the ladder is
	/// exhausted and the caller should surface the terminal page.
	private func scheduleAutoDowngradeStep(_ payload: TerminalFailurePayload) -> Bool {
		let nextStep = autoDowngradeStep + 1
		let action: AutoDowngradeAction
		switch nextStep {
		case 1:
			action = .retry
		case 2:
			action = .switchCDN
		case 3...5:
			guard let lower = availableQualities.map(\.id)
				.filter({ $0 < currentQuality }).max() else {
				PlayerLog.log(
					"[Player] auto-downgrade ladder exhausted at step \(autoDowngradeStep) "
						+ "— already at lowest quality \(currentQuality)"
				)
				return false
			}
			action = .lowerQuality(lower)
		default:
			PlayerLog.log(
				"[Player] auto-downgrade ladder exhausted after step \(autoDowngradeStep)"
			)
			return false
		}
		autoDowngradeStep = nextStep
		autoDowngradeTerminalPayload = payload
		isBuffering = true
		PlayerLog.log(
			"[Player] auto-downgrade step \(nextStep)/5 (\(action.label)) in 3s"
		)
		// Pin the step to the content that failed: if the user moves
		// to another video (or exits) during the 3s wait, the load
		// generation / identity changes and the step must not fire
		// against the new content.
		let generation = loadGeneration
		let aid = currentAid
		let cid = currentCid
		let source = currentSource
		autoRetryTask = Task { @MainActor [weak self] in
			try? await Task.sleep(for: .seconds(3))
			guard let self, !Task.isCancelled else { return }
			self.autoRetryTask = nil
			guard self.mode.usesOnlineVODServices,
				self.loadGeneration == generation,
				self.currentAid == aid, self.currentCid == cid,
				self.currentSource == source else {
				PlayerLog.log(
					"[Player] auto-downgrade step \(nextStep) dropped — content changed"
				)
				return
			}
			PlayerLog.log(
				"[Player] auto-downgrade step \(nextStep)/5 executing (\(action.label))"
			)
			// Mark the reload this step triggers as ladder-owned so
			// performLoadVOD preserves the step counter.
			self.autoDowngradeLoadPending = true
			switch action {
			case .retry:
				self.retryPlayback()
			case .switchCDN:
				let outcome = await self.switchCDN(reason: "auto downgrade")
				if case .submitted = outcome {
					// Reload submitted; its failure (if any) re-enters
					// settleTerminalFailure for the next step.
				} else {
					// Refused/superseded: no reload is coming, so no
					// further failure event will advance the ladder.
					// Advance manually, or surface the terminal page
					// with the original failure once exhausted.
					PlayerLog.log(
						"[Player] auto-downgrade step \(nextStep) CDN switch "
							+ "not submitted — advancing ladder"
					)
					if self.mode.usesOnlineVODServices,
						self.currentAid == aid, self.currentCid == cid,
						self.currentSource == source,
						self.autoDowngradeStep == nextStep,
						let terminalPayload = self.autoDowngradeTerminalPayload,
						self.scheduleAutoDowngradeStep(terminalPayload) {
						// Next step scheduled.
					} else if let terminalPayload = self.autoDowngradeTerminalPayload,
						self.autoDowngradeStep == nextStep {
						self.settleTerminalFailure(terminalPayload)
					}
				}
			case .lowerQuality(let quality):
				await self.switchQuality(quality)
			}
			self.autoDowngradeLoadPending = false
		}
		return true
	}

	func settleTerminalFailure(_ payload: TerminalFailurePayload) {
		let retryable = payload.unavailability?.isRetryable ?? true
		if retryable, mode.usesOnlineVODServices {
			// Online VOD: automatic downgrade ladder (retry → CDN →
			// stepwise quality drops) before the terminal page.
			if autoRetryTask != nil {
				PlayerLog.log(
					"[Player] auto-downgrade step \(autoDowngradeStep) already "
						+ "pending — duplicate failure suppressed"
				)
				return
			}
			if scheduleAutoDowngradeStep(payload) {
				return
			}
		} else if retryable, mode != .offline, autoRetryAttempts < 2, autoRetryTask == nil {
			// Live (non-VOD, non-offline) keeps the original behaviour:
			// PiliPlus-style auto retry, 3s later, max 2 attempts.
			autoRetryAttempts += 1
			isBuffering = true
			PlayerLog.log("[Player] auto-retry \(autoRetryAttempts)/2 in 3s")
			autoRetryTask = Task { @MainActor [weak self] in
				try? await Task.sleep(for: .seconds(3))
				guard let self, !Task.isCancelled else { return }
				self.autoRetryTask = nil
				self.retryPlayback()
			}
			return
		}
		if let abortLabel = payload.startupTraceAbortLabel {
			StartupTrace.abort(
				abortLabel,
				token: PlayerStartupTraceScope.tokenForStream(
					mode: mode,
					retainedToken: startupTraceToken
				)
			)
		}
		if let retireReason = payload.retireStreamRecoveryReason {
			retireStreamRecovery(reason: retireReason)
		}
		retireCDNSwitch()
		if let reason = payload.unavailability {
			unavailability = reason
		}
		terminalOpenFailure = true
		playbackTerminalState = .terminalFailure
		error = payload.message
		isBuffering = false
		activeSeekToken?.settle(.failed)
		activeSeekToken = nil
		playbackTerminalSettlement.suppressingPauseProjection {
			backend.pause()
			updateIsPlaying(transportRunning: false)
		}
		pushNowPlayingPlayback()
		acknowledgeLifecycleReadiness(.terminalFailure)
		finishNonLifecycleRecoveryIfNeeded(outcome: .backendError)
		standDownLifecycleForTerminalPlayback()
		if let logMessage = payload.logMessage {
			PlayerLog.log(logMessage)
		}
	}

	func markTerminalOpenFailure(_ failure: LiveStreamSelectionError) {
		guard failure.isRetryable else {
			markUnavailable(
				.noPlayableStream,
				message: failure.localizedDescription,
				detail: "live-\(failure.classification.rawValue)"
			)
			return
		}
		settleTerminalFailure(TerminalFailurePayload(
			message: String(
				format: String(localized: "Playback error: %@"),
				failure.localizedDescription
			)
		))
	}

	func markUnavailable(
		_ reason: PlaybackUnavailability,
		message: String? = nil,
		detail: String? = nil
	) {
		settleTerminalFailure(TerminalFailurePayload(
			message: message ?? reason.message,
			unavailability: reason,
			startupTraceAbortLabel: "unavailable-\(reason.rawValue)",
			logMessage: "[Player] ⛔️ unavailable (\(reason.rawValue))"
				+ (detail.map { " — \($0)" } ?? "")
		))
	}

	func markTransientStreamUnreachable() {
		markUnavailable(.streamUnreachable, detail: "probe")
	}

	func markTerminalNoReachableStreamFailure() {
		settleTerminalFailure(TerminalFailurePayload(
			message: PlaybackUnavailability.noPlayableStream.message,
			unavailability: .noPlayableStream,
			startupTraceAbortLabel: "no-reachable-stream"
		))
	}
}
