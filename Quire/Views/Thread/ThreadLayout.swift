import UIKit

/// The thread's layout: one column, each message as tall as it last measured (a guess from its
/// words until then), one under another. Every frame comes from one running sum and every cell
/// clips to its frame, so one message can never be drawn over another, whatever happens inside one.
final class ThreadLayout: UICollectionViewLayout {
    weak var controller: ThreadViewController?
    /// Space above the first row and below the last, inside the content.
    var edge: CGFloat = 0

    private(set) var width: CGFloat = 0
    private var indexById: [String: Int] = [:]
    private var ys: [CGFloat] = []
    private var hs: [CGFloat] = []
    private var ids: [String] = []
    private var contentHeight: CGFloat = 0
    /// Rows being inserted by the update under way: only these rise into place.
    private var inserted: Set<IndexPath> = []

    override func prepare() {
        super.prepare()
        guard let cv = collectionView, let controller else { return }
        width = cv.bounds.width
        // The count is the collection view's own, never a copy of it: no row past it is placed.
        let n = cv.numberOfSections > 0 ? cv.numberOfItems(inSection: 0) : 0
        ids.removeAll(keepingCapacity: true)
        ys.removeAll(keepingCapacity: true)
        hs.removeAll(keepingCapacity: true)
        indexById.removeAll(keepingCapacity: true)
        var y = edge
        for i in 0..<n {
            let id = controller.itemId(at: i) ?? "#\(i)"
            let h = controller.height(for: id, width: width)
            ids.append(id)
            ys.append(y)
            hs.append(h)
            if indexById[id] == nil { indexById[id] = i }
            y += h
        }
        contentHeight = n > 0 ? y + edge : 0
    }

    override var collectionViewContentSize: CGSize { CGSize(width: width, height: contentHeight) }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        var out: [UICollectionViewLayoutAttributes] = []
        var i = firstIndex(endingBelow: rect.minY)
        while i < ys.count, ys[i] < rect.maxY {
            out.append(attributes(at: i))
            i += 1
        }
        return out
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard indexPath.section == 0, indexPath.item >= 0, indexPath.item < ys.count else { return nil }
        return attributes(at: indexPath.item)
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard newBounds.width != width else { return false }
        // Asked before anything is laid out at the new width: what's being read is noted now,
        // from the frames at the old one.
        controller?.widthWillChange()
        return true
    }

    // MARK: Self-sizing

    /// A row measured as it's shown (MessageCell.preferredLayoutAttributesFitting).
    override func shouldInvalidateLayout(forPreferredLayoutAttributes preferred: UICollectionViewLayoutAttributes,
                                         withOriginalAttributes original: UICollectionViewLayoutAttributes) -> Bool {
        let i = original.indexPath.item
        guard original.representedElementCategory == .cell, original.indexPath.section == 0,
              i >= 0, i < hs.count else { return false }
        return abs(preferred.size.height - hs[i]) >= 0.5
    }

    override func invalidationContext(forPreferredLayoutAttributes preferred: UICollectionViewLayoutAttributes,
                                      withOriginalAttributes original: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original)
        let i = original.indexPath.item
        // What you're reading is kept still in the same pass, so a row coming in at the top never
        // pushes the screen for even one frame.
        if i >= 0, i < ids.count,
           let shift = controller?.record(ids[i], height: preferred.size.height, at: i, reported: false),
           shift != 0 {
            context.contentOffsetAdjustment = CGPoint(x: 0, y: shift)
        }
        return context
    }

    override func targetContentOffset(forProposedContentOffset proposed: CGPoint) -> CGPoint {
        guard let controller, controller.isFollowing else { return proposed }
        return CGPoint(x: 0, y: controller.bottomOffset)
    }

    // MARK: Updates

    override func prepare(forCollectionViewUpdates updateItems: [UICollectionViewUpdateItem]) {
        super.prepare(forCollectionViewUpdates: updateItems)
        inserted = Set(updateItems.compactMap { $0.updateAction == .insert ? $0.indexPathAfterUpdate : nil })
    }

    override func finalizeCollectionViewUpdates() {
        super.finalizeCollectionViewUpdates()
        inserted.removeAll()
    }

    /// A message just sent rises into place; anything else coming into view is simply there.
    override func initialLayoutAttributesForAppearingItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard let end = layoutAttributesForItem(at: indexPath) else { return nil }
        guard inserted.contains(indexPath), let start = end.copy() as? UICollectionViewLayoutAttributes else { return end }
        start.alpha = 0
        start.transform = CGAffineTransform(translationX: 0, y: 8)
        return start
    }

    // MARK: Between passes

    var height: CGFloat { contentHeight }
    var count: Int { ys.count }
    func index(of id: String) -> Int? { indexById[id] }
    func id(at i: Int) -> String? { i >= 0 && i < ids.count ? ids[i] : nil }
    func frame(at i: Int) -> CGRect? {
        i >= 0 && i < ys.count ? CGRect(x: 0, y: ys[i], width: width, height: hs[i]) : nil
    }

    /// A row's new height, applied at once: the rows under it move now, so another report before
    /// the next pass is judged against where things really are, and nothing is counted twice.
    func setHeight(_ h: CGFloat, at i: Int) {
        guard i >= 0, i < hs.count else { return }
        let d = h - hs[i]
        guard d != 0 else { return }
        hs[i] = h
        var j = i + 1
        while j < ys.count {
            ys[j] += d
            j += 1
        }
        contentHeight += d
    }

    private func attributes(at i: Int) -> UICollectionViewLayoutAttributes {
        let a = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: i, section: 0))
        a.frame = CGRect(x: 0, y: ys[i], width: width, height: hs[i])
        return a
    }

    /// The first row whose bottom is below `y` (a binary search over the running sum).
    private func firstIndex(endingBelow y: CGFloat) -> Int {
        var lo = 0, hi = ys.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if ys[mid] + hs[mid] <= y { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
