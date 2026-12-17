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

    @Test("Back stops at appearance and advancing past ready finishes the wizard")
    func navigation() {
        var state = SetupWizardPageState()
        state.back()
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
        #expect(!settings.detailStartsInStage && !settings.danmaku && !settings.clipboard)
        settings.appearance = .light
        settings.layout = .list
        settings.detailStartsInStage = true
        settings.danmaku = true
        settings.clipboard = true
        #expect(defaults.string(forKey: AppearanceMode.storageKey) == AppearanceMode.light.rawValue)
        #expect(defaults.string(forKey: HomeLayoutMode.storageKey) == HomeLayoutMode.list.rawValue)
        #expect(defaults.bool(forKey: DetailStagePreferences.startsInStageKey))
        #expect(defaults.bool(forKey: DanmakuFeatureGate.defaultsKey))
        #expect(defaults.bool(forKey: ClipboardLinkDetector.settingsKey))
        #expect(defaults.object(forKey: SetupWizardPolicy.completedStorageKey) == nil)
        settings.complete()
        #expect(defaults.bool(forKey: "setup_wizard_completed_v1"))
    }

    @Test("Appearance and layout update immediately and survive navigating back")
    func appearance() throws {
        let settings = MemorySettings()
        settings.supportsAlternateIcons = true
        settings.supportsPadDetailSplit = true
        let page = SetupWizardPageController(settings: settings)
        page.loadViewIfNeeded()
        defer { page.tearDown() }
        let dark = String(localized: "Dark")
        try tap(dark, in: page)
        #expect(settings.appearance == .dark)
        #expect(page.overrideUserInterfaceStyle == .dark)
        try tap(String(localized: "System Blue"), in: page)
        try toggle(String(localized: "Sync App Icon"), on: true, in: page)
        try toggle(String(localized: "Ambient Mode"), on: true, in: page)
        try tap(String(localized: "List"), in: page)
        try tap(CoverAspect.fourByThree.label, in: page)
        try tap(CoverDisplayMode.entire.label, in: page)
        try tap(String(localized: "Direct Stage"), in: page)
        #expect(settings.theme == .blue && settings.syncAppIcon && settings.ambient)
        #expect(settings.layout == .list && settings.aspect == .fourByThree && settings.display == .entire)
        #expect(settings.detailStartsInStage)
        try tap(String(localized: "Next"), in: page)
        try tap(String(localized: "Back"), in: page)
        let selection = try #require(find(UIButton.self, dark, in: page.view))
        #expect(selection.accessibilityTraits.contains(.selected))
        #expect(settings.completions == 0)
    }

    @Test("PiP retains its preference, storage errors gate AI, and ready reflects the edited settings")
    func playbackAndCompletion() throws {
        let settings = MemorySettings()
        settings.canEditFilter = false
        let page = SetupWizardPageController(settings: settings)
        page.loadViewIfNeeded()
        defer { page.tearDown() }
        var completionsAtDismiss: [Int] = []
        page.onDismiss = { completionsAtDismiss.append(settings.completions) }
        #expect(find(UISwitch.self, String(localized: "Sync App Icon"), in: page.view) == nil)
        #expect(find(UIButton.self, String(localized: "Direct Stage"), in: page.view) == nil)
        let next = String(localized: "Next")
        try tap(next, in: page)
        let quality = try #require(PlayerViewModel.qualityMap[64])
        try tap(quality, in: page)
        try toggle(String(localized: "Background Audio"), on: false, in: page)
        let pip = try #require(find(UISwitch.self, String(localized: "Picture in Picture"), in: page.view))
        #expect(!pip.isEnabled && pip.isOn && settings.pictureInPicture)
        try toggle(String(localized: "Background Audio"), on: true, in: page)
        #expect(pip.isEnabled && pip.isOn)
        try toggle(String(localized: "Danmaku"), on: true, in: page)
        try toggle(String(localized: "In-App Mini Player"), on: false, in: page)
        try toggle(String(localized: "Enable SponsorBlock"), on: true, in: page)
        try toggle(String(localized: "Resume Last Position"), on: false, in: page)
        #expect(settings.wifiQuality == 64 && settings.danmaku && settings.sponsorBlock)
        #expect(!settings.miniPlayer && !settings.resume)
        try tap(next, in: page)
        let filter = try #require(find(UISwitch.self, String(localized: "AI Comment Filter"), in: page.view))
        #expect(!filter.isEnabled)
        try toggle(String(localized: "Smart CDN Selection"), on: true, in: page)
        try toggle(String(localized: "Block PCDN"), on: true, in: page)
        try toggle(String(localized: "Clipboard Link Detection"), on: true, in: page)
        #expect(settings.smartCDN && settings.blockPCDN && settings.clipboard)
        try tap(next, in: page)
        #expect(find(UIButton.self, String(localized: "Log In"), in: page.view) != nil)
        let summary = try #require(find(UIStackView.self, String(localized: "Wi-Fi Quality"), in: page.view))
        #expect(summary.accessibilityValue == quality)
        let audio = try #require(find(UIStackView.self, String(localized: "Background Audio"), in: page.view))
        #expect(audio.accessibilityValue == String(localized: "On (PiP)"))
        #expect(settings.completions == 0)
        try tap(String(localized: "Get Started"), in: page)
        page.skip()
        #expect(completionsAtDismiss == [1])
        #expect(settings.completions == 1)
    }

    @Test("Skip finishes once; tearing down an unfinished page does not commit it")
    func skip() {
        let settings = MemorySettings()
        let first = SetupWizardPageController(settings: settings)
        first.loadViewIfNeeded()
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
    var aspect = CoverAspect.sixteenByNine
    var display = CoverDisplayMode.fill
    var supportsPadDetailSplit = false
    var detailStartsInStage = false
    var wifiQuality = 116
    var danmaku = false
    var backgroundAudio = true
    var pictureInPicture = true
    var miniPlayer = true
    var sponsorBlock = false
    var resume = true
    var smartCDN = false
    var blockPCDN = false
    var canEditFilter = true
    var commentFilter = false
    var clipboard = false
    var isLoggedIn = false
    var completions = 0

    func complete() { completions += 1 }
}
