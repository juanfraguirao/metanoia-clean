import XCTest
@testable import MetanoiaClean

final class SunburstTests: XCTestCase {
    func testArcsAreProportionalAndCoverTheCircle() {
        let arcs = SunburstGeometry.arcs(sizes: [300, 0, 100])
        XCTAssertEqual(arcs.map(\.index), [0, 2])
        XCTAssertEqual(arcs[0].span, 1.5 * .pi, accuracy: 1e-9)
        XCTAssertEqual(arcs[1].end, 2 * .pi, accuracy: 1e-9)
    }

    func testHitUsesAngleAndRadius() {
        let m = SunburstGeometry.Metrics(size: CGSize(width: 400, height: 400))
        let arcs = SunburstGeometry.arcs(sizes: [100, 100])   // first = right half (clockwise from top)
        let r = (m.innerR + m.outerR) / 2
        XCTAssertEqual(SunburstGeometry.hit(CGPoint(x: m.center.x + r, y: m.center.y), metrics: m, arcs: arcs), .arc(0))
        XCTAssertEqual(SunburstGeometry.hit(CGPoint(x: m.center.x - r, y: m.center.y), metrics: m, arcs: arcs), .arc(1))
        XCTAssertEqual(SunburstGeometry.hit(m.center, metrics: m, arcs: arcs), .planet)
        XCTAssertEqual(SunburstGeometry.hit(CGPoint(x: m.center.x + m.outerR + 30, y: m.center.y), metrics: m, arcs: arcs), .none)
    }
}
