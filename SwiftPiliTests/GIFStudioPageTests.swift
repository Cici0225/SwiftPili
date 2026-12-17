import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct GIFStudioPageTests {
    @Test func shiftingWindowKeepsBothTrimHandlesVisible() {
        let model = session()
        model.effectiveDuration = 90
        model.windowStart = 0
        model.timeRange = GIFTimeRange(start: 8, end: 12)
        model.shiftTimelineWindow(by: 10)
        #expect(model.timeRange == GIFTimeRange(start: 10, end: 14))
        #expect(model.activePreviewTime == 10)

        model.timeRange = GIFTimeRange(start: 28, end: 32)
        model.shiftTimelineWindow(by: -10)
        #expect(model.timeRange == GIFTimeRange(start: 26, end: 30))
        #expect(model.activePreviewTime == 26)
    }

    private func session() -> VideoGIFCreatorSession {
        let preview = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 27)).image { _ in }
        return VideoGIFCreatorSession(source: .offline(fileURL: URL(fileURLWithPath: "/tmp/studio.mp4"), title: "Clip"),
                                      initialTime: 5, totalDuration: 60, initialPreviewImage: preview)
    }

    @Test func cropTargetsAndTranslationsUseTheFittedMediaBounds() {
        let size = CGSize(width: 240, height: 400)
        let full = GIFCropGeometry(crop: .full, size: size)
        #expect(full.target(at: CGPoint(x: 120, y: 200)) == nil)
        for handle in CropHandle.allCases {
            #expect(full.target(at: full.point(handle)) == .resize(handle))
        }
        let inset = full.update(.resize(.topLeft), translation: CGPoint(x: 60, y: 100))
        let geometry = GIFCropGeometry(crop: inset, size: size)
        #expect(geometry.rect == CGRect(x: 60, y: 100, width: 180, height: 300))
        #expect(geometry.target(at: CGPoint(x: 150, y: 250)) == .move)
        #expect(geometry.target(at: .zero) == nil)
        let moved = geometry.update(.move, translation: CGPoint(x: -120, y: 50))
        #expect(moved == NormalizedCropRect(x: 0, y: 0.25, width: 0.75, height: 0.75))
    }

    @Test func shortClipAtWindowEdgeRetainsBothHandlesAndMovableCenter() {
        let track = GIFTrimTrack(range: .init(start: 59.5, end: 60), windowStart: 30, windowEnd: 60,
                                 duration: 60, width: 300)
        #expect(track.selection.minX == 272)
        #expect(track.selection.maxX == 300)
        #expect(track.target(at: 275) == .start)
        #expect(track.target(at: 286) == .selection)
        #expect(track.target(at: 299) == .end)
        #expect(track.target(at: 240) == nil)
        #expect(track.playhead(45) == 286)
        #expect(track.playhead(60) == 286)
        #expect(track.update(.start, translation: -20) == GIFTimeRange(start: 57.5, end: 60))
        #expect(track.update(.selection, translation: 30) == track.range)
    }

    @Test func scrubbingUsesInitialRangeAndReleasesPreviewOnInterruption() {
        let model = session()
        let timeline = GIFTimelineTrimmer(frame: CGRect(x: 0, y: 0, width: 300, height: 52))
        timeline.configure(model)
        timeline.begin(at: 85)
        #expect(model.livePreviewController.isScrubbing)
        timeline.update(translation: 10)
        timeline.update(translation: 20)
        #expect(model.timeRange == GIFTimeRange(start: 5, end: 11))
        #expect(model.activePreviewTime == 11)
        timeline.finish()
        timeline.update(translation: 50)
        #expect(!model.livePreviewController.isScrubbing)
        #expect(model.livePreviewController.activeTimeRange == model.timeRange)
        #expect(model.activePreviewTime == 5)
        #expect(model.timeRange.end == 11)
    }

    @Test func editorControlsRouteActionsAndRecoverFromFailureAndCancellation() {
        let model = session()
        let editor = GIFStudioControls()
        editor.configure(model)
        #expect(!editor.generate.isEnabled)
        #expect(!editor.back.isEnabled)
        editor.forward.sendActions(for: .primaryActionTriggered)
        #expect(model.windowStart == 15)
        editor.quality.selectedSegmentIndex = 2
        editor.quality.sendActions(for: .valueChanged)
        #expect(model.qualityPreset == .hd)
        model.streamErrorMessage = "Offline"
        editor.configure(model)
        #expect(editor.retry.isDescendant(of: editor))
        #expect(!editor.timeline.isDescendant(of: editor))
        model.streamErrorMessage = nil
        model.isGenerating = true
        model.generationProgress = 0.5
        editor.configure(model)
        #expect(editor.timeline.isDescendant(of: editor))
        #expect(editor.progress.progress == 0.5)
        #expect(editor.generate.isHidden)
        editor.quality.selectedSegmentIndex = 0
        editor.quality.sendActions(for: .valueChanged)
        #expect(model.qualityPreset == .hd)
        editor.cancel.sendActions(for: .primaryActionTriggered)
        editor.configure(model)
        #expect(!model.isGenerating)
        #expect(!editor.generate.isHidden)
        #expect(!editor.cancel.isDescendant(of: editor))
    }

    @Test func resultReusesDecodedFramesAndReEditCleansUpWithoutLosingEdits() throws {
        let model = session()
        model.qualityPreset = .compact
        model.cropRect = NormalizedCropRect(x: 0, y: 0, width: 0.5, height: 0.5)
        let page = GIFStudioController(session: model)
        defer { page.tearDown() }
        page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 760)
        page.view.layoutIfNeeded()
        #expect(!page.stage.reset.isHidden)
        #expect(page.stage.frame.width == 358)
        let url = VideoGIFCreatorEngine.makeTemporaryGIFURL()
        defer { VideoGIFCreatorEngine.cleanupTemporaryFile(at: url) }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16))
        let frames = try [UIColor.red, UIColor.blue].map { color in
            let image = renderer.image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
            }
            return try #require(image.cgImage)
        }
        try VideoGIFCreatorEngine.encodeAnimatedGIF(frames: frames, frameDelay: 0.1, destinationURL: url)
        let data = try Data(contentsOf: url)
        model.generatedResult = GeneratedGIFResult(fileURL: url, data: data, pixelSize: CGSize(width: 16, height: 16),
                                                   frameCount: 2, fileSizeBytes: data.count, duration: 0.2)
        page.render()
        let image = try #require(page.result.preview.image)
        #expect(image.images?.count == 2)
        #expect(page.stage.isHidden && !page.result.isHidden)
        #expect(page.navigationItem.rightBarButtonItem != nil)
        model.isSavingToPhotos = true
        page.render()
        #expect(!page.result.save.isEnabled)
        #expect(page.result.preview.image === image)
        page.reEdit()
        page.render()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(page.result.preview.image == nil)
        #expect(!page.stage.isHidden && page.result.isHidden)
        #expect(page.navigationItem.rightBarButtonItem == nil)
        #expect(model.qualityPreset == .compact && model.cropRect.width == 0.5)
        page.stage.reset.sendActions(for: .primaryActionTriggered)
        #expect(model.cropRect == .full)
    }

    @Test func teardownDropsPendingScrubAndCleansUpExactlyOnce() throws {
        let model = session()
        let page = GIFStudioController(session: model)
        page.loadViewIfNeeded()
        let timeline = page.controls.timeline
        timeline.frame = CGRect(x: 0, y: 0, width: 300, height: 52)
        timeline.begin(at: 70)
        #expect(model.livePreviewController.isScrubbing)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { VideoGIFCreatorEngine.cleanupTemporaryFile(at: url) }
        try Data([1]).write(to: url)
        model.generatedResult = GeneratedGIFResult(fileURL: url, data: Data([1]), pixelSize: .zero,
                                                   frameCount: 1, fileSizeBytes: 1, duration: 0.1)
        page.tearDown()
        timeline.begin(at: 70)
        page.controls.quality.selectedSegmentIndex = 2
        page.controls.quality.sendActions(for: .valueChanged)
        #expect(model.qualityPreset == .standard)
        #expect(!model.livePreviewController.isScrubbing)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(model.generatedResult == nil)
        try Data([2]).write(to: url)
        page.tearDown()
        #expect(FileManager.default.fileExists(atPath: url.path))
    }
}
