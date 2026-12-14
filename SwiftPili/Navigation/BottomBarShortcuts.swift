import Foundation
import SwiftUI
import Observation

/// User-configurable shortcut tabs that the phone shell appends to the bottom bar
/// (history, favourites, watch later, …). Empty by default so the stock bar is unchanged.
@Observable
@MainActor
final class BottomBarShortcuts {
    static let shared = BottomBarShortcuts()

    static let storageKey = "root.bottomBar.shortcutIDs"
    /// Keep the phone tab bar legible: three extra entries on top of the built-in tabs.
    static let maxCount = 3

    static var candidates: [SidebarDestination] { SidebarDestination.myContent }

    private(set) var selectedIDs: [String]

    private init() {
        let stored = UserDefaults.standard.stringArray(forKey: Self.storageKey) ?? []
        let known = Set(SidebarDestination.myContent.map(\.id))
        selectedIDs = Array(stored.filter { known.contains($0) }.prefix(Self.maxCount))
    }

    var selectedRows: [SidebarDestination] {
        selectedIDs.compactMap { id in SidebarDestination.myContent.first { $0.id == id } }
    }

    func contains(_ row: SidebarDestination) -> Bool {
        selectedIDs.contains(row.id)
    }

    func canSelect(_ row: SidebarDestination) -> Bool {
        selectedIDs.contains(row.id) || selectedIDs.count < Self.maxCount
    }

    func toggle(_ row: SidebarDestination) {
        if selectedIDs.contains(row.id) {
            selectedIDs.removeAll { $0 == row.id }
        } else if selectedIDs.count < Self.maxCount {
            selectedIDs.append(row.id)
        }
        persist()
    }

    /// Explicit on/off entry point used by the switch-style rows, so the same
    /// screen can both add and remove a shortcut.
    func setSelected(_ row: SidebarDestination, _ isOn: Bool) {
        if isOn {
            guard !selectedIDs.contains(row.id), selectedIDs.count < Self.maxCount else { return }
            selectedIDs.append(row.id)
        } else {
            selectedIDs.removeAll { $0 == row.id }
        }
        persist()
    }

    func remove(at offsets: IndexSet) {
        selectedIDs.remove(atOffsets: offsets)
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        selectedIDs.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    func reset() {
        selectedIDs = []
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(selectedIDs, forKey: Self.storageKey)
    }
}
