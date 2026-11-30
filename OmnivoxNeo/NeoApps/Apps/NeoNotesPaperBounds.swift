#if os(iOS)
import Foundation
import PencilKit
import UIKit

/// Paged paper has explicit world bounds; a borderless notebook supplies nil.
/// Only page geometry is stored here, never a second copy of the notebook ink.
nonisolated struct NNPaperBounds: Equatable, Sendable {
    var size: CGSize
    var pageCount: Int

    var count: Int { min(2_000, max(1, pageCount)) }

    func pageRect(_ index: Int) -> CGRect {
        CGRect(x: -size.width / 2, y: -size.height / 2 + CGFloat(index) * (size.height + 32),
               width: size.width, height: size.height)
    }

    func screenRects(origin: CGPoint, scale: CGFloat, canvasSize: CGSize) -> [CGRect] {
        guard scale.isFinite, scale > 0, size.width > 0, size.height > 0 else { return [] }
        let viewport = CGRect(origin: .zero, size: canvasSize).insetBy(dx: -1, dy: -1)
        return (0..<count).compactMap { index in
            let world = pageRect(index)
            let rect = CGRect(x: (world.minX - origin.x) * scale + canvasSize.width / 2,
                              y: (world.minY - origin.y) * scale + canvasSize.height / 2,
                              width: world.width * scale, height: world.height * scale)
            return rect.intersects(viewport) ? rect : nil
        }
    }

    func pageCountAfterWriting(newInkBounds: [CGRect]) -> Int {
        guard count < 2_000, newInkBounds.contains(where: { $0.intersects(pageRect(count - 1)) }) else { return count }
        return count + 1
    }

    @MainActor
    static func path(rects: [CGRect]) -> UIBezierPath {
        let path = UIBezierPath()
        for rect in rects where !rect.isNull && !rect.isEmpty { path.append(UIBezierPath(rect: rect)) }
        return path
    }

    /// Keep the original stroke metadata and eraser mask, but retain only path
    /// fragments that fall on real paper. Out-of-page/gap portions are not saved
    /// as hidden new ink that could reappear in an export or after a layout edit.
    @MainActor
    static func clipped(_ stroke: PKStroke, to rects: [CGRect]) -> [PKStroke] {
        guard rects.contains(where: { $0.intersects(stroke.renderBounds) }) else { return [] }
        if rects.contains(where: { $0.contains(stroke.renderBounds) }) { return [stroke] }
        var inverse = stroke.transform.inverted()
        guard inverse.a.isFinite, inverse.b.isFinite, inverse.c.isFinite, inverse.d.isFinite,
              let paperMask = path(rects: rects).cgPath.copy(using: &inverse) else { return [] }
        let mask = stroke.mask.map { $0.cgPath.intersection(paperMask) } ?? paperMask
        var masked = stroke
        masked.mask = UIBezierPath(cgPath: mask)
        guard stroke.path.count > 0 else { return [] }
        // Query in the mask's documented pre-transform coordinates. Some
        // PencilKit runtimes include the stroke transform when calculating
        // maskedPathRanges; leaving it attached offsets/scales the crop twice.
        var localMasked = masked
        localMasked.transform = .identity
        let maximum = CGFloat(stroke.path.count - 1)
        return localMasked.maskedPathRanges.compactMap { range in
            let lower = max(0, range.lowerBound), upper = min(maximum, range.upperBound)
            guard lower <= upper else { return nil }
            let points = Array(stroke.path.interpolatedPoints(in: lower...upper, by: .parametricStep(0.5)))
            guard !points.isEmpty else { return nil }
            var fragment = masked
            fragment.path = PKStrokePath(controlPoints: points, creationDate: stroke.path.creationDate)
            return fragment
        }
    }
}
#endif
