import Foundation
import Observation

@MainActor
@Observable
final class LiveDanmakuDraftModel {
    var text = ""
    private(set) var isSending = false
    @ObservationIgnored private(set) var sendTask: Task<Void, Never>?

    var canSend: Bool { !isSending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func cancelSend() {
        sendTask?.cancel()
        sendTask = nil
        isSending = false
    }

    func send(
        roomID: Int,
        viewModel: LiveRoomViewModel,
        keepFocus: Bool = true,
        dismissFocus: () -> Void = {}
    ) {
        let session = AuthManager.shared.sessionGeneration
        send(keepFocus: keepFocus, dismissFocus: dismissFocus) { message in
            guard AuthManager.shared.sessionGeneration == session, AuthManager.shared.isLoggedIn else { return }
            await viewModel.sendDanmaku(roomID: roomID, message: message)
        }
    }

    func send(keepFocus: Bool = true, dismissFocus: () -> Void = {},
              deliver: @escaping @MainActor (String) async -> Void) {
        guard canSend else { return }
        let submitted = text
        isSending = true
        if !keepFocus {
            dismissFocus()
        }
        sendTask = Task {
            guard !Task.isCancelled else { return }
            await deliver(submitted.trimmingCharacters(in: .whitespacesAndNewlines))
            // A cancelled request may finish after the next send has started.
            guard !Task.isCancelled else { return }
            isSending = false
            sendTask = nil
            if text == submitted { text = "" }
        }
    }
}

enum LiveDanmakuInputBar {
    enum Style {
        case standard
        case immersive
        case floating
    }
}
