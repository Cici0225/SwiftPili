import SwiftUI

/// Lets the phone shell put History / Favourites / Watch Later (and friends)
/// directly on the bottom bar. iPad keeps the sidebar, so the screen stays reachable
/// there but the shortcuts are only rendered on the compact tab bar.
struct BottomBarCustomizationView: View {
    private var store: BottomBarShortcuts { BottomBarShortcuts.shared }
    private var accent: Color { .biliAccent }

    var body: some View {
        List {
            Group {
                candidatesSection
                if !store.selectedRows.isEmpty {
                    orderSection
                }
            }
            .listRowBackground(AppFill.card)
        }
        .readableFormWidth(.ambientBrowse)
        .accentContentBoundary()
        .navigationTitle(Text("Bottom Bar Shortcuts", comment: "Bottom bar shortcut customization nav title"))
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.editMode, .constant(.active))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.reset()
                } label: {
                    Text("Reset", comment: "Reset bottom bar shortcuts to default")
                }
                .tint(accent)
                .disabled(store.selectedRows.isEmpty)
            }
        }
    }

    private var candidatesSection: some View {
        Section {
            ForEach(BottomBarShortcuts.candidates) { row in
                Button {
                    store.toggle(row)
                } label: {
                    HStack(spacing: 12) {
                        Label {
                            Text(LocalizedStringKey(row.titleKey))
                                .foregroundStyle(.primary)
                        } icon: {
                            SettingsIcon(symbol: row.systemImage)
                        }
                        Spacer(minLength: 0)
                        if store.contains(row) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(accent)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(!store.canSelect(row))
                .opacity(store.canSelect(row) ? 1 : 0.45)
            }
        } header: {
            Text("Shortcuts", comment: "Section header listing bottom bar shortcut candidates")
        } footer: {
            Text(
                "Up to \(BottomBarShortcuts.maxCount) shortcuts can appear on the iPhone bottom bar, right after Live.",
                comment: "Footer explaining how many bottom bar shortcuts can be enabled"
            )
        }
    }

    private var orderSection: some View {
        Section {
            ForEach(store.selectedRows) { row in
                Label {
                    Text(LocalizedStringKey(row.titleKey))
                } icon: {
                    SettingsIcon(symbol: row.systemImage)
                }
            }
            .onMove { store.move(from: $0, to: $1) }
            .onDelete { store.remove(at: $0) }
        } header: {
            Text("Bottom Bar Order", comment: "Section header for ordering enabled bottom bar shortcuts")
        } footer: {
            Text(
                "Drag to reorder. Swipe or tap the minus button to remove a shortcut.",
                comment: "Footer explaining how to reorder or remove bottom bar shortcuts"
            )
        }
    }
}