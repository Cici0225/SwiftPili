import SwiftUI

/// Lets the phone shell put History / Favourites / Watch Later (and friends)
/// directly on the bottom bar. iPad keeps the sidebar, so the screen stays reachable
/// there but the shortcuts are only rendered on the compact tab bar.
struct BottomBarCustomizationView: View {
    private var store: BottomBarShortcuts { BottomBarShortcuts.shared }

    var body: some View {
        List {
            Section {
                ForEach(BottomBarShortcuts.candidates) { row in
                    Button {
                        store.toggle(row)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: row.systemImage)
                                .frame(width: 24)
                                .foregroundStyle(Color.biliAccent)
                            Text(LocalizedStringKey(row.titleKey))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 0)
                            if store.contains(row) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.biliAccent)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.canSelect(row))
                    .opacity(store.canSelect(row) ? 1 : 0.45)
                }
            } header: {
                Text("Shortcuts")
            } footer: {
                Text("Up to \(BottomBarShortcuts.maxCount) shortcuts can sit on the bottom bar, after Home, Moments and Live and before Mine.")
            }

            if !store.selectedRows.isEmpty {
                Section {
                    ForEach(store.selectedRows) { row in
                        Label {
                            Text(LocalizedStringKey(row.titleKey))
                        } icon: {
                            Image(systemName: row.systemImage)
                                .foregroundStyle(Color.biliAccent)
                        }
                    }
                    .onMove { store.move(from: $0, to: $1) }
                    .onDelete { store.remove(at: $0) }
                } header: {
                    Text("Bottom Bar Order")
                } footer: {
                    Text("Drag to reorder. Swipe or tap the minus button to remove a shortcut.")
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .readableFormWidth(.ambientBrowse)
        .accentContentBoundary()
        .navigationTitle("Bottom Bar Shortcuts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.selectedRows.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Reset") { store.reset() }
                }
            }
        }
    }
}
