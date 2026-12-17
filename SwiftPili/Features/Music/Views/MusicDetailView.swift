@MainActor
enum MusicRoutePage {
    static func make(_ input: NativeRouteInput, destination: MusicDestination) -> NativeRoutePage {
        let controller = MusicDetailPageController(destination: destination, coordinator: input.coordinator)
        return NativeRoutePage(controller) { page, input in
            guard case let .music(value) = input.destination else { return }
            page.update(destination: value, covers: input.covers, onNavigateAway: nil)
        }
    }
}
