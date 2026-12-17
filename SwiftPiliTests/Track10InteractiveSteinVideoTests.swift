import Foundation
import os
import Testing
import UIKit
@testable import SwiftPili

@Suite("Track10InteractiveSteinVideo")
@MainActor
struct Track10InteractiveSteinVideoTests {

    private func display(_ question: SteinEdgeInfo.Question, generation: UInt64 = 1,
                         immersive: Bool = false) -> InteractiveChoiceDisplay {
        .init(generation: generation, edgeID: 1, question: question, choices: question.choices ?? [],
              variables: [.init(id: "hp", name: "HP", value: 10)], countdown: true, awaitingEnd: true,
              canvas: CGSize(width: 1920, height: 1080), scaleMode: .fit, resolution: "1920x1080",
              portrait: false, portraitHint: nil, fullscreen: true, immersive: immersive,
              layout: .init(pillTopPadding: 8, pillTrailingPadding: 12, stackedLeadingPadding: 16,
                            stackedTrailingPadding: 16, stackedBottomPadding: 32))
    }

    @Test func hiddenChoiceViewTracksOnlyAttachedPlaybackOwner() async {
        let clock = PlaybackClockState()
        let session = PlayerSessionState()
        let ownership = PlayerRouteOwnershipCoordinator()
        let owner = ownership.claimOwnership(owner: "story").lease
        let story = InteractiveVideoController()
        let question = SteinEdgeInfo.Question(id: 1, startTimeR: 1000, choices: [.init(id: 2, cid: 102, option: "Next")])
        let edge = SteinEdgeInfo(edgeId: 1, edges: .init(questions: [question]))
        story.configureSessionForTesting(aid: 8000, cid: 101, ownerLease: owner, edge: edge)
        session.currentAid = 8000
        clock.duration = 10
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let view = InteractiveChoiceView(frame: window.bounds)
        view.isHidden = true
        view.bindPlayback(clock: clock, session: session, ownership: ownership, owner: owner, story: story)
        window.addSubview(view)
        await Task.yield()
        clock.mediaTime = 2
        await Task.yield()
        #expect(story.activeQuestion == question)
        clock.mediaTime = 0
        view.removeFromSuperview()
        await Task.yield()
        #expect(story.activeQuestion == question)
        window.addSubview(view)
        await Task.yield()
        #expect(story.activeQuestion == nil)
        clock.mediaTime = 2
        ownership.claimOwnership(owner: "another")
        await Task.yield()
        #expect(story.activeQuestion == nil)
        view.unbindPlayback()
        story.reset()
    }

    @Test func narrowCanvasAvoidsTreeAndLongListScrollsFromGaps() throws {
        let view = InteractiveChoiceView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let canvas = SteinEdgeInfo.Question(id: 1, type: 2, title: String(repeating: "Question ", count: 10),
                                           choices: [.init(id: 2, cid: 200, option: "Next", x: 900, y: 800)])
        view.configure(display(canvas), progress: 1, remaining: 5, reduceMotion: true)
        view.layoutIfNeeded()
        let header = try #require(view.subviews.first { $0.accessibilityIdentifier == "player.interactiveQuestion" })
        let tree = try #require(view.subviews.first { $0.accessibilityIdentifier == "player.storyTreeButton" })
        #expect(!header.frame.intersects(tree.frame))
        #expect(view.bounds.contains(header.frame))
        let choices = (1...10).map { SteinEdgeInfo.Choice(id: $0, cid: $0, option: "Next") }
        view.configure(display(.init(id: 2, choices: choices)), progress: 1, remaining: 5, reduceMotion: true)
        view.layoutIfNeeded()
        let scroll = try #require(view.buttons.first?.superview as? UIScrollView)
        let gap = scroll.convert(CGPoint(x: scroll.bounds.midX, y: 48), to: view)
        #expect(scroll.isScrollEnabled)
        #expect(view.hitTest(gap, with: nil) === scroll)
    }

    @Test func canvasChoiceTracksPictureAndPassesThroughEmptySpace() throws {
        let view = InteractiveChoiceView(frame: CGRect(x: 0, y: 0, width: 360, height: 640))
        let state = display(.init(id: 1, type: 2, choices: [
            .init(id: 2, cid: 200, option: "Top left", x: -120, y: -50),
            .init(id: 3, cid: 300, option: "Bottom right", x: 2200, y: 1500)
        ]))
        view.configure(state, progress: 1, remaining: 5, reduceMotion: true)
        for size in [CGSize(width: 360, height: 640), CGSize(width: 880, height: 320)] {
            view.frame.size = size
            view.layoutIfNeeded()
            let picture = PlayerDanmakuPicture.rect(in: size, scaleMode: .fit, resolution: "1920x1080", isPortraitContent: false)
            #expect(view.buttons.count == 2)
            for button in view.buttons {
                let rect = button.convert(button.bounds, to: view)
                #expect(picture.contains(rect))
                #expect(view.hitTest(CGPoint(x: rect.midX, y: rect.midY), with: nil) === button)
            }
            #expect(view.hitTest(CGPoint(x: size.width / 2, y: size.height / 2), with: nil) == nil)
        }
    }

