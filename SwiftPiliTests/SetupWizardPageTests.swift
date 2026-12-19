import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Setup wizard page")
struct SetupWizardPageTests {
    @Test func formRespectsDivisionAndAsymmetricSafeArea() {
        let safe = CGRect(x: 20, y: 44, width: 820, height: 500)
        let fold = CGRect(x: 420, y: 0, width: 40, height: 600)
        let left = SetupWizardPageController.formFrame(safe: safe, division: fold, rtl: false)
        let right = SetupWizardPageController.formFrame(safe: safe, division: fold, rtl: true)
        #expect(left.minX == safe.minX && left.maxX == fold.minX)
        #expect(right.minX == fold.maxX && right.maxX == safe.maxX)
        #expect(SetupWizardPageController.formFrame(safe: safe, division: nil, rtl: false) == safe)
    }

    @Test("Back stops at welcome and advancing past ready finishes the 5-step wizard")
    func navigation() {
        var state = SetupWizardPageState()
        #expect(state.step == .welcome)
        state.back()
        #expect(state.step == .welcome)
        state.advance()
        #expect(state.step == .appearance)
        state.advance()
        #expect(state.step == .playback)
        state.advance()
        #expect(state.step == .networkAndCommunity)
        state.back()
        #expect(state.step == .playback)
        state.advance()
        state.advance()
        #expect(state.step == .ready)
        #expect(!state.isFinished)
        state.advance()
        #expect(state.isFinished)
        state.back()
        #expect(state.step == .ready)
    }

    @Test("The wizard writes the existing keys immediately, independently of completion")
    func storedPreferences() throws {
        let suite = "SetupWizardPageTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SetupWizardPreferences(defaults: defaults)
        defaults.set("unknown", forKey: AppearanceMode.storageKey)
        defaults.set("unknown", forKey: HomeLayoutMode.storageKey)
        #expect(settings.appearance == .system)
        #expect(settings.layout == .grid)
        #expect(settings.showsHomeHero)
        #expect(!settings.detailStartsInStage && !settings.danmaku && !settings.clipboard)
        #expect(!settings.showCommentOrnaments)
        settings.appearance = .light
        settings.layout = .list
        settings.showsHomeHero = false
        settings.detailStartsInStage = true
        settings.danmaku = true
        settings.clipboard = true
        settings.showCommentOrnaments = true
        #expect(defaults.string(forKey: AppearanceMode.storageKey) == AppearanceMode.light.rawValue)
        #expect(defaults.string(forKey: HomeLayoutMode.storageKey) == HomeLayoutMode.list.rawValue)
        #expect(defaults.object(forKey: HomeLayoutMode.showsHeroKey) as? Bool == false)
        #expect(defaults.bool(forKey: DetailStagePreferences.startsInStageKey))
        #expect(defaults.bool(forKey: DanmakuFeatureGate.defaultsKey))
        #expect(ClipboardLinkDetector.mode(in: defaults) == .prompt)
        #expect(defaults.bool(forKey: "show_comment_ornaments"))
        #expect(defaults.object(forKey: SetupWizardPolicy.completedStorageKey) == nil)
        settings.complete()
        #expect(defaults.bool(forKey: "setup_wizard_completed_v1"))
    }

    @Test("Appearance and layout update immediately with live preview and survive navigating back")
    func appearance() throws {
        let settings = MemorySettings()
        settings.supportsAlternateIcons = true
        settings.supportsPadDetailSplit = true
        let page = SetupWizardPageController(settings: settings)
        page.loadViewIfNeeded()
        defer { page.tearDown() }
        #expect(find(UIButton.self, String(localized: "Log In"), in: page.view) != nil)
        try tap(String(localized: "Next"), in: page)
        #expect(find(SetupWizardHomePreviewCard.self, String(localized: "Live Preview"), in: page.view) != nil)
        let dark = String(localized: "Dark")
        try tap(dark, in: page)
        #expect(settings.appearance == .dark)
        #expect(page.overrideUserInterfaceStyle == .dark)
        try tap(String(localized: "System Blue"), in: page)
        try toggle(String(localized: "Sync App Icon"), on: true, in: page)
        try toggle(String(localized: "Ambient Mode"), on: true, in: page)
        try toggle(String(localized: "Show Large First Video Card"), on: false, in: page)
        try tap(String(localized: "List"), in: page)
        try tap(CoverAspect.fourByThree.label, in: page)
        try tap(CoverDisplayMode.entire.label, in: page)
        try tap(String(localized: "Direct Stage"), in: page)
        #expect(settings.theme == .blue && settings.syncAppIcon && settings.ambient)
        #expect(!settings.showsHomeHero)
        #expect(settings.layout == .list && settings.aspect == .fourByThree && settings.display == .entire)
        #expect(settings.detailStartsInStage)
        let updatedPreview = try #require(find(SetupWizardHomePreviewCard.self, String(localized: "Live Preview"), in: page.view))
        #expect(updatedPreview.accessibilityValue?.contains(CoverAspect.fourByThree.label) == true)
        try tap(String(localized: "Next"), in: page)
        try tap(String(localized: "Back"), in: page)
        let selection = try #require(find(UIButton.self, dark, in: page.view))
        #expect(selection.accessibilityTraits.contains(.selected))
        #expect(settings.completions == 0)
    }

