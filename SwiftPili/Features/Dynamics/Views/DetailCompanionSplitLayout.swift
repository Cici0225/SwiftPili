import SwiftUI
import UIKit

/// The inline list and the companion panel have different headers and cell heights.
/// A stable row key and the fraction already read survive both changes.
@MainActor
struct DetailReadingAnchor {
    let key: CommentFeedCellKey
    let fraction: CGFloat

    static func capture(_ list: UICollectionView, pinnedHeight: CGFloat = 0,
                        keyAt: (IndexPath) -> CommentFeedCellKey?) -> Self? {
        let top = list.contentOffset.y + list.adjustedContentInset.top
        guard top > 1 else { return nil }
        for path in list.indexPathsForVisibleItems.sorted() {
            guard let frame = list.layoutAttributesForItem(at: path)?.frame,
                  frame.height > 0, let key = keyAt(path) else { continue }
            let start = top + (isComment(key) ? pinnedHeight : 0)
            guard frame.maxY > start else { continue }
            return Self(key: key, fraction: max(0, (start - frame.minY) / frame.height))
        }
        return nil
    }

    private static func isComment(_ key: CommentFeedCellKey) -> Bool {
        if case .item = key { return true }
        return false
    }

    func restore(in list: UICollectionView, at path: IndexPath?, pinnedHeight: CGFloat = 0) {
        guard let path, !list.isTracking, list.bounds.height > 0,
              path.section < list.numberOfSections, path.item < list.numberOfItems(inSection: path.section)
        else { return }
        UIView.performWithoutAnimation {
            list.scrollToItem(at: path, at: .top, animated: false)
            list.layoutIfNeeded()
            guard let frame = list.layoutAttributesForItem(at: path)?.frame else { return }
            let top = -list.adjustedContentInset.top
            let bottom = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
            let offset = frame.minY + frame.height * fraction + top - (Self.isComment(key) ? pinnedHeight : 0)
            list.contentOffset.y = max(top, min(bottom, offset))
        }
    }
}

extension UIKitCommentFeedViewController {
    func captureDetailAnchor() -> DetailReadingAnchor? {
        DetailReadingAnchor.capture(collectionView) { path in
            guard let key = dataSource?.itemIdentifier(for: path) else { return nil }
            switch key {
            case .header, .item: return key
            case .footer, .skeleton: return nil
            }
        }
    }

    func restoreDetailAnchor(_ anchor: DetailReadingAnchor) {
        view.layoutIfNeeded()
        anchor.restore(in: collectionView, at: dataSource?.indexPath(for: anchor.key))
    }
}

enum DetailCompanionSplitLayout<Primary, Companion> {
    static func companionWidth(containerWidth: CGFloat) -> CGFloat {
        MomentDetailSplitLayout.panelWidth(containerWidth)
    }

    static func primaryContentWidth(containerWidth: CGFloat, showsCompanion: Bool = true) -> CGFloat {
        let companionReserved = showsCompanion
            ? companionWidth(containerWidth: containerWidth) + DetailStageLayout.outerMargin
            : 0
        let column = containerWidth - companionReserved - MomentDetailSplitLayout.primaryInset * 2
        return max(0, min(column, ReadableWidth.feed))
    }
}

extension View {
    func detailContainerSize(_ update: @escaping (CGSize) -> Void) -> some View {
        onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
            update(size)
        }
    }
}
