import Foundation

extension SettingsCategoryController {
    func diagnosticsSections() -> [SettingsFormSection] {
        let access = experiments.captureAccess(.diagnostics)
        let mutable = experiments.storageError == nil && access.map(experiments.isCurrentAccess) == true
        let logging = UserDefaults.standard.bool(forKey: "debug_logging_enabled")
        return [
            .init(String(localized: "Diagnostics"), [
                .init(String(localized: "View App Reports"), "exclamationmark.triangle", .link(.reports)),
                .init(String(localized: "Debug Logging"), "waveform.path.ecg", enabled: mutable, .toggle(logging) { [experiments] enabled in
                    guard let access, experiments.storageError == nil, experiments.isCurrentAccess(access) else { return }
                    _ = experiments.setDebugLoggingEnabled(enabled)
                }),
            ]),
            .init(String(localized: "Experiments & Setup"), [
                .init(String(localized: "Experimental Features"), "flask", value: SettingsFormRow.onOff(experiments.snapshot.masterEnabled), .link(.experiments)),
                .init(String(localized: "Setup Wizard"), "wand.and.stars", .link(.wizard)),
                .init(String(localized: "Settings Backup & Restore"), "arrow.up.arrow.down.circle", .link(.backup)),
            ]),
            .init(String(localized: "About"), [
                .init(String(localized: "About"), "info.circle", value: AppBuildInfo.current.version, .link(.about)),
            ]),
        ]
    }
}