    @Test("PiP retains its preference, storage errors gate AI/verify, and ready reflects the edited settings")
    func playbackAndCompletion() throws {
        let settings = MemorySettings()
        settings.canEditFilter = false
        let page = SetupWizardPageController(settings: settings)
        page.loadViewIfNeeded()
        defer { page.tearDown() }
        var completionsAtDismiss: [Int] = []
        page.onDismiss = { completionsAtDismiss.append(settings.completions) }
        let next = String(localized: "Next")
        // Step 1 -> Step 2 (Appearance)
        try tap(next, in: page)
        #expect(find(UISwitch.self, String(localized: "Sync App Icon"), in: page.view) == nil)
        #expect(find(UIButton.self, String(localized: "Direct Stage"), in: page.view) == nil)
        // Step 2 -> Step 3 (Playback)
        try tap(next, in: page)
        #expect(find(SetupWizardPlayerPreviewCard.self, String(localized: "Player Preview"), in: page.view) != nil)
        let quality = try #require(PlayerViewModel.qualityMap[64])
        try tap(quality, in: page)
        let cellularButton = try #require(findByIdentifier(UIButton.self, "cellular.32", in: page.view))
        cellularButton.sendActions(for: .touchUpInside)
        try tap(PortraitVideoPresentationMode.immersiveFullscreen.label, in: page)
        try toggle(String(localized: "Background Audio"), on: false, in: page)
        let pip = try #require(find(UISwitch.self, String(localized: "Picture in Picture"), in: page.view))
        #expect(!pip.isEnabled && pip.isOn && settings.pictureInPicture)
        try toggle(String(localized: "Background Audio"), on: true, in: page)
        #expect(pip.isEnabled && pip.isOn)
        try toggle(String(localized: "Danmaku"), on: true, in: page)
        try toggle(String(localized: "In-App Mini Player"), on: false, in: page)
        try toggle(String(localized: "Enable SponsorBlock"), on: true, in: page)
        try toggle(String(localized: "Resume Last Position"), on: false, in: page)
        try toggle(String(localized: "Skip Anime Intro & Outro"), on: true, in: page)
        try toggle(String(localized: "High-Energy Progress Bar"), on: true, in: page)
        try toggle(String(localized: "AI Video Summary"), on: true, in: page)
        #expect(settings.wifiQuality == 64 && settings.cellularQuality == 32)
        #expect(settings.portraitVideoMode == .immersiveFullscreen)
        #expect(settings.danmaku && settings.sponsorBlock && settings.skipAnimeIntroOutro)
        #expect(settings.highEnergyBar && settings.aiVideoSummary)
        #expect(!settings.miniPlayer && !settings.resume)
        // Step 3 -> Step 4 (Network & Community)
        try tap(next, in: page)
        let filter = try #require(find(UISwitch.self, String(localized: "AI Comment Filter"), in: page.view))
        let verify = try #require(find(UISwitch.self, String(localized: "Verify Posted Comments"), in: page.view))
        #expect(!filter.isEnabled && !verify.isEnabled)
        try toggle(String(localized: "Smart CDN Selection"), on: true, in: page)
        try toggle(String(localized: "Block PCDN"), on: true, in: page)
        try toggle(String(localized: "Parallel Connections"), on: true, in: page)
        try toggle(String(localized: "Prewarm Decoder"), on: true, in: page)
        try tap(VideoCodecPreference.hevc.label, in: page)
        try toggle(String(localized: "Show Comment Ornaments"), on: true, in: page)
        try toggle(String(localized: "Clipboard Link Detection"), on: true, in: page)
        try toggle(String(localized: "Spotlight Indexing"), on: true, in: page)
        #expect(settings.smartCDN && settings.blockPCDN && settings.parallelConnections)
        #expect(settings.prewarmDecoder && settings.preferredCodec == .hevc)
        #expect(settings.showCommentOrnaments && settings.clipboard && settings.spotlightIndexing)
        // Step 4 -> Step 5 (Ready)
        try tap(next, in: page)
        #expect(find(UIButton.self, String(localized: "Log In"), in: page.view) != nil)
        let summary = try #require(find(UIStackView.self, String(localized: "Wi-Fi Quality"), in: page.view))
        #expect(summary.accessibilityValue == quality)
        let codecSummary = try #require(find(UIStackView.self, String(localized: "Preferred Codec"), in: page.view))
        #expect(codecSummary.accessibilityValue == VideoCodecPreference.hevc.label)
        let audio = try #require(find(UIStackView.self, String(localized: "Background Audio"), in: page.view))
        #expect(audio.accessibilityValue == String(localized: "On (PiP)"))
        #expect(settings.completions == 0)
        try tap(String(localized: "Get Started"), in: page)
        page.skip()
        #expect(completionsAtDismiss == [1])
        #expect(settings.completions == 1)
    }

