import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native settings categories", .serialized)
struct SettingsCategoryPageTests {
    @Test("All seven sections render native controls, including dynamically gated rows")
    func categoryCoverage() {
        for category in SettingsCategory.allCases {
            let page = SettingsCategoryController(screen: .category(category))
            page.loadViewIfNeeded()
            #expect(page.title == category.localizedTitle)
            #expect(!page.sections.isEmpty)
            for (section, group) in page.sections.enumerated() {
                #expect(!group.rows.isEmpty)
                for (index, row) in group.rows.enumerated() {
                    let cell = page.tableView(page.tableView, cellForRowAt: .init(row: index, section: section))
                    switch row.control {
                    case .toggle(let value, _):
                        let toggle = cell.accessoryView as? UISwitch
                        #expect(toggle?.isOn == value && toggle?.isEnabled == row.enabled)
                    case .link: #expect(cell.accessoryType == .disclosureIndicator)
                    case .menu(let choices):
                        #expect(cell is SettingsHubMenuCell)
                        #expect(!choices.isEmpty)
                    default: break
                    }
                }
            }
            page.tearDown()
            #expect(page.sections.isEmpty)
        }
    }

    @Test("Quick quality opens the same two video pickers as playback settings")
    func qualityNavigation() {
        for screen in [SettingsScreen.quickQuality, .category(.playbackBehavior)] {
            let page = SettingsCategoryController(screen: screen)
            var destinations: [SettingsDetail] = []
            page.onOpen = { destinations.append($0) }
            page.loadViewIfNeeded()
            for row in page.sections[0].rows.indices {
                page.tableView(page.tableView, didSelectRowAt: .init(row: row, section: 0))
            }
            let expected: [QualityPreference] = screen == .quickQuality ? [.wifi, .cellular] : QualityPreference.allCases
            #expect(destinations == expected.map(SettingsDetail.quality))
            page.tearDown()
            page.tableView(page.tableView, didSelectRowAt: .init(row: 0, section: 0))
            #expect(destinations.count == expected.count)
        }
    }

    @Test("Pickers preserve player order, eligibility labels and audio tiers")
    func qualityChoices() {
        for key in QualityPreference.allCases {
            let page = SettingsCategoryController(screen: .picker(key))
            page.loadViewIfNeeded()
            let rows = page.sections[0].rows
            if key == .wifi || key == .cellular {
                #expect(rows.map(\.title) == PlayerViewModel.selectableQualities.map(\.desc))
                #expect(rows.map(\.value) == PlayerViewModel.selectableQualities.map { QualityPreference.note($0.id) })
            } else {
                #expect(rows.map(\.title) == AudioQualityTier.byRankDescending.map(\.label))
            }
            page.tearDown()
        }
        #expect(QualityPreference.note(127) == String(localized: "Requires VIP"))
        #expect(QualityPreference.note(80) == String(localized: "Requires login"))
        #expect(QualityPreference.note(32) == String(localized: "Free"))
    }

    @Test("Playback speed menus keep 1× and the independent reverse action")
    func playbackSpeedOptions() throws {
        let suite = "test.playback.rates.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        typealias Rates = PlaybackRateOptions
        let page = SettingsCategoryController(screen: .category(.playbackBehavior))
        let section = page.playbackSpeedSection(defaults: defaults)
        #expect(page.playbackSections().contains { $0.title == section.title })
        #expect(Rates.forwardRates(defaults: defaults) == [0.5, 1, 1.5, 2, 2.5, 3])
        #expect(Rates.rates(defaults: defaults) == [-1, 0.5, 1, 1.5, 2, 2.5, 3])
        guard section.rows.count == 3, case .menu(let lower) = section.rows[0].control,
              case .menu(let upper) = section.rows[1].control,
              case .toggle(let enabled, let setReverse) = section.rows[2].control else {
            Issue.record("Expected minimum and maximum menus and a reverse toggle")
            return
        }
        #expect(enabled)
        #expect(lower.count == 2 && lower.first?.selected == true)
        #expect(upper.count == 5 && upper.last?.selected == true)
        lower.last?.select()
        upper.first?.select()
        #expect(Rates.rates(defaults: defaults) == [-1, 1])
        setReverse(false)
        #expect(Rates.rates(defaults: defaults) == [1])
        upper.dropLast().last?.select()
        #expect(Rates.rates(defaults: defaults) == [1, 1.5, 2, 2.5])
        setReverse(true)
        #expect(Rates.forwardRates(defaults: defaults) == [1, 1.5, 2, 2.5])
        #expect(Rates.rates(defaults: defaults) == [-1, 1, 1.5, 2, 2.5])
        defaults.set(2, forKey: Rates.minimumKey)
        defaults.set(0.75, forKey: Rates.maximumKey)
        #expect(Rates.forwardRates(defaults: defaults) == [0.5, 1, 1.5, 2, 2.5, 3])
    }

    @Test("Diagnostics and playback depend on current grants and continuation preferences")
    func dependentControls() throws {
        let page = SettingsCategoryController(screen: .category(.diagnosticsAbout))
        let experiments = ExperimentalSettingsStore.shared
        let allowed = experiments.storageError == nil && experiments.captureAccess(.diagnostics) != nil
        #expect(page.diagnosticsSections()[0].rows[1].enabled == allowed)
        let sections = page.playbackSections()
        let background = try #require(sections.first { $0.title == String(localized: "Background & Windows") })
        #expect(background.rows[1].enabled == PlayerPlaybackPreferences.backgroundAudioEnabled)
        let interface = try #require(sections.first { $0.title == String(localized: "Player Interface") }).rows
        #expect(interface.count == (PlayerPlaybackPreferences.loadingDisplayMode == .seekBarCapsule ? 4 : 3))
        #expect(page.networkSections()[0].rows[3].enabled == UserDefaults.standard.bool(forKey: MultiConnectionFeatureGate.defaultsKey))
        #expect(SettingsCategoryController.cacheLabel(1024) == String(localized: "1 GB"))
        #expect(SettingsCategoryController.cacheLabel(0) == String(localized: "Unlimited"))
    }
}
