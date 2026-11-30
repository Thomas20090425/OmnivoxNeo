import Foundation
import UIKit
import PencilKit
import SwiftUI

@MainActor
enum NeoNotesPaperChecks {
    static func run() throws -> String {
        var count = 0
        func expect(_ value: Bool, _ message: String) throws {
            guard value else { throw NSError(domain: "NeoNotesPaperChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
            count += 1
        }
        func stroke(_ a: CGPoint, _ b: CGPoint) -> PKStroke {
            let points = (0...20).map { index in
                let t = CGFloat(index) / 20
                return PKStrokePoint(location: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t),
                                     timeOffset: Double(index) * 0.01, size: CGSize(width: 3, height: 3),
                                     opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        }
        func pointsStayOnPaper(_ fragments: [PKStroke], rects: [CGRect]) -> Bool {
            fragments.allSatisfy { fragment in
                fragment.path.allSatisfy { point in
                    let point = point.location.applying(fragment.transform)
                    return rects.contains { $0.insetBy(dx: -0.01, dy: -0.01).contains(point) }
                }
            }
        }

        let first = NNPaperBounds(size: CGSize(width: 100, height: 100), pageCount: 1)
        let firstRect = first.pageRect(0)
        try expect(firstRect == CGRect(x: -50, y: -50, width: 100, height: 100), "paper matches section coordinate system")
        try expect(first.pageCountAfterWriting(newInkBounds: []) == 1, "empty publication does not append")
        try expect(first.pageCountAfterWriting(newInkBounds: [CGRect(x: 70, y: 0, width: 10, height: 10)]) == 1, "off-paper input does not append")
        try expect(first.pageCountAfterWriting(newInkBounds: [CGRect(x: 0, y: 0, width: 10, height: 10)]) == 2, "first writing appends one blank page")
        let two = NNPaperBounds(size: first.size, pageCount: 2)
        try expect(two.pageCountAfterWriting(newInkBounds: [CGRect(x: 0, y: 0, width: 10, height: 10)]) == 2, "writing earlier page does not append again")
        try expect(two.pageCountAfterWriting(newInkBounds: [CGRect(x: 0, y: 100, width: 10, height: 10)]) == 3, "writing trailing page appends one new page")
        let limit = NNPaperBounds(size: first.size, pageCount: 2_000)
        try expect(limit.pageCountAfterWriting(newInkBounds: [limit.pageRect(1_999)]) == 2_000, "page cap is retained")

        let inside = stroke(CGPoint(x: -20, y: 0), CGPoint(x: 20, y: 0))
        let insideClip = NNPaperBounds.clipped(inside, to: [firstRect])
        try expect(insideClip.count == 1 && insideClip[0].path.count == inside.path.count && insideClip[0].randomSeed == inside.randomSeed && insideClip[0].mask == nil,
                   "contained strokes retain original metadata (bounds \(inside.renderBounds), count \(insideClip.count))")
        let outside = stroke(CGPoint(x: -80, y: -20), CGPoint(x: -80, y: 20))
        try expect(NNPaperBounds.clipped(outside, to: [firstRect]).isEmpty, "outside strokes are rejected")
        let crossing = stroke(CGPoint(x: -80, y: 0), CGPoint(x: 80, y: 0))
        let clipped = NNPaperBounds.clipped(crossing, to: [firstRect])
        try expect(!clipped.isEmpty, "crossing stroke keeps its paper portion")
        try expect(pointsStayOnPaper(clipped, rects: [firstRect]), "crossing stroke stores no outside centerline")
        let rects = [two.pageRect(0), two.pageRect(1)]
        let spanning = stroke(CGPoint(x: 0, y: -80), CGPoint(x: 0, y: 210))
        let split = NNPaperBounds.clipped(spanning, to: rects)
        try expect(split.count == 2, "a page gap splits a crossing stroke")
        try expect(pointsStayOnPaper(split, rects: rects), "page gap contains no persisted path")

        let transform = CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: 100, ty: 50)
        let moved = PKDrawing(strokes: [crossing]).transformed(using: transform).strokes[0]
        let movedRects = [firstRect.applying(transform)]
        let movedClip = NNPaperBounds.clipped(moved, to: movedRects)
        try expect(!movedClip.isEmpty && pointsStayOnPaper(movedClip, rects: movedRects), "clipping works after zoom and translation")

        var erased = crossing
        erased.mask = UIBezierPath(rect: CGRect(x: -100, y: -100, width: 100, height: 200))
        let erasedClip = NNPaperBounds.clipped(erased, to: [firstRect])
        try expect(!erasedClip.isEmpty && pointsStayOnPaper(erasedClip, rects: [CGRect(x: -50, y: -50, width: 50, height: 100)]), "clipping preserves a preexisting eraser mask")
        return "PASS: \(count) paper bounds, stroke clipping, page gap, and trailing blank-page checks"
    }
}

@main
struct NeoNotesPaperProbeApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Paper Probe").task {
                let result: String
                do { result = try NeoNotesPaperChecks.run() }
                catch { result = "FAIL: " + error.localizedDescription }
                try? result.write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            }
        }
    }
}