    @Test("Skip finishes once; tearing down an unfinished page does not commit it")
    func skip() throws {
        let settings = MemorySettings()
        let first = SetupWizardPageController(settings: settings)
        first.loadViewIfNeeded()
        try tap(String(localized: "Next"), in: first)
        let stale = find(UIButton.self, String(localized: "Dark"), in: first.view)
        first.tearDown()
        stale?.sendActions(for: .touchUpInside)
        first.skip()
        #expect(settings.appearance == .system)
        #expect(settings.completions == 0)
        let page = SetupWizardPageController(settings: settings)
        page.loadViewIfNeeded()
        defer { page.tearDown() }
        var dismissed = 0
        page.onDismiss = { dismissed += 1 }
        page.skip()
        page.skip()
        #expect(dismissed == 1 && settings.completions == 1)
    }

    private func find<T: UIView>(_ type: T.Type, _ title: String, in view: UIView) -> T? {
        if let match = view as? T, match.accessibilityLabel == title || (match as? UIButton)?.configuration?.title == title {
            return match
        }
        for child in view.subviews {
            if let match = find(type, title, in: child) { return match }
        }
        return nil
    }

    private func findByIdentifier<T: UIView>(_ type: T.Type, _ identifier: String, in view: UIView) -> T? {
        if let match = view as? T, match.accessibilityIdentifier == identifier {
            return match
        }
        for child in view.subviews {
            if let match = findByIdentifier(type, identifier, in: child) { return match }
        }
        return nil
    }

    private func tap(_ title: String, in page: SetupWizardPageController) throws {
        let button = try #require(find(UIButton.self, title, in: page.view))
        button.sendActions(for: .touchUpInside)
    }

    private func toggle(_ title: String, on: Bool, in page: SetupWizardPageController) throws {
        let control = try #require(find(UISwitch.self, title, in: page.view))
        try #require(control.isEnabled)
        control.isOn = on
        control.sendActions(for: .valueChanged)
    }
}

@MainActor
private final class MemorySettings: SetupWizardSettings {
    var appearance = AppearanceMode.system
    var theme = AccentTheme.bilibiliPink
    var supportsAlternateIcons = false
    var syncAppIcon = false
    var ambient = false
    var layout = HomeLayoutMode.grid
    var showsHomeHero = true
    var aspect = CoverAspect.sixteenByNine
    var display = CoverDisplayMode.fill
    var supportsPadDetailSplit = false
    var detailStartsInStage = false
    var wifiQuality = 116
    var cellularQuality = 64
    var portraitVideoMode = PortraitVideoPresentationMode.inlineExpandable
    var danmaku = false
    var backgroundAudio = true
    var pictureInPicture = true
    var miniPlayer = true
    var sponsorBlock = false
    var resume = true
    var skipAnimeIntroOutro = false
    var highEnergyBar = false
    var aiVideoSummary = false
    var smartCDN = false
    var blockPCDN = false
    var parallelConnections = false
    var prewarmDecoder = false
    var preferredCodec = VideoCodecPreference.auto
    var canEditFilter = true
    var commentFilter = false
    var verifyPostedComments = false
    var showCommentOrnaments = false
    var clipboard = false
    var spotlightIndexing = false
    var isLoggedIn = false
    var completions = 0

    func complete() { completions += 1 }
}