    @Test func choiceGridKeepsButtonsOnTicksAndRejectsRetiredControls() throws {
        let view = InteractiveChoiceView(frame: CGRect(x: 0, y: 0, width: 420, height: 600))
        let question = SteinEdgeInfo.Question(id: 1, title: "Which?", choices: [
            .init(id: 2, cid: 200, option: "Left"), .init(id: 3, cid: 300, option: "Right"),
            .init(id: 4, cid: 400, option: "Below")
        ])
        var choices: [Int] = []
        view.onChoice = { choices.append($0.id) }
        view.configure(display(question), progress: 1, remaining: 5, reduceMotion: true)
        view.layoutIfNeeded()
        let first = try #require(view.buttons.first)
        #expect(first.frame.minY == view.buttons[1].frame.minY)
        #expect(first.frame.maxY < view.buttons[2].frame.minY)
        view.configure(display(question), progress: 0.6, remaining: 3, reduceMotion: true)
        #expect(first === view.buttons.first)
        first.sendActions(for: .touchUpInside)
        view.configure(display(question, generation: 2, immersive: true), progress: 1, remaining: 5, reduceMotion: true)
        view.layoutIfNeeded()
        #expect(view.buttons[0].frame.maxY < view.buttons[1].frame.minY)
        first.sendActions(for: .touchUpInside)
        view.buttons[1].sendActions(for: .touchUpInside)
        #expect(choices == [2, 3])
    }

    @Test func choiceFromPreviousSessionCannotSelectSameQuestion() throws {
        let story = InteractiveVideoController(edgeFetcher: { _, _, _, _, _ in .init(isLeaf: 1) })
        let choice = SteinEdgeInfo.Choice(id: 2, cid: 102, option: "Next")
        let question = SteinEdgeInfo.Question(id: 1, startTimeR: 1000, choices: [choice])
        let edge = SteinEdgeInfo(edgeId: 1, edges: .init(questions: [question]))
        story.configureSessionForTesting(aid: 8000, cid: 101, edge: edge)
        let previous = display(question, generation: story.sessionGeneration)
        story.configureSessionForTesting(aid: 8000, cid: 101, edge: edge)
        story.updatePlaybackProgress(mediaTime: 1.5, duration: 10, isPlaying: true)
        #expect(story.activeQuestion == question)
        previous.select(choice, in: story)
        #expect(!story.isSwitchingBranch)
        display(question, generation: story.sessionGeneration).select(choice, in: story)
        #expect(story.isSwitchingBranch)
        story.reset()
    }

    @Test func currentStoryRowDismissesOnlyOnceWithoutRestarting() {
        let story = InteractiveVideoController()
        story.configureSessionForTesting(aid: 8000, cid: 101, edge: .init(title: "Current", edgeId: 1))
        let tree = InteractiveStoryTreeController(story: story)
        var dismissals = 0
        tree.onDismiss = { dismissals += 1 }
        tree.loadViewIfNeeded()
        let path = IndexPath(row: 0, section: 0)
        let cell = tree.tableView(tree.tableView, cellForRowAt: path)
        #expect(cell.accessibilityTraits.contains(.selected))
        tree.tableView(tree.tableView, didSelectRowAt: path)
        tree.tableView(tree.tableView, didSelectRowAt: path)
        tree.restart()
        #expect(dismissals == 1)
        #expect(!story.isSwitchingBranch)
    }

