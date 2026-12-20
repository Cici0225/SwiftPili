import CoreVideo
import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct SurfaceHandoffStillTests {
	private func pixelBuffer() -> CVPixelBuffer {
		var buffer: CVPixelBuffer?
		CVPixelBufferCreate(nil, 4, 4, kCVPixelFormatType_32BGRA, nil, &buffer)
		return buffer!
	}

	private func image() -> UIImage {
		UIGraphicsImageRenderer(size: CGSize(width: 16, height: 9)).image { context in
			UIColor.orange.setFill()
			context.fill(CGRect(x: 0, y: 0, width: 16, height: 9))
		}
	}

	private func visibleStill(in view: UIView) -> UIImageView? {
		view.subviews.compactMap { $0 as? UIImageView }.first { $0.image != nil && $0.alpha > 0.5 }
	}

	private let fullscreen = PlayerSurfaceLease(ownerLease: .init(owner: "vod", generation: 1), token: 2, role: .fullscreen)
	private let inline = PlayerSurfaceLease(ownerLease: .init(owner: "vod", generation: 1), token: 3, role: .inline)

	@Test func captureDuringPlaybackUsesTheFrameOnScreenNotTheNewestQueued() {
		var history = PresentedFrameHistory()
		let shown = pixelBuffer(), previous = pixelBuffer(), ahead = pixelBuffer()
		history.append(previous, pts: 1.0, now: 0.98)
		history.append(shown, pts: 1.033, now: 0.99)
		history.append(ahead, pts: 1.066, now: 1.0)
		#expect(history.displayed(at: 1.04) === shown)
		#expect(history.count == 2)
		#expect(history.latest === ahead)
	}

	@Test func seeksAndPausedPreviewsRestartTheHistory() {
		var history = PresentedFrameHistory()
		let before = pixelBuffer(), after = pixelBuffer(), preview = pixelBuffer()
		history.append(before, pts: 10, now: 10)
		history.append(after, pts: 2, now: 10)
		#expect(history.count == 1 && history.displayed(at: 2) === after)
		history.showImmediately(preview)
		#expect(history.displayed(at: 100) === preview)
	}

	@Test func stillCoversTheNewSurfaceUntilItProvesFreshFrames() {
		let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
		let container = PlayerContainerView(frame: window.bounds)
		window.addSubview(container)
		let still = PlayerSurfaceStill()
		still.prepare(image(), for: fullscreen)
		still.mount(on: container, lease: fullscreen, renderGeneration: 7, contentMode: .scaleAspectFit, timeout: .seconds(5))
		#expect(visibleStill(in: container)?.frame == container.bounds)
		still.consumeProof(renderGeneration: 6)
		#expect(visibleStill(in: container) != nil, "A proof for the previous surface must not reveal the blank layer")
		still.consumeProof(renderGeneration: 7)
		#expect(visibleStill(in: container) == nil)
	}

	@Test func stillOnlyAppearsOnTheSurfaceItWasCapturedFor() {
		let container = PlayerContainerView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
		let still = PlayerSurfaceStill()
		still.prepare(image(), for: inline)
		still.mount(on: container, lease: fullscreen, renderGeneration: 1, contentMode: .scaleAspectFit, timeout: .seconds(5))
		#expect(visibleStill(in: container) == nil && !still.isMounted)
		still.reset()
		still.mount(on: container, lease: inline, renderGeneration: 1, contentMode: .scaleAspectFit, timeout: .seconds(5))
		#expect(visibleStill(in: container) == nil, "A seek must discard the captured frame")
	}

	@Test func departingContainerKeepsItsFrameUntilItHostsVideoAgain() {
		let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
		let container = PlayerContainerView(frame: window.bounds)
		window.addSubview(container)
		container.installSurfaceStill(image(), contentMode: .scaleAspectFit)
		container.attach(hostedVC: nil, generation: -1)
		#expect(visibleStill(in: container) != nil)
		container.attach(hostedVC: UIViewController(), generation: 2)
		#expect(visibleStill(in: container) == nil)
	}

	@Test func unprovenStillExpires() async throws {
		let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
		let container = PlayerContainerView(frame: window.bounds)
		window.addSubview(container)
		let still = PlayerSurfaceStill()
		still.prepare(image(), for: inline)
		still.mount(on: container, lease: inline, renderGeneration: 1, contentMode: .scaleAspectFill, timeout: .milliseconds(20))
		#expect(visibleStill(in: container)?.contentMode == .scaleAspectFill)
		try await Task.sleep(for: .milliseconds(150))
		#expect(visibleStill(in: container) == nil && !still.isMounted)
	}
}
