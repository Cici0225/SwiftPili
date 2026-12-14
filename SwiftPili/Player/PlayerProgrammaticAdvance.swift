import Foundation

/// Marks the short window in which an end-of-playback auto-advance loads the next item.
///
/// The "auto-play when opening a video" preference must only hold the *first* item of a
/// user-opened video paused. Programmatic continuations (end-of-playback auto-advance and
/// the next-episode hand-off) are not user opens, so they keep playing.
@MainActor
enum PlayerProgrammaticAdvance {
    private static var deadline: Date = .distantPast

    static func begin(seconds: TimeInterval = 8) {
        deadline = Date().addingTimeInterval(seconds)
    }

    static var isActive: Bool { Date() < deadline }
}