    @Test func staleStoryTreeCannotJumpOrRestartSameVideo() {
        let story = InteractiveVideoController()
        let edge = SteinEdgeInfo(edgeId: 1, storyList: [
            .init(nodeId: 2, edgeId: 2, title: "Other", cid: 102, isCurrent: 0)
        ])
        story.configureSessionForTesting(aid: 8000, cid: 101, edge: edge)
        let tree = InteractiveStoryTreeController(story: story)
        tree.loadViewIfNeeded()
        story.configureSessionForTesting(aid: 8000, cid: 101, edge: edge)
        tree.tableView(tree.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        tree.restart()
        #expect(!story.isSwitchingBranch)
    }

    @Test func storyTreeObservesEmptyAndSameIdentityContentChanges() async throws {
        let story = InteractiveVideoController()
        let tree = InteractiveStoryTreeController(story: story)
        tree.view.frame = CGRect(x: 0, y: 0, width: 360, height: 480)
        #expect(tree.contentUnavailableConfiguration != nil)
        for title in ["One", "Updated"] {
            let node = SteinEdgeInfo.StoryNode(nodeId: 1, edgeId: 1, title: title, cid: 101, isCurrent: 1)
            story.applyLoadedEdge(.init(edgeId: 1, storyList: [node]), cid: 101, isInitialSeed: false)
            await Task.yield()
            tree.tableView.layoutIfNeeded()
            #expect(tree.contentUnavailableConfiguration == nil)
            let cell = try #require(tree.tableView.cellForRow(at: IndexPath(row: 0, section: 0)))
            #expect(cell.accessibilityLabel == title)
        }
    }

    // MARK: - Model Decoding

    @Test("VideoInfo decodes rights.is_stein_gate and tolerates missing or malformed rights")
    func videoInfoRightsDecoding() throws {
        let interactiveJSON = """
        {
          "aid": 1001,
          "bvid": "BV1SteinTest",
          "cid": 2001,
          "title": "Interactive Story",
          "desc": "Choose your path",
          "pic": "https://example.com/cover.jpg",
          "duration": 120,
          "pubdate": 1700000000,
          "owner": { "mid": 42, "name": "Creator", "face": "https://example.com/face.jpg" },
          "stat": { "view": 10, "danmaku": 1, "reply": 2, "favorite": 3, "coin": 4, "share": 5, "like": 6 },
          "rights": { "is_stein_gate": 1 }
        }
        """
        let interactive = try JSONDecoder().decode(VideoInfo.self, from: Data(interactiveJSON.utf8))
        #expect(interactive.rights?.isSteinGate == 1)
        #expect(interactive.isInteractiveVideo == true)

        let normalJSON = """
        {
          "aid": 1002,
          "bvid": "BV1NormalTest",
          "cid": 2002,
          "title": "Regular Video",
          "desc": "Normal",
          "pic": "https://example.com/cover.jpg",
          "duration": 90,
          "pubdate": 1700000000,
          "owner": { "mid": 42, "name": "Creator", "face": "https://example.com/face.jpg" },
          "stat": { "view": 10, "danmaku": 1, "reply": 2, "favorite": 3, "coin": 4, "share": 5, "like": 6 },
          "rights": "malformed"
        }
        """
        let normal = try JSONDecoder().decode(VideoInfo.self, from: Data(normalJSON.utf8))
        #expect(normal.rights == nil)
        #expect(normal.isInteractiveVideo == false)
    }

    @Test("PlayerV2Info decodes interaction graph_version and history_node")
    func playerV2InteractionDecoding() throws {
        let json = """
        {
          "last_play_time": 12000,
          "last_play_cid": 2001,
          "interaction": {
            "graph_version": 98765,
            "msg": "Resume story",
            "mark": 1,
            "history_node": {
              "node_id": 55,
              "title": "Chapter 2",
              "cid": 3002
            }
          }
        }
        """
        let info = try JSONDecoder().decode(PlayerV2Info.self, from: Data(json.utf8))
        #expect(info.interaction?.graphVersion == 98765)
        #expect(info.interaction?.msg == "Resume story")
        #expect(info.interaction?.mark == 1)
        #expect(info.interaction?.historyNode?.nodeId == 55)
        #expect(info.interaction?.historyNode?.title == "Chapter 2")
        #expect(info.interaction?.historyNode?.cid == 3002)
    }

    @Test("SteinEdgeInfo decodes story_list, edges, choices, and hidden_vars")
    func steinEdgeInfoDecoding() throws {
        let json = """
        {
          "title": "Crossroads",
          "edge_id": 10,
          "is_leaf": 0,
          "story_list": [
            { "node_id": 1, "edge_id": 1, "title": "Opening", "cid": 2001, "is_current": 0, "cursor": 0 },
            { "node_id": 10, "edge_id": 10, "title": "Crossroads", "cid": 2010, "is_current": 1, "cursor": 1 }
          ],
          "edges": {
            "dimension": { "width": 1920, "height": 1080, "rotate": 0 },
            "questions": [
              {
                "id": 701,
                "type": 2,
                "start_time_r": 15000,
                "duration": 8000,
                "pause_video": 0,
                "title": "Pick a door",
                "choices": [
                  {
                    "id": 11,
                    "cid": 2011,
                    "option": "Left Door",
                    "condition": "$v1 >= 1",
                    "native_action": "$v1=$v1+1",
                    "platform_action": "$bonus=5",
                    "x": 480,
                    "y": 720,
                    "text_align": 1,
                    "is_default": 1,
                    "is_hidden": 0
                  },
                  {
                    "id": 12,
                    "cid": 2012,
                    "option": "Secret Door",
                    "is_hidden": 1
                  }
                ]
              }
            ]
          },
          "hidden_vars": [
            { "value": 1, "id": "v1", "id_v2": "$v_alpha", "type": 1, "is_show": 0, "name": "Key" },
            { "value": 0, "id": "rng", "id_v2": "v_rng", "type": 2, "is_show": 0, "name": "Luck" }
          ]
        }
        """
        let edge = try JSONDecoder().decode(SteinEdgeInfo.self, from: Data(json.utf8))
        #expect(edge.title == "Crossroads")
        #expect(edge.edgeId == 10)
        #expect(edge.isLeaf == 0)
        #expect(edge.isLeafNode == false)
        #expect(edge.storyList?.count == 2)
        #expect(edge.edges?.dimension?.width == 1920)
        #expect(edge.edges?.questions?.first?.type == 2)
        #expect(edge.edges?.questions?.first?.startTimeR == 15000)
        #expect(edge.edges?.questions?.first?.duration == 8000)
        #expect(edge.edges?.questions?.first?.choices?.count == 2)
        #expect(edge.edges?.questions?.first?.choices?.first?.x == 480)
        #expect(edge.edges?.questions?.first?.choices?.first?.isDefaultChoice == true)
        #expect(edge.edges?.questions?.first?.choices?.last?.isHiddenChoice == true)
        #expect(edge.hiddenVars?.count == 2)
        #expect(edge.hiddenVars?.last?.isRandom == true)
    }

    // MARK: - Variable Engine & Condition Evaluation

    @Test("SteinVariableEngine evaluates compound expressions, aliases, actions, and type==2 random rolls")
    func variableEngineEvaluationAndMutation() {
        var engine = SteinVariableEngine()
        let hiddenVars = [
            SteinEdgeInfo.HiddenVar(value: 2, id: "v_hp", idV2: "$v_hp_v2", type: 1),
            SteinEdgeInfo.HiddenVar(value: 1, id: "v_key", idV2: "v_key_v2", type: 1),
            SteinEdgeInfo.HiddenVar(value: 0, id: "v_luck", idV2: "v_luck_v2", type: 2),
        ]
        engine.applyHiddenVars(hiddenVars, isInitialSeed: true, randomRoll: { 77 })

        #expect(engine.value(for: "v_hp") == 2)
        #expect(engine.value(for: "$v_hp_v2") == 2)
        #expect(engine.value(for: "v_luck") == 77)
        #expect(engine.value(for: "v_luck_v2") == 77)

        #expect(engine.evaluateCondition(nil) == true)
        #expect(engine.evaluateCondition("") == true)
        #expect(engine.evaluateCondition("$v_hp >= 2 && $v_key == 1") == true)
        #expect(engine.evaluateCondition("$v_hp > 2 || $v_key_v2 != 0") == true)
        #expect(engine.evaluateCondition("$v_hp + $v_key == 3 && $v_luck >= 50") == true)
        #expect(engine.evaluateCondition("$v_hp - $v_key < 1") == false)
        #expect(engine.evaluateCondition("$v_hp_v2 <= 2 && $v_luck < 80") == true)

        engine.applyAction("$v_hp=$v_hp+3;$v_key=0")
        #expect(engine.value(for: "v_hp") == 5)
        #expect(engine.value(for: "v_hp_v2") == 5)
        #expect(engine.value(for: "v_key") == 0)
        #expect(engine.value(for: "v_key_v2") == 0)
        #expect(engine.evaluateCondition("$v_hp_v2 == 5 && $v_key == 0") == true)
    }

    // MARK: - Choice Filtering, Countdown & EOF Hold

    @Test("InteractiveVideoController filters isHidden and failed-condition choices and picks default on countdown expiry")
    func choiceFilteringAndCountdownDefaultSelection() async {
        var switchedTarget: (edgeId: Int, cid: Int)?
        let leafEdge = SteinEdgeInfo(
            title: "Good Ending",
            edgeId: 22,
            isLeaf: 1,
            storyList: [
                .init(nodeId: 1, edgeId: 1, title: "Start", cid: 100, isCurrent: 0, cursor: 0),
                .init(nodeId: 22, edgeId: 22, title: "Good Ending", cid: 202, isCurrent: 1, cursor: 1),
            ]
        )
        let controller = InteractiveVideoController(
            edgeFetcher: { _, _, _, _, _ in leafEdge },
            randomRoller: { 42 }
        )
        let lease = PlayerOwnerLease(owner: "vod:1001", generation: 1)
        controller.registerBranchSwitchHandler(aid: 1001, ownerLease: lease) { edgeId, cid in
            switchedTarget = (edgeId, cid)
        }

        let rootEdge = SteinEdgeInfo(
            title: "Start",
            edgeId: 1,
            isLeaf: 0,
            edges: .init(questions: [
                .init(
                    id: 500,
                    type: 1,
                    startTimeR: 5000,
                    duration: 5000,
                    pauseVideo: 0,
                    title: "Choose quickly",
                    choices: [
                        .init(id: 20, cid: 200, option: "Hidden", isHidden: 1),
                        .init(id: 21, cid: 201, option: "Locked", condition: "$score >= 10"),
                        .init(id: 22, cid: 202, option: "Default Path", condition: "$score >= 1", nativeAction: "$score=$score+1", isDefault: 1),
                        .init(id: 23, cid: 203, option: "Other Path"),
                    ]
                ),
            ]),
            hiddenVars: [
                .init(value: 1, id: "score", idV2: "v_score", type: 1),
            ]
        )
        controller.configureSessionForTesting(aid: 1001, cid: 100, ownerLease: lease, edge: rootEdge)

        // Before trigger time (5s), question is inactive
        controller.updatePlaybackProgress(mediaTime: 2.0, duration: 20.0, isPlaying: true)
        #expect(controller.activeQuestion == nil)
        #expect(controller.holdsPlaybackEnd(for: lease, aid: 1001) == true)

        // At 6s, question activates with filtered choices (Hidden and Locked excluded)
        controller.updatePlaybackProgress(mediaTime: 6.0, duration: 20.0, isPlaying: true)
        #expect(controller.activeQuestion?.id == 500)
        #expect(controller.visibleChoices.map(\.id) == [22, 23])
        #expect(controller.isCountdownActive == true)

        // Simulate countdown expiry -> selects isDefault == 1 (id 22, cid 202) and mutates $score
        controller.handleCountdownExpired()
        try? await Task.sleep(for: .milliseconds(50))

        #expect(switchedTarget?.edgeId == 22)
        #expect(switchedTarget?.cid == 202)
        #expect(controller.variableEngine.value(for: "score") == 2)
        #expect(controller.isLeaf == true)
        #expect(controller.holdsPlaybackEnd(for: lease, aid: 1001) == false)
    }

    @Test("holdsPlaybackEnd holds on non-leaf pauseVideo==1, releases on leaf, and scopes strictly by aid and ownerLease")
    func holdsPlaybackEndAndSessionScoping() {
        let controller = InteractiveVideoController(edgeFetcher: { _, _, _, _, _ in SteinEdgeInfo(isLeaf: 1) })
        let leaseA = PlayerOwnerLease(owner: "vod:1001", generation: 1)
        let leaseB = PlayerOwnerLease(owner: "vod:1001", generation: 2)

        let nonLeafEdge = SteinEdgeInfo(
            title: "Branching Point",
            edgeId: 3,
            isLeaf: 0,
            edges: .init(questions: [
                .init(
                    id: 9,
                    type: 1,
                    startTimeR: -1,
                    duration: 0,
                    pauseVideo: 1,
                    choices: [.init(id: 30, cid: 300, option: "Continue")]
                ),
            ])
        )
        controller.configureSessionForTesting(aid: 1001, cid: 100, ownerLease: leaseA, edge: nonLeafEdge)

        #expect(controller.holdsPlaybackEnd(for: leaseA, aid: 1001) == true)
        #expect(controller.holdsPlaybackEnd(for: leaseB, aid: 1001) == false)
        #expect(controller.holdsPlaybackEnd(for: leaseA, aid: 9999) == false)

        controller.activateChoiceAtPlaybackEnd()
        #expect(controller.isAwaitingEndChoice == true)
        #expect(controller.shouldShowChoices(for: leaseA, aid: 1001) == true)

        // Switching to a leaf edge releases playback end hold
        let leafEdge = SteinEdgeInfo(title: "Ending", edgeId: 30, isLeaf: 1)
        controller.applyLoadedEdge(leafEdge, cid: 300, isInitialSeed: false)
        #expect(controller.isLeaf == true)
        #expect(controller.holdsPlaybackEnd(for: leaseA, aid: 1001) == false)

        // Same aid + same lease does NOT clear session; different aid clears session
        controller.clearIfDifferentSession(aid: 1001, ownerLease: leaseA)
        #expect(controller.isActive(for: leaseA, aid: 1001) == true)

        controller.clearIfDifferentSession(aid: 2002, ownerLease: leaseA)
        #expect(controller.isActive(for: leaseA, aid: 1001) == false)
    }

    @Test("Story tree jump uses portal == 1 and dispatches branch switch")
    func storyTreeJumpUsesPortalFlag() async throws {
        struct FetchCapture: Sendable {
            var edgeId: Int?
            var portal: Int?
        }
        let fetchCapture = OSAllocatedUnfairLock(initialState: FetchCapture())
        var switchedCid: Int?

        let targetEdge = SteinEdgeInfo(
            title: "Chapter 1",
            edgeId: 1,
            isLeaf: 0,
            storyList: [
                .init(nodeId: 1, edgeId: 1, title: "Chapter 1", cid: 101, isCurrent: 1, cursor: 0),
            ]
        )
        let controller = InteractiveVideoController(
            edgeFetcher: { _, _, _, edgeId, portal in
                fetchCapture.withLock { state in
                    state.edgeId = edgeId
                    state.portal = portal
                }
                return targetEdge
            }
        )
        let lease = PlayerOwnerLease(owner: "vod:5000", generation: 1)
        controller.registerBranchSwitchHandler(aid: 5000, ownerLease: lease) { _, cid in
            switchedCid = cid
        }

        let currentEdge = SteinEdgeInfo(
            title: "Ending",
            edgeId: 99,
            isLeaf: 1,
            storyList: [
                .init(nodeId: 1, edgeId: 1, title: "Chapter 1", cid: 101, isCurrent: 0, cursor: 0),
                .init(nodeId: 99, edgeId: 99, title: "Ending", cid: 199, isCurrent: 1, cursor: 1),
            ]
        )
        controller.configureSessionForTesting(aid: 5000, cid: 199, ownerLease: lease, edge: currentEdge)

        let rootNode = try #require(controller.storyList.first)
        controller.jumpToStoryNode(rootNode)
        try? await Task.sleep(for: .milliseconds(50))

        let captured = fetchCapture.withLock { $0 }
        #expect(captured.portal == 1)
        #expect(captured.edgeId == 1)
        #expect(switchedCid == 101)
    }

    // MARK: - History Node Restoration

    @Test("resolveInteractiveHistoryResume restores non-root historyNode cid and matching timestamp when resume enabled")
    func interactiveHistoryNodeResolution() throws {
        let videoJSON = """
        {
          "aid": 7001,
          "bvid": "BV1SteinResume",
          "cid": 8001,
          "title": "Interactive Resume",
          "desc": "Branching",
          "pic": "https://example.com/cover.jpg",
          "duration": 180,
          "pubdate": 1700000000,
          "owner": { "mid": 1, "name": "UP", "face": "https://example.com/face.jpg" },
          "stat": { "view": 1, "danmaku": 0, "reply": 0, "favorite": 0, "coin": 0, "share": 0, "like": 0 },
          "rights": { "is_stein_gate": 1 }
        }
        """
        let info = try JSONDecoder().decode(VideoInfo.self, from: Data(videoJSON.utf8))
        let metadata = ServerResumeMetadata(
            lookup: .resume(42),
            lastPlayCid: 8055,
            lastPlayTimeMs: 42_000,
            interactiveGraphVersion: 999,
            interactiveHistoryNode: .init(edgeId: 55, cid: 8055, title: "Branch 2")
        )

        let plan = VideoDetailViewModel.resolveInteractiveHistoryResume(
            info: info,
            initialCid: 8001,
            preferredCid: nil,
            hasPendingReturn: false,
            resumePlaybackEnabled: true,
            resumeMetadata: metadata
        )
        #expect(plan == .init(targetCid: 8055, edgeId: 55, title: "Branch 2", resumeAt: 42))

        // Disabled when resumePlayback preference is off
        #expect(
            VideoDetailViewModel.resolveInteractiveHistoryResume(
                info: info,
                initialCid: 8001,
                preferredCid: nil,
                hasPendingReturn: false,
                resumePlaybackEnabled: false,
                resumeMetadata: metadata
            ) == nil
        )

        // Drops resumeAt if lastPlayCid does not match historyNode.cid
        let mismatchedCidMetadata = ServerResumeMetadata(
            lookup: .resume(42),
            lastPlayCid: 8001,
            lastPlayTimeMs: 42_000,
            interactiveGraphVersion: 999,
            interactiveHistoryNode: .init(edgeId: 55, cid: 8055, title: "Branch 2")
        )
        let planWithoutTime = VideoDetailViewModel.resolveInteractiveHistoryResume(
            info: info,
            initialCid: 8001,
            preferredCid: nil,
            hasPendingReturn: false,
            resumePlaybackEnabled: true,
            resumeMetadata: mismatchedCidMetadata
        )
        #expect(planWithoutTime == .init(targetCid: 8055, edgeId: 55, title: "Branch 2", resumeAt: nil))
    }

