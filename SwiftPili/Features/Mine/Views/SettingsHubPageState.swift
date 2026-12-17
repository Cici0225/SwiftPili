import Foundation

enum SettingsHubDestination: Hashable {
    case quality
    case category(SettingsCategory)
}

struct SettingsHubExperimentState {
    let snapshot: ExperimentalSettingsSnapshot
    let storageError: String?

    var canEdit: Bool { storageError == nil }
    var canEditProbe: Bool { canEdit && snapshot.masterEnabled }
    var probeGranted: Bool { snapshot.grants[.http2Probe] == true }

    #if DEBUG
    var canEditEngine: Bool { canEdit && snapshot.isAllowed(.diagnostics) }
    #endif
}

struct SettingsHubPageState {
    enum Row: Hashable {
        case appearance
        case quality
        case clearCache
        case category(SettingsCategory)
        case result(SettingsSearchEntry)

        var destination: SettingsHubDestination? {
            switch self {
            case .appearance, .clearCache: nil
            case .quality: .quality
            case .category(let category): .category(category)
            case .result(let entry): .category(entry.category)
            }
        }
    }

    struct Section {
        let title: String
        let rows: [Row]
    }

    private static let mainSections = [
        Section(title: String(localized: "Quick Settings"), rows: [.appearance, .quality, .clearCache]),
        Section(title: String(localized: "All Settings"), rows: SettingsCategory.allCases.map(Row.category)),
    ]

    private(set) var query = ""
    private(set) var sections = mainSections

    mutating func search(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query != trimmed else { return }
        query = trimmed
        guard !query.isEmpty else {
            sections = Self.mainSections
            return
        }
        let rows = SettingsSearchCatalog.search(query).map(Row.result)
        sections = rows.isEmpty ? [] : [Section(title: String(localized: "Matching Settings"), rows: rows)]
    }
}
