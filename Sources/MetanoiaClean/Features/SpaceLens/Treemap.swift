import Foundation
import CoreGraphics

/// Squarified treemap layout (Bruls, Huizing, van Wijk).
enum Treemap {
    /// Returns one rect per input value (same order). Non-positive values get `.zero`.
    /// Rects tile `rect` exactly (up to floating point), with areas proportional to values.
    static func layout(values: [Double], in rect: CGRect) -> [CGRect] {
        var result = [CGRect](repeating: .zero, count: values.count)
        let order = values.indices.filter { values[$0] > 0 }.sorted { values[$0] > values[$1] }
        let total = order.reduce(0.0) { $0 + values[$1] }
        guard total > 0, rect.width > 0, rect.height > 0 else { return result }
        let scale = Double(rect.width * rect.height) / total
        let areas = order.map { values[$0] * scale }

        var remaining = rect
        var start = 0
        while start < order.count {
            let side = Double(min(remaining.width, remaining.height))
            var end = start + 1
            var sum = areas[start]
            while end < order.count {
                let candidate = sum + areas[end]
                if worst(areas[start...end], sum: candidate, side: side) <= worst(areas[start..<end], sum: sum, side: side) {
                    sum = candidate; end += 1
                } else { break }
            }
            let isLast = end == order.count
            let horizontal = remaining.width >= remaining.height   // row becomes a column on the left
            if horizontal {
                let w = isLast ? remaining.width : CGFloat(sum / Double(remaining.height))
                var y = remaining.minY
                for k in start..<end {
                    let h = k == end - 1 ? remaining.maxY - y : CGFloat(areas[k] / Double(w))
                    result[order[k]] = CGRect(x: remaining.minX, y: y, width: w, height: h)
                    y += h
                }
                remaining = CGRect(x: remaining.minX + w, y: remaining.minY,
                                   width: max(0, remaining.width - w), height: remaining.height)
            } else {
                let h = isLast ? remaining.height : CGFloat(sum / Double(remaining.width))
                var x = remaining.minX
                for k in start..<end {
                    let w = k == end - 1 ? remaining.maxX - x : CGFloat(areas[k] / Double(h))
                    result[order[k]] = CGRect(x: x, y: remaining.minY, width: w, height: h)
                    x += w
                }
                remaining = CGRect(x: remaining.minX, y: remaining.minY + h,
                                   width: remaining.width, height: max(0, remaining.height - h))
            }
            start = end
        }
        return result
    }

    /// Worst aspect ratio of a row with total area `sum` laid along a side of length `side`.
    private static func worst(_ row: ArraySlice<Double>, sum: Double, side: Double) -> Double {
        guard let mx = row.max(), let mn = row.min(), mn > 0, side > 0 else { return .infinity }
        let s2 = sum * sum, w2 = side * side
        return max(w2 * mx / s2, s2 / (w2 * mn))
    }
}

/// Memoises the treemap layout per (node revision, canvas size): hover, selection and redraws reuse it.
final class TreemapLayoutCache {
    static let inset: CGFloat = 3
    private(set) var computeCount = 0
    private var revision: Int?
    private var size: CGSize = .zero
    private var rects: [CGRect] = []

    func rects(for tiles: [SpaceNode], revision: Int, size: CGSize) -> [CGRect] {
        if self.revision == revision, self.size == size { return rects }
        computeCount += 1
        self.revision = revision
        self.size = size
        rects = Treemap.layout(values: tiles.map { Double(max($0.size, 0)) },
                               in: CGRect(origin: .zero, size: size).insetBy(dx: Self.inset, dy: Self.inset))
        return rects
    }
}