    @Test("InteractiveVideoController.bootstrap preserves historyNode edgeId for non-root branches")
    func bootstrapPreservesHistoryNodeEdgeId() async {
        let requestedEdgeId = OSAllocatedUnfairLock<Int?>(initialState: nil)
        let targetEdge = SteinEdgeInfo(
            title: "Branch 2",
            edgeId: 55,
            isLeaf: 0,
            storyList: [
                .init(nodeId: 1, edgeId: 1, title: "Root", cid: 8001, isCurrent: 0, cursor: 0),
                .init(nodeId: 55, edgeId: 55, title: "Branch 2", cid: 8055, isCurrent: 1, cursor: 1),
            ]
        )
        let controller = InteractiveVideoController(
            edgeFetcher: { _, _, _, edgeId, _ in
                requestedEdgeId.withLock { $0 = edgeId }
                return targetEdge
            }
        )
        let lease = PlayerOwnerLease(owner: "vod:7001", generation: 1)
        let historyNode = PlayerV2Info.InteractionInfo.HistoryNode(
            nodeId: 55,
            title: "Branch 2",
            cid: 8055
        )

        controller.bootstrap(
            aid: 7001,
            bvid: "BV1SteinResume",
            cid: 8001,
            graphVersion: 999,
            historyNode: historyNode,
            ownerLease: lease
        )
        try? await Task.sleep(for: .milliseconds(50))

        #expect(requestedEdgeId.withLock { $0 } == 55)
        #expect(controller.currentEdgeId == 55)
    }

