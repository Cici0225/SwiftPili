import Foundation

enum CommentVideoTitleChip {
    static func canonicalURL(for id: VideoID) -> URL? {
        switch id {
        case .bvid(let bvid): URL(string: "https://www.bilibili.com/video/\(bvid)")
        case .aid(let aid): URL(string: "https://www.bilibili.com/video/av\(aid)")
        }
    }
}
