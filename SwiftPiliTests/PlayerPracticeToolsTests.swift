import CoreVideo
import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Player practice tools")
struct PlayerPracticeToolsTests {
	private func makeDefaults() -> UserDefaults {
		let suite = "PlayerPracticeToolsTests.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defaults.removePersistentDomain(forName: suite)
		return defaults
	}

	@Test func loopCyclesThroughStartEndAndClear() {
		let practice = PlayerPracticeController(defaults: makeDefaults())
		#expect(practice.nextLoopStep == .setStart)
		#expect(practice.advanceLoop(at: 30, duration: 120))
		#expect(practice.loop == PlayerABLoop(start: 30))
		#expect(practice.nextLoopStep == .setEnd)

		#expect(!practice.advanceLoop(at: 30.2, duration: 120))
		#expect(practice.loop?.isComplete == false)

		#expect(practice.advanceLoop(at: 12, duration: 120))
		#expect(practice.loop == PlayerABLoop(start: 12, end: 30))
		#expect(practice.suppressesAutoSkip(at: 20))
		#expect(!practice.suppressesAutoSkip(at: 30))
		#expect(practice.nextLoopStep == .clear)

		#expect(practice.advanceLoop(at: 50, duration: 120))
		#expect(practice.loop == nil)
	}

	@Test func loopPointsClampToMediaBounds() {
		let practice = PlayerPracticeController(defaults: makeDefaults())
		practice.advanceLoop(at: -4, duration: 60)
		practice.advanceLoop(at: 90, duration: 60)
		#expect(practice.loop == PlayerABLoop(start: 0, end: 60))
	}

	@Test func mirrorResetsPerVideoUnlessRemembered() {
		let defaults = makeDefaults()
		let practice = PlayerPracticeController(defaults: defaults)
		practice.advanceLoop(at: 1, duration: 10)
		practice.setMirrored(true)
		practice.resetForNewMedia()
		#expect(!practice.isMirrored)
		#expect(practice.loop == nil)

		defaults.set(PlayerMirrorPersistence.remember.rawValue, forKey: PlayerMirrorPersistence.defaultsKey)
		practice.setMirrored(true)
		practice.resetForNewMedia()
		#expect(practice.isMirrored)
		#expect(PlayerPracticeController(defaults: defaults).isMirrored)
	}

	@Test func menuPolicyGatesPracticeItemsBehindContextFlags() {
		var context = PlayerMoreSheetContext(mode: .vod)
		#expect(!PlayerMoreSheetPolicy.topActions(for: context).contains(.screenshot))
		#expect(!PlayerMoreSheetPolicy.playbackItems(for: context).contains(.abLoop))
		#expect(!PlayerMoreSheetPolicy.displayAudioFeatures(for: context).contains(.mirror))

		context.canCaptureFrame = true
		context.canMirror = true
		context.canLoopSegment = true
		#expect(PlayerMoreSheetPolicy.topActions(for: context).last == .screenshot)
		#expect(PlayerMoreSheetPolicy.displayAudioFeatures(for: context).prefix(2) == [.aspectMode, .mirror])
		let items = PlayerMoreSheetPolicy.playbackItems(for: context)
		#expect(items.firstIndex(of: .abLoop).map { items[$0 + 1] } == .displayAndAudio)

		context.mode = .live
		#expect(!PlayerMoreSheetPolicy.playbackItems(for: context).contains(.abLoop))
	}

	@Test func stillFrameCaptureMirrorsHorizontally() throws {
		var buffer: CVPixelBuffer?
		let attributes = [kCVPixelBufferCGImageCompatibilityKey: true] as CFDictionary
		CVPixelBufferCreate(nil, 2, 1, kCVPixelFormatType_32BGRA, attributes, &buffer)
		let pixelBuffer = try #require(buffer)
		CVPixelBufferLockBaseAddress(pixelBuffer, [])
		let base = try #require(CVPixelBufferGetBaseAddress(pixelBuffer)).assumingMemoryBound(to: UInt8.self)
		// Left pixel red, right pixel blue (BGRA).
		let pixels: [UInt8] = [0, 0, 255, 255, 255, 0, 0, 255]
		for (index, value) in pixels.enumerated() { base[index] = value }
		CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

		func leftPixelIsRed(_ image: CGImage) throws -> Bool {
			var rgba = [UInt8](repeating: 0, count: 8)
			let context = try #require(CGContext(
				data: &rgba, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 8,
				space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			))
			context.draw(image, in: CGRect(x: 0, y: 0, width: 2, height: 1))
			return rgba[0] > 200 && rgba[2] < 60
		}

		let plain = try #require(PlayerStillFrameCapture.image(from: pixelBuffer, mirrored: false))
		let flipped = try #require(PlayerStillFrameCapture.image(from: pixelBuffer, mirrored: true))
		#expect(plain.width == 2 && plain.height == 1)
		#expect(try leftPixelIsRed(plain))
		#expect(try !leftPixelIsRed(flipped))
		let reflipped = try #require(PlayerStillFrameCapture.mirrored(flipped))
		#expect(try leftPixelIsRed(reflipped))
	}

	@Test func playbackSettingsExposeMirrorPersistence() throws {
		let defaults = makeDefaults()
		let page = SettingsCategoryController(screen: .category(.playbackBehavior))
		let section = page.practiceSection(defaults: defaults)
		#expect(section.title == String(localized: "Practice Tools"))
		guard case .menu(let choices) = try #require(section.rows.first).control else {
			Issue.record("Expected mirror persistence menu")
			return
		}
		#expect(choices.map(\.selected) == [true, false])
		choices.last?.select()
		#expect(PlayerMirrorPersistence.load(from: defaults) == .remember)
		#expect(page.playbackSections().contains { $0.title == section.title })
	}
}