    // MARK: - Pause Countdown Freeze & Rewind Dismiss

    @Test("Pausing freezes countdown without auto-selecting default choice and resuming continues countdown")
    func pauseFreezesCountdownAndResumeContinues() async {
        var didSwitch = false
        let controller = InteractiveVideoController(
            edgeFetcher: { _, _, _, _, _ in SteinEdgeInfo(edgeId: 2, isLeaf: 1) }
        )
        let lease = PlayerOwnerLease(owner: "vod:6001", generation: 1)
        controller.registerBranchSwitchHandler(aid: 6001, ownerLease: lease) { _, _ in
            didSwitch = true
        }

        let edge = SteinEdgeInfo(
            title: "Timed",
            edgeId: 1,
            isLeaf: 0,
            edges: .init(questions: [
                .init(
                    id: 601,
                    type: 1,
                    startTimeR: 2000,
                    duration: 600,
                    pauseVideo: 0,
                    choices: [
                        .init(id: 2, cid: 6002, option: "Default", isDefault: 1),
                    ]
                ),
            ])
        )
        controller.configureSessionForTesting(aid: 6001, cid: 6000, ownerLease: lease, edge: edge)
        controller.updatePlaybackProgress(mediaTime: 2.1, duration: 20, isPlaying: true)
        #expect(controller.isCountdownActive == true)
        #expect(controller.isCountdownPaused == false)

        // Immediately pause playback -> countdown must freeze and NOT expire
        controller.updatePlaybackProgress(mediaTime: 2.1, duration: 20, isPlaying: false)
        let frozenRemaining = controller.countdownRemainingSeconds
        #expect(controller.isCountdownPaused == true)

        try? await Task.sleep(for: .milliseconds(750))
        #expect(didSwitch == false)
        #expect(controller.isCountdownActive == true)
        #expect(controller.isCountdownPaused == true)
        #expect(abs(controller.countdownRemainingSeconds - frozenRemaining) < 0.05)

        // Resume playback -> countdown runs to expiry and auto-selects default choice
        controller.updatePlaybackProgress(mediaTime: 2.2, duration: 20, isPlaying: true)
        #expect(controller.isCountdownPaused == false)

        try? await Task.sleep(for: .milliseconds(800))
        #expect(didSwitch == true)
    }

