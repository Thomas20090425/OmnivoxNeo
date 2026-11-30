#if os(iOS)
import Foundation
import PencilKit
import UIKit

@MainActor
enum NNInkEquationRegions {
    struct Region {
        var strokes: [PKStroke]
        var bounds: CGRect
    }

    static func marks(_ strokes: [PKStroke]) -> [NNInkMathMark] {
        strokes.enumerated().map { index, stroke in
            let count = stroke.path.count
            var bounds = CGRect.null
            if count > 1 {
                for i in stride(from: 0, to: count, by: max(1, count / 128)) {
                    let p = stroke.path[i].location.applying(stroke.transform)
                    bounds = bounds.union(CGRect(x: p.x, y: p.y, width: 0.000001, height: 0.000001))
                }
                let last = stroke.path[count - 1].location.applying(stroke.transform)
                bounds = bounds.union(CGRect(x: last.x, y: last.y, width: 0.000001, height: 0.000001))
            }
            let horizontal = count > 1 && !bounds.isNull && bounds.width > 0.00001 && bounds.height <= bounds.width * 0.45
            return NNInkMathMark(bounds: stroke.renderBounds, horizontal: horizontal, index: index)
        }
    }

    /// Start at actual equals signs, rather than letting a tall crossing doodle
    /// establish the height of an entire OCR row. Geometry uses viewport points.
    static func regions(_ strokes: [PKStroke]) -> [Region] {
        let all = marks(strokes)
        let signs = NNInkEqualsGeometry.matches(all)
        var usedPairs: Set<String> = []
        var result: [Region] = []
        for sign in signs.prefix(64) {
            let pair = "\(min(sign.first, sign.second))-\(max(sign.first, sign.second))"
            guard usedPairs.insert(pair).inserted else { continue }
            let signBounds = sign.bounds
            let heightLimit = max(signBounds.width * 3.5, signBounds.height * 4)
            let candidates = all.filter { mark in
                mark.index != sign.first && mark.index != sign.second &&
                mark.bounds.height <= heightLimit && mark.bounds.width <= heightLimit * 6 &&
                abs(mark.bounds.midY - signBounds.midY) <= max(signBounds.height * 1.3, mark.bounds.height * 0.7)
            }
            let left = candidates.filter { $0.bounds.midX < signBounds.minX }
                .sorted { $0.bounds.maxX > $1.bounds.maxX }
            var indices = Set([sign.first, sign.second])
            var edge = signBounds.minX
            for mark in left {
                let gap = max(signBounds.width * 2.5, mark.bounds.height * 1.2)
                guard edge - mark.bounds.maxX <= gap else { break }
                indices.insert(mark.index)
                edge = min(edge, mark.bounds.minX)
            }
            guard indices.count > 2 else { continue }
            if !sign.trailing {
                var rightEdge = signBounds.maxX
                for mark in candidates.filter({ $0.bounds.midX > signBounds.maxX }).sorted(by: { $0.bounds.minX < $1.bounds.minX }) {
                    guard mark.bounds.minX - rightEdge <= max(signBounds.width * 2.5, mark.bounds.height * 1.2) else { break }
                    indices.insert(mark.index)
                    rightEdge = max(rightEdge, mark.bounds.maxX)
                }
            }
            let selected = strokes.enumerated().filter { indices.contains($0.offset) }.map(\.element)
            let bounds = selected.reduce(CGRect.null) { $0.union($1.renderBounds) }
            // Different bar pairings of the same equals should not duplicate
            // answers. Keep the first region established by that local ink.
            if !result.contains(where: { $0.bounds.intersection(bounds).width > min($0.bounds.width, bounds.width) * 0.8 && abs($0.bounds.midY - bounds.midY) < min($0.bounds.height, bounds.height) * 0.5 }) {
                result.append(Region(strokes: selected, bounds: bounds))
            }
        }
        return result
    }
}

enum NNMathOCRSource {
    nonisolated static func normalized(_ text: String) -> String {
        // In handwritten numeric products OCR commonly emits ASCII x/X. Keep
        // names such as x, x3, and assignments intact outside numeric factors.
        let pattern = #"(?<=[0-9)])\s*[xX]\s*(?=[0-9(])"#
        return text.replacingOccurrences(of: pattern, with: "×", options: .regularExpression)
            .replacingOccurrences(of: "−", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
