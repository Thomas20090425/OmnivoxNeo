#if os(iOS)
import PencilKit
import UIKit

/// A narrow, deterministic fallback for simple 0/1 arithmetic when general
/// text OCR rejects isolated mathematical strokes. It never invents other
/// digits or variables. The interpreted expression remains editable metadata.
@MainActor
enum NNInkArithmetic {
    static func expression(from strokes: [PKStroke]) -> String? {
        guard !strokes.isEmpty, strokes.count <= 64 else { return nil }
        let ordered = strokes.sorted { bounds($0).minX < bounds($1).minX }
        var groups: [[PKStroke]] = []
        for stroke in ordered {
            if let previous = groups.last,
               bounds(stroke).minX <= previous.reduce(CGRect.null, { $0.union(bounds($1)) }).maxX {
                groups[groups.count - 1].append(stroke)
            } else { groups.append([stroke]) }
        }
        let symbols = groups.compactMap(symbol)
        guard symbols.count == groups.count else { return nil }
        let source = symbols.joined()
        guard source.contains(where: { $0.isNumber }), (try? NNMathEngine.evaluate(source)) != nil else { return nil }
        return source
    }

    private static func points(_ stroke: PKStroke) -> [CGPoint] {
        guard stroke.path.count > 1 else { return [] }
        let step = max(1, stroke.path.count / 64)
        var points = stride(from: 0, to: stroke.path.count, by: step).map {
            stroke.path[$0].location.applying(stroke.transform)
        }
        points.append(stroke.path[stroke.path.count - 1].location.applying(stroke.transform))
        return points
    }

    private static func straight(_ points: [CGPoint]) -> Bool {
        guard let first = points.first, let last = points.last else { return false }
        let dx = last.x - first.x, dy = last.y - first.y
        let length = hypot(dx, dy)
        guard length > 0.01 else { return false }
        return points.allSatisfy {
            abs(dy * ($0.x - first.x) - dx * ($0.y - first.y)) / length <= length * 0.12
        }
    }

    private static func bounds(_ stroke: PKStroke) -> CGRect {
        let path = points(stroke)
        guard let first = path.first else { return .null }
        let minX = path.reduce(first.x) { min($0, $1.x) }
        let maxX = path.reduce(first.x) { max($0, $1.x) }
        let minY = path.reduce(first.y) { min($0, $1.y) }
        let maxY = path.reduce(first.y) { max($0, $1.y) }
        // Ink's rendered thickness is independent of projected path size on
        // some PencilKit transforms. Centerline geometry stays scale-invariant.
        let epsilon = max(0.000001, max(maxX - minX, maxY - minY) * 0.02)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .insetBy(dx: -epsilon, dy: -epsilon)
    }

    private static func symbol(_ group: [PKStroke]) -> String? {
        let paths = group.map(points)
        if group.count == 1, let path = paths.first, let first = path.first, let last = path.last {
            let dx = abs(last.x - first.x), dy = abs(last.y - first.y)
            if straight(path) {
                if dy > 0.01, dx <= dy * 0.30 { return "1" }
                if dx > 0.01, dy <= dx * 0.20 { return "-" }
                if min(dx, dy) > max(dx, dy) * 0.4 { return "/" }
            }
            let bounds = bounds(group[0])
            let length = zip(path, path.dropFirst()).reduce(CGFloat.zero) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
            if path.count >= 8, bounds.width > bounds.height * 0.4, bounds.width < bounds.height * 1.4,
               hypot(last.x - first.x, last.y - first.y) < max(bounds.width, bounds.height) * 0.3,
               length > max(bounds.width, bounds.height) * 2.2 { return "0" }
        }
        if group.count == 2, paths.allSatisfy(straight) {
            let a = bounds(group[0]), b = bounds(group[1])
            guard a.intersects(b), abs(a.midX - b.midX) < max(a.width, b.width) * 0.25,
                  abs(a.midY - b.midY) < max(a.height, b.height) * 0.25 else { return nil }
            let horizontalA = a.width > a.height * 3, horizontalB = b.width > b.height * 3
            let verticalA = a.height > a.width * 3, verticalB = b.height > b.width * 3
            if (horizontalA && verticalB) || (horizontalB && verticalA) { return "+" }
            if let af = paths[0].first, let al = paths[0].last,
               let bf = paths[1].first, let bl = paths[1].last,
               (al.x - af.x) * (al.y - af.y) * (bl.x - bf.x) * (bl.y - bf.y) < 0,
               min(a.width, a.height) > max(a.width, a.height) * 0.4,
               min(b.width, b.height) > max(b.width, b.height) * 0.4 { return "*" }
        }
        return nil
    }
}
#endif
