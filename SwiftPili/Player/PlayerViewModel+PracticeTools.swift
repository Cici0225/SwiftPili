import Foundation
import QuartzCore

extension PlayerViewModel {
	/// Seeks back to A once playback crosses B. A one-shot timer covers the final stretch so the
	/// 0.25 s display cadence never overshoots the loop end by a visible amount.
	func enforceABLoop(at time: TimeInterval) {
		guard mode.isSeekable, reversePlayback == nil, pendingSeekTarget == nil,
			  let loop = practice.loop, let end = loop.end else { return }
		if time >= end - 0.03, time < end + 1.5 {
			restartABLoop(from: loop)
			return
		}
		let rate = max(0.25, Double(playbackRate))
		let remaining = (end - time) / rate
		guard isPlaying, remaining > 0, remaining < 0.6, practice.loopTask == nil else { return }
		let revision = practice.loopRevision
		let generation = loadGeneration
		practice.loopTask = Task { @MainActor [weak self] in
			try? await Task.sleep(for: .seconds(remaining))
			guard !Task.isCancelled, let self else { return }
			self.practice.loopTask = nil
			guard self.practice.loopRevision == revision, self.loadGeneration == generation,
				  self.isPlaying, self.pendingSeekTarget == nil, let current = self.practice.loop else { return }
			self.restartABLoop(from: current)
		}
	}

	private func restartABLoop(from loop: PlayerABLoop) {
		practice.loopTask?.cancel()
		practice.loopTask = nil
		seek(to: loop.start)
	}

	func advanceABLoop() {
		guard mode.isSeekable else { return }
		let step = practice.nextLoopStep
		guard practice.advanceLoop(at: displayTime, duration: duration) else {
			showNotice(String(localized: "Loop must be at least 0.5 seconds"))
			return
		}
		switch step {
		case .setStart:
			showNotice(String(localized: "Loop start set, choose the end point"))
		case .setEnd:
			if let loop = practice.loop {
				showNotice(String(localized: "Looping \(FormatUtils.duration(Int(loop.start))) to \(FormatUtils.duration(Int(loop.end ?? 0)))"))
				if displayTime < loop.start || displayTime >= loop.end ?? 0 { seek(to: loop.start) }
			}
		case .clear:
			showNotice(String(localized: "A-B loop cleared"))
		}
	}

	func captureScreenshot() {
		let mirrored = practice.isMirrored
		let backend = backend
		Task { @MainActor [weak self] in
			guard let image = await backend.captureStillFrame(mirrored: mirrored) else {
				self?.showNotice(String(localized: "Screenshot unavailable"))
				return
			}
			do {
				try await PlayerStillFrameCapture.saveToPhotoLibrary(image)
				self?.showNotice(String(localized: "Screenshot saved to Photos"))
			} catch {
				PlayerLog.log("[Player] screenshot save failed: \(error)")
				self?.showNotice(String(localized: "Failed to save screenshot"))
			}
		}
	}

	/// Remuxes the rolling live buffer to MP4 (no re-encode) and saves it to Photos.
	func saveLiveReplay() {
		guard mode == .live, let clip = LiveReplayBuffer.shared.snapshot() else {
			showNotice(String(localized: "Nothing buffered yet"))
			return
		}
		showNotice(String(localized: "Saving the last \(Int(clip.duration.rounded())) seconds…"))
		Task { @MainActor [weak self] in
			do {
				try await Self.exportLiveReplay(clip)
				self?.showNotice(String(localized: "Live replay saved to Photos"))
			} catch {
				PlayerLog.log("[LiveReplay] save failed: \(error)")
				self?.showNotice(String(localized: "Failed to save live replay"))
			}
		}
	}

	nonisolated static func exportLiveReplay(_ clip: LiveReplayBuffer.Clip) async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("live-replay-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let input = folder.appendingPathComponent("source.\(clip.container.fileExtension)")
		let output = folder.appendingPathComponent("SwiftPili Live Replay.mp4")
		try clip.data.write(to: input)
		let request = ExportNativeRequest(
			source: DownloadExportSource(downloadID: "live-replay", title: "Live Replay", videoURL: input, audioURL: input),
			options: ExportOptions(filename: "SwiftPili Live Replay", mode: .original, codec: .hevc,
								   resolution: .source, color: .sourceHDR, includeAudio: true),
			output: output
		)
		_ = try await NativeMediaExportBackend().execute(request: request, cancellation: ExportCancellation()) { _ in }
		try await DownloadExportCoordinator.defaultSaveVideoToPhotoLibrary(output)
	}
}