    @Test("Rewinding dismisses EOF-activated choice including short clips with duration <= 2.0s")
    func rewindDismissesEndChoiceIncludingShortClips() {
        let controller = InteractiveVideoController(
            edgeFetcher: { _, _, _, _, _ in SteinEdgeInfo(isLeaf: 1) }
        )
        let lease = PlayerOwnerLease(owner: "vod:6100", generation: 1)
        let edge = SteinEdgeInfo(
            title: "Short Clip",
            edgeId: 1,
            isLeaf: 0,
            edges: .init(questions: [
                .init(
                    id: 611,
                    type: 1,
                    startTimeR: -1,
                    duration: 0,
                    pauseVideo: 1,
                    choices: [.init(id: 2, cid: 6102, option: "Next")]
                ),
            ])
        )
        controller.configureSessionForTesting(aid: 6100, cid: 6101, ownerLease: lease, edge: edge)

        // Activate at EOF of a 1.5s short video
        controller.activateChoiceAtPlaybackEnd(duration: 1.5)
        #expect(controller.isAwaitingEndChoice == true)
        #expect(controller.activeQuestion?.id == 611)

        // Rewind to 0.5s -> must release isAwaitingEndChoice and dismiss choices
        controller.updatePlaybackProgress(mediaTime: 0.5, duration: 1.5, isPlaying: true)
        #expect(controller.isAwaitingEndChoice == false)
        #expect(controller.activeQuestion == nil)
        #expect(controller.visibleChoices.isEmpty)
    }

