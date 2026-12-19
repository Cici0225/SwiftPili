import Foundation
import Kingfisher
import Testing
import UIKit
@testable import SwiftPili

@Suite("Shared native components")
struct SharedNativeComponentTests {
    @Test func linkRunsPreferLongestTokenAndKeepRepeatedLinksDistinct() throws {
        let short = try #require(URL(string: "https://example.com/short"))
        let long = try #require(URL(string: "https://example.com/long"))
        let text = "开头 @作者甲、@作者@作者甲 结尾"
        let cache = EmoteLinkRunCache()
        let runs = cache.runs(text, links: ["@作者": short, "@作者甲": long, "": short])
        #expect(runs.map(\.text) == ["开头 ", "@作者甲", "、", "@作者", "@作者甲", " 结尾"])
        #expect(runs.compactMap(\.url) == [long, short, long])

        let changed = cache.runs(text, links: ["@作者甲": short])
        #expect(changed.map(\.text).joined() == text)
        #expect(changed.compactMap(\.url) == [short, short])
    }

    @MainActor
    @Test func nativeRichTextOnlyLinksTimestampsWhenRequested() throws {
        let text = "片段 1:02:03 和 1:72"
        func render(_ detect: Bool) -> NSAttributedString {
            UIKitDynamicRichTextBuilder.makePlainAttributedString(
                text, baseAttributes: [.foregroundColor: UIColor.label], accent: .systemPink,
                detectTimestamps: detect
            )
        }
        let valid = (text as NSString).range(of: "1:02:03")
        let invalid = (text as NSString).range(of: "1:72")
        let rendered = render(true)
        var range = NSRange()
        let value = rendered.attribute(.link, at: valid.location, effectiveRange: &range)
        let link = try #require(value as? URL)
        #expect(range == valid)
        #expect(EmoteText.seekSeconds(from: link) == 3723)
        #expect(rendered.attribute(.link, at: invalid.location, effectiveRange: nil) == nil)
        #expect(render(false).attribute(.link, at: valid.location, effectiveRange: nil) == nil)
    }

    @MainActor
    @Test func commentStickersUseFontMetricsAndReuseTheFittedImage() {
        let font = UIFont.systemFont(ofSize: 17)
        let side = font.emoteBoxHeight
        #expect(side >= font.ascender - font.descender)
        #expect(side < font.ascender - font.descender + 0.5)
        let center = font.emoteBaselineOffset + side / 2
        #expect(abs(center - (font.ascender + font.descender) / 2) < 0.001)

        let source = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }
        let fitted = source.fittedInCommentEmoteBox(side: 24)
        #expect(fitted.size == CGSize(width: 24, height: 24))
        #expect(fitted.scale == source.scale)
        #expect(source.fittedInCommentEmoteBox(side: 24) === fitted)
        #expect(source.fittedInCommentEmoteBox(side: .nan) === source)
    }

    private let cover = "//i0.hdslb.com/bfs/archive/poster.jpg"

    @MainActor
    @Test func synchronousCoverReplacementRetiresPreviousRequest() async throws {
        let view = UIImageView()
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12))
        let red = renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        let previous = renderer.pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        let provider = RawImageDataProvider(data: previous, cacheKey: UUID().uuidString)
        let newRequest = UIKitCoverPipeline.avatarRequest(
            urlString: "https://example.com/\(UUID()).jpg", pointSize: 40, scale: 2
        )
        let url = try #require(newRequest.url)
        let key = UIKitCoverPipeline.memoryCacheKey(for: url, request: newRequest)
        let cache = KingfisherManager.shared.cache
        cache.store(red, forKey: key, toDisk: false, completionHandler: nil)
        defer {
            cache.removeImage(forKey: key, fromDisk: false)
            cache.removeImage(forKey: provider.cacheKey, fromDisk: false)
        }
        var active: UIKitCoverPipeline.CoverRequest?
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            view.kf.setImage(with: provider, options: [.forceRefresh, .cacheMemoryOnly]) { result in
                if case .failure(let error) = result {
                    #expect(error.isNotCurrentTask)
                } else {
                    Issue.record("An obsolete request was allowed to display its image")
                }
                done.resume()
            }
            #expect(view.kf.taskIdentifier != nil)
            UIKitCoverPipeline.apply(to: view, request: newRequest, activeRequest: &active)
            #expect(view.kf.taskIdentifier == nil)
        }
        #expect(view.image === red)
        let empty = UIKitCoverPipeline.avatarRequest(urlString: nil, pointSize: 40, scale: 2)
        view.kf.setImage(with: provider, options: [.forceRefresh, .cacheMemoryOnly])
        UIKitCoverPipeline.apply(to: view, request: empty, activeRequest: &active, placeholderImage: red)
        #expect(view.kf.taskIdentifier == nil && view.image === red && active == empty)
        view.kf.setImage(with: provider, options: [.forceRefresh, .cacheMemoryOnly])
        UIKitCoverPipeline.cancel(on: view, activeRequest: &active)
        #expect(view.kf.taskIdentifier == nil && view.image == nil && active == nil)
    }

    @Test func malformedCoverGeometryNeverCreatesAnImageTask() {
        for value: CGFloat in [.nan, .infinity, .greatestFiniteMagnitude] {
            let request = UIKitCoverPipeline.request(
                urlString: cover, drawnBox: CGSize(width: value, height: 100), scale: value
            )
            #expect(request.url == nil && request.requestBox == .zero && request.scale == 1)
            let avatar = UIKitCoverPipeline.avatarRequest(urlString: cover, pointSize: value, scale: value)
            #expect(avatar.url == nil && avatar.requestBox == .zero && avatar.scale == 1)
        }
    }

    @Test func coverRequestsMatchNativeFeedGeometryAndCacheURLs() {
        let drawn = CGSize(width: 181.4, height: 102.2)
        for mode in CoverDisplayMode.allCases {
            let request = UIKitCoverPipeline.coverRequest(
                urlString: cover, drawnBox: drawn, requestSize: nil, displayMode: mode,
                requestsServerCrop: false, headroom: .officialCoverAspects, scale: 3
            )
            let feed = UIKitCoverPipeline.request(
                sources: .officialWidescreen(cover), drawnBox: drawn,
                presentation: CoverPresentation(aspect: .sixteenByNine, display: mode), scale: 3
            )
            #expect(request == feed)
            #expect(request.onlyLoadFirstFrame)
            #expect(request.url != nil)
            #expect(request.contentMode == (mode == .fill ? .scaleAspectFill : .scaleAspectFit))
        }
    }

    @Test func serverCropUsesDrawnAspectRatherThanSquareDownloadBudget() {
        let request = UIKitCoverPipeline.coverRequest(
            urlString: cover, drawnBox: CGSize(width: 160, height: 90),
            requestSize: CGSize(width: 144, height: 144), displayMode: .fill,
            requestsServerCrop: true, headroom: .officialCoverAspects, scale: 2
        )
        #expect(request.requestBox == CGSize(width: 256, height: 144))
        #expect(request.onlyLoadFirstFrame)
        #expect(request.url?.absoluteString == "https://i0.hdslb.com/bfs/archive/poster.jpg@512w_288h_1c.webp")
    }

    @Test func unmeasuredCoverDoesNotStartARequest() {
        let request = UIKitCoverPipeline.coverRequest(
            urlString: cover, drawnBox: .zero, requestSize: CGSize(width: CGFloat.infinity, height: 90),
            displayMode: .entire, requestsServerCrop: false, headroom: .none, scale: .nan
        )
        #expect(request.url == nil)
        #expect(request.requestBox == .zero)
        #expect(request.scale == 1)
    }
}
