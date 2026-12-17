import Foundation

/// Parsed once per changed row, independently of cell reuse and viewport changes.
@MainActor
struct ChatMessageRow {
    let row: ChatViewModel.DisplayRow
    let payload: ChatMessagePayload
    let timestampChip: String?

    private static let chipFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    init(_ row: ChatViewModel.DisplayRow, reusing cached: Self? = nil) {
        self.row = row
        if let cached {
            payload = cached.payload
            timestampChip = cached.timestampChip
            return
        }
        payload = BiliIMMessageParser.parse(msgType: row.message.msgType, rawContent: row.message.content)
        if let timestamp = row.message.timestamp, timestamp - (row.previousTimestamp ?? 0) > 300 {
            timestampChip = Self.chipFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
        } else {
            timestampChip = nil
        }
    }

    var isSystemNotice: Bool {
        if case .systemNotice = payload { return true }
        return false
    }

    var previewURL: URL? {
        switch payload {
        case .image(let raw), .sticker(let raw, _):
            guard let url = URL(string: raw.httpsURL), url.scheme == "https", url.host != nil else { return nil }
            return url
        default: return nil
        }
    }
}
