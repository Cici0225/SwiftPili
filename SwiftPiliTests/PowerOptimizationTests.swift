import CoreVideo
import Foundation
import QuartzCore
import Testing
@testable import SwiftPili

@MainActor
@Suite("Power optimizations")
struct PowerOptimizationTests {
	private func nv12Buffer() throws -> CVPixelBuffer {
		var buffer: CVPixelBuffer?
		let status = CVPixelBufferCreate(kCFAllocatorDefault, 16, 16,
										 kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &buffer)
		return try #require(status == kCVReturnSuccess ? buffer : nil)
	}

	@Test func gpuEnhancementYieldsToLowPowerModeUnlessInterpolationIsForced() throws {
		let pixels = try nv12Buffer()
		var config = VideoEnhancementConfiguration()
		config.superResolutionMode = .metalFXSpatial
		config.superResolutionTargetResolution = .p1440
		#expect(VideoEnhancementGuardrails.commonBypassReason(
			configuration: config, pixelBuffer: pixels, thermalState: .nominal, memoryPressure: false, lowPowerMode: false
		) == nil)
		#expect(VideoEnhancementGuardrails.commonBypassReason(
			configuration: config, pixelBuffer: pixels, thermalState: .nominal, memoryPressure: false, lowPowerMode: true
		) == "Low Power Mode")
		#expect(VideoEnhancementGuardrails.commonBypassReason(
			configuration: config, pixelBuffer: pixels, thermalState: .serious, memoryPressure: false, lowPowerMode: true
		) == "Thermal throttling")

		let forced = VideoEnhancementConfiguration(frameInterpolationEnabled: true, forceFrameInterpolation: true)
		#expect(VideoEnhancementGuardrails.commonBypassReason(
			configuration: forced, pixelBuffer: pixels, thermalState: .nominal, memoryPressure: false, lowPowerMode: true
		) == nil)
		#expect(!VideoEnhancementGuardrails.isLowPowerBlocked(true, forceFrameInterpolation: true))
	}

	@Test func watchTimeBatchesTickAccrualOutsideObservedState() {
		let suite = "PowerOptimizationTests.\(UUID().uuidString)"
		let store = WatchTimeStore(defaults: UserDefaults(suiteName: suite)!, fileURL: nil)
		let creator = PlaybackMemoryStore.Subject.uploader(mid: 1, name: "Creator")
		let start = CACurrentMediaTime()
		#expect(!store.accrue(0.25, kind: .video, subject: creator, now: start))
		#expect(!store.accrue(0.25, kind: .video, subject: creator, now: start + 1))
		#expect(store.days.isEmpty)
		#expect(store.accrue(0.5, kind: .live, subject: nil, now: start + WatchTimeStore.flushInterval + 1))
		let today = store.today()
		#expect(today.seconds == 1)
		#expect(today.kinds["video"] == 0.5 && today.kinds["live"] == 0.5)
		#expect(today.subjects["up:1"]?.seconds == 0.5)
		store.accrue(2, kind: .video, subject: creator)
		store.flush()
		#expect(store.today().seconds == 3)
	}

	@Test func replayBufferSuspensionFreesFootageAndStaysAlignedForFLV() throws {
		let hls = LiveReplayBuffer(window: 10, enabled: true)
		hls.begin(.fragmentedMP4, header: Data("INIT".utf8))
		hls.appendSegment(Data("A".utf8), duration: 1)
		hls.setSuspended(true)
		#expect(hls.snapshot() == nil)
		hls.appendSegment(Data("B".utf8), duration: 1)
		#expect(hls.availableSeconds == 0)
		hls.setSuspended(false)
		hls.appendSegment(Data("C".utf8), duration: 1)
		#expect(String(decoding: try #require(hls.snapshot()).data, as: UTF8.self) == "INITC")
		hls.dropFootage()
		#expect(hls.snapshot() == nil)

		let flv = LiveReplayBuffer(window: 10, enabled: true)
		flv.begin(.flv)
		func tag(_ type: UInt8, _ ms: Int, _ payload: [UInt8]) -> Data {
			let size = payload.count
			var bytes: [UInt8] = [type, UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF),
								  UInt8(ms >> 16 & 0xFF), UInt8(ms >> 8 & 0xFF), UInt8(ms & 0xFF), 0, 0, 0, 0]
			bytes += payload
			let previous = 11 + size
			bytes += [0, 0, UInt8(previous >> 8 & 0xFF), UInt8(previous & 0xFF)]
			return Data(bytes)
		}
		let header = Data([0x46, 0x4C, 0x56, 1, 5, 0, 0, 0, 9, 0, 0, 0, 0])
		flv.appendFLV(header + tag(9, 0, [0x17, 0, 1]))
		flv.setSuspended(true)
		// A tag split across the suspension boundary must not desynchronize the parser.
		let split = tag(9, 1000, [0x17, 1, 7])
		flv.appendFLV(split.prefix(6))
		flv.setSuspended(false)
		flv.appendFLV(split.dropFirst(6) + tag(9, 2000, [0x17, 1, 9]))
		let clip = try #require(flv.snapshot())
		#expect(clip.data.suffix(5).first == 9)
		#expect(clip.data.prefix(13) == header)
	}

	@Test func artworkAndAvatarAnalysisRequestCDNThumbnails() {
		let cover = "http://i1.hdslb.com/bfs/archive/abc.jpg"
		#expect(cover.biliResized(toPixel: NowPlayingCenter.artworkPixelBox)
			== "https://i1.hdslb.com/bfs/archive/abc.jpg@1024w_1024h.webp")
		#expect("https://example.com/a.jpg".biliResized(toPixel: NowPlayingCenter.artworkPixelBox)
			== "https://example.com/a.jpg")
	}
}
