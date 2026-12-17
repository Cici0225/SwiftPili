import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Portrait fullscreen details")
struct PortraitDetailsPageTests {
    private typealias State = PortraitDetailsPageState

    private var chapters: [VideoChapter] {
        [VideoChapter(id: "first", title: "First", from: 0, to: 8, imgURL: nil),
         VideoChapter(id: "second", title: "Second", from: 10, to: 25, imgURL: nil)]
    }

    private func fixture() throws -> VideoDetailViewModel {
        let json = #"""
        {"aid":42,"cid":10,"bvid":"BV1test","title":"Demo","desc":"Intro 00:12 av123",
         "pic":"","duration":75,"pubdate":1,"owner":{"mid":7,"name":"Creator","face":""},
         "stat":{"view":10,"danmaku":5,"reply":0,"favorite":0,"coin":0,"share":0,"like":1},
         "staff":[{"mid":7,"name":"Creator"},{"mid":8,"name":"Editor"}],
         "pages":[{"cid":10,"page":1,"part":" First ","duration":75},{"cid":20,"page":2,"part":" ","duration":0}],
         "ugc_season":{"id":4,"title":" ","sections":[{"id":1,"episodes":[
           {"id":1,"aid":42,"cid":10,"title":"A"},{"id":2,"aid":42,"cid":20,"title":"B"}]}]}}
        """#
        let info = try JSONDecoder().decode(VideoInfo.self, from: Data(json.utf8))
        let model = VideoDetailViewModel()
        model.videoInfo = info
        model.currentCid = 20
        model.relatedVideos = [VideoCard(aid: 55, bvid: "BV2test", title: "Related", pic: "", cover43: nil,
                                         duration: 22, dimension: nil, owner: info.owner, stat: info.stat)]
        let source = model.prepareTags(aid: 42, cid: 20, admits: { true }).source
        model.tagPublication = .init(source: source, tags: [
            VideoTag(tagId: 1, tagName: "Search", tagType: nil, musicId: nil, jumpUrl: nil),
            VideoTag(tagId: 2, tagName: "Track", tagType: "bgm", musicId: "123", jumpUrl: nil),
            VideoTag(tagId: 3, tagName: "Jump", tagType: nil, musicId: nil, jumpUrl: "http://www.bilibili.com/video/av123"),
        ])
        return model
    }

    @Test func rowsAndEpisodeSelection() throws {
        let model = try fixture()
        let info = try #require(model.videoInfo)
        let state = State(info: info, model: model, chapters: chapters, summaryCount: 2, followPending: false, pickedCid: nil)
        #expect(state.rows == [.title, .creator, .staff, .chapters, .parts, .season, .description, .tags, .related])
        #expect(state.parts?.progressBadge == "P2/2")
        #expect(state.parts?.currentItemTitle == "P2")
        #expect(state.parts?.durationText == nil)
        #expect(state.season?.progressBadge == "2/2")
        #expect(state.season?.currentItemTitle == "B")
        #expect(state.season?.sectionTitle == String(localized: "Collection"))
        model.relatedVideos = []
        model.retireTags()
        let picked = State(info: info, model: model, chapters: [], summaryCount: nil, followPending: true, pickedCid: 10)
        #expect(picked.rows == [.title, .creator, .staff, .parts, .season, .description])
        #expect(picked.parts?.currentItemTitle == "First")
        #expect(picked.parts?.durationText == FormatUtils.duration(75))
        #expect(picked.changed(.creator, from: state))
        #expect(!picked.changed(.season, from: state))
        #expect(State.partsBar([], cid: nil) == nil)
        let season = try #require(info.ugcSeason)
        #expect(State.seasonBar(season, aid: 42, cid: 99)?.progressBadge == "1/2")
    }

    @Test func chapterLeaseAndPlaybackHighlight() throws {
        let owner = PlayerOwnerLease(owner: "video", generation: 1)
        let replaced = PlayerOwnerLease(owner: "video", generation: 2)
        #expect(State.ownedChapters(lease: nil, current: nil, chapters: chapters).isEmpty)
        #expect(State.ownedChapters(lease: owner, current: replaced, chapters: chapters).isEmpty)
        #expect(State.ownedChapters(lease: owner, current: owner, chapters: chapters) == chapters)
        let cell = PortraitDetailsPageChaptersCell(frame: .zero)
        var selected: [String] = []
        cell.send = { if case .chapter(let chapter) = $0 { selected.append(chapter.id) } }
        cell.configure(chapters, accent: .systemPink)
        let buttons = descendants(cell).compactMap { $0 as? UIButton }
        let first = try #require(buttons.first)
        let second = try #require(buttons.last)
        cell.updateTime(3)
        #expect(first.accessibilityTraits.contains(.selected))
        cell.updateTime(9)
        #expect(!first.accessibilityTraits.contains(.selected))
        cell.updateTime(10)
        #expect(second.accessibilityTraits.contains(.selected))
        second.sendActions(for: .touchUpInside)
        cell.prepareForReuse()
        first.sendActions(for: .touchUpInside)
        #expect(selected == ["second"])
    }

    @Test func tagsKeepSourceAndRouteThroughLatestJump() throws {
        let model = try fixture()
        let tags = State.Tags(model: model)
        #expect(tags.normal.map(\.tagName) == ["Search", "Jump"])
        let old = VideoTag(tagId: 3, tagName: "Jump", tagType: nil, musicId: nil, jumpUrl: nil)
        guard case .url(let jump)? = tags.action(for: old), case .search(let query)? = tags.action(for: tags.normal[0]) else {
            Issue.record("Expected URL and search handoffs")
            return
        }
        #expect(jump.absoluteString == "https://www.bilibili.com/video/av123")
        #expect(query == "Search")
        let destination = try #require(tags.music.first?.destination)
        guard case .music(let tag, let source)? = tags.action(for: destination) else {
            Issue.record("Missing music handoff")
            return
        }
        #expect(model.musicDestination(for: tag, source: source) == destination)
        model.currentCid = 10
        #expect(model.musicDestination(for: tag, source: source) == nil)
        #expect(State.Tags(model: model).music.first?.destination == nil)
    }

    @Test func descriptionIncludesSeekAndVideoLinks() throws {
        let model = try fixture()
        let info = try #require(model.videoInfo)
        let cell = PortraitDetailsPageDescriptionCell(frame: .zero)
        var copied: String?
        cell.send = { if case .copyDescription(let value) = $0 { copied = value } }
        cell.configure(desc: info.desc, links: info.descLinks, accent: .systemPink)
        let copy = try #require(descendants(cell).compactMap { $0 as? UIButton }.first {
            $0.accessibilityLabel == String(localized: "Copy Description")
        })
        copy.sendActions(for: .touchUpInside)
        #expect(copied == info.desc)
        let text = try #require(descendants(cell).compactMap { $0 as? UITextView }.first)
        let desc = info.desc as NSString
        let seek = try #require(text.attributedText.attribute(.link, at: desc.range(of: "00:12").location, effectiveRange: nil) as? URL)
        #expect(EmoteText.seekSeconds(from: seek) == 12)
        let link = text.attributedText.attribute(.link, at: desc.range(of: "av123").location, effectiveRange: nil) as? URL
        #expect(link == info.descLinks["av123"])
    }

    @Test func nativePageLoadingGridAndTearDown() throws {
        #expect(State.columns(width: 599) == 2)
        #expect(State.columns(width: 600) == 3)
        #expect(State.columnWidth(390) == 173)
        let model = try fixture()
        let info = try #require(model.videoInfo)
        let page = PortraitDetailsPageController()
        page.update(state: nil, toast: nil, accent: .systemPink, animated: false) { _ in Issue.record("Stale action") }
        let grid = try #require(page.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let spinner = try #require(page.view.subviews.compactMap { $0 as? UIActivityIndicatorView }.first)
        #expect(spinner.isAnimating)
        let state = State(info: info, model: model, chapters: chapters, summaryCount: nil, followPending: false, pickedCid: nil)
        var picks: [Int] = []
        var collapses = 0
        page.update(state: state, toast: nil, accent: .systemPink, animated: false) {
            if case .related(let video) = $0 { picks.append(video.aid) }
            if case .standardView = $0 { collapses += 1 }
        }
        #expect(!spinner.isAnimating)
        let standard = try #require(page.navigationItem.leftBarButtonItem?.customView as? UIButton)
        #expect(standard.accessibilityIdentifier == "portrait.details.standardView")
        standard.sendActions(for: .touchUpInside)
        #expect(grid.numberOfSections == state.rows.count + 1)
        #expect(grid.numberOfItems(inSection: state.rows.count) == 1)
        let video = IndexPath(item: 0, section: state.rows.count)
        page.collectionView(grid, didSelectItemAt: IndexPath(item: 0, section: 0))
        page.collectionView(grid, didSelectItemAt: video)
        page.tearDown()
        standard.sendActions(for: .touchUpInside)
        page.collectionView(grid, didSelectItemAt: video)
        #expect(collapses == 1)
        #expect(picks == [55])
    }

    private func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
}