    // MARK: - skipOverwrite, Visible Variables, Multi-Question & Story Tree Snapshots

    @Test("HiddenVar.skipOverwrite prevents overwriting existing normal and random variables on revisit")
    func hiddenVarSkipOverwrite() {
        var engine = SteinVariableEngine()
        var rollIndex = 0
        let rolls = [33, 88]
        let roller: () -> Int = {
            defer { rollIndex += 1 }
            return rolls[min(rollIndex, rolls.count - 1)]
        }

        let initialVars = [
            SteinEdgeInfo.HiddenVar(value: 10, id: "hp", idV2: "v_hp", type: 1, isShow: 1, name: "HP", skipOverwrite: 1),
            SteinEdgeInfo.HiddenVar(value: 0, id: "luck", idV2: "v_luck", type: 2, isShow: 0, name: "Luck", skipOverwrite: 1),
            SteinEdgeInfo.HiddenVar(value: 0, id: "reroll", idV2: "v_reroll", type: 2, isShow: 0, name: "Reroll", skipOverwrite: 0),
        ]
        engine.applyHiddenVars(initialVars, isInitialSeed: true, randomRoll: roller)
        #expect(engine.value(for: "hp") == 10)
        #expect(engine.value(for: "luck") == 33)
        #expect(engine.value(for: "reroll") == 88)

        engine.applyAction("$hp=$hp+5")
        #expect(engine.value(for: "hp") == 15)

        // Re-enter edge: skipOverwrite==1 vars stay 15 and 33; skipOverwrite==0 random var re-rolls to 99
        engine.applyHiddenVars(initialVars, isInitialSeed: true, randomRoll: { 99 })
        #expect(engine.value(for: "hp") == 15)
        #expect(engine.value(for: "luck") == 33)
        #expect(engine.value(for: "reroll") == 99)
    }

    @Test("Story Tree preserves variable snapshots per node, restores on jump, and ignores tapping Current node")
    func storyTreeVariableSnapshotsAndCurrentNodeNoOp() async throws {
        let fetchedEdges = OSAllocatedUnfairLock<[Int?]>(initialState: [])
        let node1Edge = SteinEdgeInfo(
            title: "Node 1",
            edgeId: 1,
            isLeaf: 0,
            storyList: [
                .init(nodeId: 1, edgeId: 1, title: "Node 1", cid: 101, isCurrent: 1, cursor: 0),
            ],
            edges: .init(questions: [
                .init(
                    id: 10,
                    startTimeR: 1000,
                    duration: 5000,
                    pauseVideo: 0,
                    choices: [
                        .init(id: 2, cid: 102, option: "Gain +5", nativeAction: "$hp=$hp+5"),
                    ]
                ),
            ]),
            hiddenVars: [
                .init(value: 10, id: "hp", type: 1, isShow: 1, name: "HP", skipOverwrite: 1),
            ]
        )
        let node2Edge = SteinEdgeInfo(
            title: "Node 2",
            edgeId: 2,
            isLeaf: 0,
            storyList: [
                .init(nodeId: 1, edgeId: 1, title: "Node 1", cid: 101, isCurrent: 0, cursor: 0),
                .init(nodeId: 2, edgeId: 2, title: "Node 2", cid: 102, isCurrent: 1, cursor: 1),
            ],
            edges: .init(questions: [
                .init(
                    id: 20,
                    startTimeR: 1000,
                    duration: 5000,
                    pauseVideo: 0,
                    choices: [
                        .init(id: 3, cid: 103, option: "Lose -8", nativeAction: "$hp=$hp-8"),
                    ]
                ),
            ])
        )
        let node3Edge = SteinEdgeInfo(
            title: "Node 3",
            edgeId: 3,
            isLeaf: 1,
            storyList: [
                .init(nodeId: 1, edgeId: 1, title: "Node 1", cid: 101, isCurrent: 0, cursor: 0),
                .init(nodeId: 2, edgeId: 2, title: "Node 2", cid: 102, isCurrent: 0, cursor: 1),
                .init(nodeId: 3, edgeId: 3, title: "Node 3", cid: 103, isCurrent: 1, cursor: 2),
            ]
        )

        let controller = InteractiveVideoController(
            edgeFetcher: { _, _, _, edgeId, _ in
                fetchedEdges.withLock { $0.append(edgeId) }
                switch edgeId {
                case 2: return node2Edge
                case 3: return node3Edge
                default: return node1Edge
                }
            }
        )
        let lease = PlayerOwnerLease(owner: "vod:8000", generation: 1)
        var switchCount = 0
        controller.registerBranchSwitchHandler(aid: 8000, ownerLease: lease) { _, _ in
            switchCount += 1
        }

        controller.configureSessionForTesting(aid: 8000, cid: 101, ownerLease: lease, edge: node1Edge)
        #expect(controller.variableEngine.value(for: "hp") == 10)
        #expect(controller.visibleVariables.first?.name == "HP")
        #expect(controller.visibleVariables.first?.formattedValue == "10")

        // Advance Node 1 -> Node 2 (hp becomes 15)
        let choice1 = try #require(node1Edge.edges?.questions?.first?.choices?.first)
        controller.selectChoice(choice1)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(controller.variableEngine.value(for: "hp") == 15)
        #expect(controller.visibleVariables.first?.formattedValue == "15")

        // Advance Node 2 -> Node 3 (hp becomes 7)
        let choice2 = try #require(node2Edge.edges?.questions?.first?.choices?.first)
        controller.selectChoice(choice2)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(controller.variableEngine.value(for: "hp") == 7)
        #expect(switchCount == 2)

        // Tapping Current node (Node 3) must be a no-op
        let currentNode3 = try #require(controller.storyList.last)
        #expect(controller.isCurrentStoryNode(currentNode3) == true)
        controller.jumpToStoryNode(currentNode3)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(switchCount == 2)

        // Jumping back to Node 2 must restore Node 2's snapshot (hp == 15)
        let node2 = controller.storyList[1]
        controller.jumpToStoryNode(node2)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(controller.variableEngine.value(for: "hp") == 15)
        #expect(controller.visibleVariables.first?.formattedValue == "15")
        #expect(switchCount == 3)

        // Jumping back to Node 1 must restore Node 1's snapshot (hp == 10)
        let node1 = controller.storyList[0]
        controller.jumpToStoryNode(node1)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(controller.variableEngine.value(for: "hp") == 10)
        #expect(switchCount == 4)
    }

    @Test("Multi-question edge triggers questions chronologically and handles dimension portrait detection")
    func multiQuestionEdgeAndDimensionPortrait() {
        let controller = InteractiveVideoController(
            edgeFetcher: { _, _, _, _, _ in SteinEdgeInfo(isLeaf: 1) }
        )
        let lease = PlayerOwnerLease(owner: "vod:9000", generation: 1)
        let edge = SteinEdgeInfo(
            title: "Multi-Q",
            edgeId: 1,
            isLeaf: 0,
            edges: .init(
                dimension: .init(width: 1080, height: 1920, rotate: 0),
                questions: [
                    .init(
                        id: 202,
                        startTimeR: 12000,
                        duration: 4000,
                        pauseVideo: 0,
                        choices: [.init(id: 22, cid: 9022, option: "Late Choice")]
                    ),
                    .init(
                        id: 201,
                        startTimeR: 4000,
                        duration: 4000,
                        pauseVideo: 0,
                        choices: [.init(id: 21, cid: 9021, option: "Early Choice")]
                    ),
                ]
            )
        )
        controller.configureSessionForTesting(aid: 9000, cid: 9001, ownerLease: lease, edge: edge)

        #expect(edge.edges?.dimension?.isPortrait == true)
        let rotatedPortrait = SteinEdgeInfo.Dimension(width: 1920, height: 1080, rotate: 1)
        #expect(rotatedPortrait.isPortrait == true)

        controller.updatePlaybackProgress(mediaTime: 5.0, duration: 20, isPlaying: true)
        #expect(controller.activeQuestion?.id == 201)

        controller.updatePlaybackProgress(mediaTime: 13.0, duration: 20, isPlaying: true)
        #expect(controller.activeQuestion?.id == 202)

        controller.updatePlaybackProgress(mediaTime: 5.0, duration: 20, isPlaying: true)
        #expect(controller.activeQuestion?.id == 201)

        controller.updatePlaybackProgress(mediaTime: 1.0, duration: 20, isPlaying: true)
        #expect(controller.activeQuestion == nil)
    }

    @Test("InteractiveChoiceOverlayLayout avoids top controls, SponsorBlock skip, subtitles, and portrait chrome")
    func interactiveOverlayLayoutAvoidance() {
        let insets = PlayerChromeInsets(top: 44, bottom: 34, horizontal: 16)

        let portraitNoSponsor = InteractiveChoiceOverlayLayout.resolve(
            isFullscreen: true,
            isPortraitImmersive: true,
            portraitPureViewEnabled: false,
            showControls: false,
            isPlaybackEnded: false,
            hasActiveNotice: false,
            hasSponsorManualSkip: false,
            hasActiveSubtitle: false,
            hasDualSubtitle: false,
            chromeInsets: insets
        )
        let portraitWithSponsorAndSubtitles = InteractiveChoiceOverlayLayout.resolve(
            isFullscreen: true,
            isPortraitImmersive: true,
            portraitPureViewEnabled: false,
            showControls: false,
            isPlaybackEnded: false,
            hasActiveNotice: false,
            hasSponsorManualSkip: true,
            hasActiveSubtitle: true,
            hasDualSubtitle: true,
            chromeInsets: insets
        )

        #expect(portraitWithSponsorAndSubtitles.pillTopPadding > portraitNoSponsor.pillTopPadding)
        #expect(portraitWithSponsorAndSubtitles.stackedTrailingPadding >= 72)
        #expect(portraitWithSponsorAndSubtitles.stackedBottomPadding > portraitNoSponsor.stackedBottomPadding)

        let landscapeHiddenControls = InteractiveChoiceOverlayLayout.resolve(
            isFullscreen: true,
            isPortraitImmersive: false,
            portraitPureViewEnabled: false,
            showControls: false,
            isPlaybackEnded: false,
            hasActiveNotice: false,
            hasSponsorManualSkip: false,
            hasActiveSubtitle: false,
            hasDualSubtitle: false,
            chromeInsets: insets
        )
        let landscapeControlsAndSubtitles = InteractiveChoiceOverlayLayout.resolve(
            isFullscreen: true,
            isPortraitImmersive: false,
            portraitPureViewEnabled: false,
            showControls: true,
            isPlaybackEnded: false,
            hasActiveNotice: false,
            hasSponsorManualSkip: false,
            hasActiveSubtitle: true,
            hasDualSubtitle: false,
            chromeInsets: insets
        )

        #expect(landscapeControlsAndSubtitles.pillTopPadding > landscapeHiddenControls.pillTopPadding)
        #expect(landscapeControlsAndSubtitles.stackedBottomPadding > landscapeHiddenControls.stackedBottomPadding)
    }
}
