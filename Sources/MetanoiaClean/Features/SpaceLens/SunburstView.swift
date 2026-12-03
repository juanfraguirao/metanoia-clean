import SwiftUI
import AppKit

// MARK: - Geometry (pure, testable)

/// Polar layout of the "little world": a planet in the centre and one ring of arcs around it.
/// Angles are in radians measured clockwise from 12 o'clock.
enum SunburstGeometry {
    struct Arc: Equatable {
        let index: Int          // index in the tiles array
        let start: Double
        let end: Double
        var mid: Double { (start + end) / 2 }
        var span: Double { end - start }
    }

    struct Metrics: Equatable {
        let center: CGPoint
        let planetR: CGFloat
        let innerR: CGFloat
        let outerR: CGFloat

        init(size: CGSize) {
            center = CGPoint(x: size.width / 2, y: size.height / 2)
            let half = max(min(size.width, size.height) / 2 - 24, 40)
            outerR = half
            planetR = max(34, half * 0.34)
            innerR = planetR + 12
        }
    }

    enum Hit: Equatable { case none, planet, arc(Int) }

    /// One arc per positive size, angle proportional to size.
    static func arcs(sizes: [Int64]) -> [Arc] {
        let total = sizes.reduce(0.0) { $0 + Double(max($1, 0)) }
        guard total > 0 else { return [] }
        var out: [Arc] = []
        var acc = 0.0
        for (i, s) in sizes.enumerated() where s > 0 {
            let a0 = acc / total * 2 * .pi
            acc += Double(s)
            out.append(Arc(index: i, start: a0, end: acc / total * 2 * .pi))
        }
        return out
    }

    static func point(center: CGPoint, radius: CGFloat, angle: Double) -> CGPoint {
        CGPoint(x: center.x + radius * CGFloat(sin(angle)), y: center.y - radius * CGFloat(cos(angle)))
    }

    /// Angle + radius hit test (no bounding boxes). `extra` widens the outer edge for a lifted arc.
    static func hit(_ p: CGPoint, metrics m: Metrics, arcs: [Arc], extra: CGFloat = 0) -> Hit {
        let dx = Double(p.x - m.center.x), dy = Double(p.y - m.center.y)
        let r = CGFloat((dx * dx + dy * dy).squareRoot())
        if r < m.innerR - 4 { return .planet }
        guard r >= m.innerR, r <= m.outerR + extra else { return .none }
        var a = atan2(dx, -dy)
        if a < 0 { a += 2 * .pi }
        for arc in arcs where a >= arc.start && a < arc.end { return .arc(arc.index) }
        return .none
    }
}

// MARK: - View

struct SunburstView: View {
    let tiles: [SpaceNode]
    let title: String
    let totalSize: Int64
    let canGoUp: Bool
    let goUp: () -> Void
    let hover: SpaceHover
    let selection: Set<String>
    let actions: SpaceNodeActions

    @ObservedObject private var hoverObject: SpaceHover
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: Double = 0
    @State private var lift: Double = 0
    @State private var overPlanet = false

    init(tiles: [SpaceNode], title: String, totalSize: Int64, canGoUp: Bool, goUp: @escaping () -> Void,
         hover: SpaceHover, selection: Set<String>, actions: SpaceNodeActions) {
        self.tiles = tiles; self.title = title; self.totalSize = totalSize; self.canGoUp = canGoUp
        self.goUp = goUp; self.hover = hover; self.selection = selection; self.actions = actions
        _hoverObject = ObservedObject(wrappedValue: hover)
    }

    private var arcs: [SunburstGeometry.Arc] { SunburstGeometry.arcs(sizes: tiles.map(\.size)) }
    private var hoveredNode: SpaceNode? {
        guard let id = hoverObject.id else { return nil }
        return tiles.first { $0.id == id }
    }

    var body: some View {
        GeometryReader { geo in
            let metrics = SunburstGeometry.Metrics(size: geo.size)
            let arcs = self.arcs
            ZStack {
                SunburstCanvas(tiles: tiles, arcs: arcs, metrics: metrics, selection: selection,
                               hoverID: hoverObject.id, overPlanet: overPlanet && canGoUp,
                               reduceMotion: reduceMotion, progress: progress, lift: lift)
                    .accessibilityChildren {
                        if canGoUp { Text(L("lens.back")).accessibilityAction { goUp() } }
                        ForEach(tiles) { node in
                            Text("\(node.name), \(node.sizeText)")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction(named: Text(L("common.selected"))) { actions.toggle(node) }
                                .accessibilityAction(named: Text(L("lens.open"))) { if node.canEnter { actions.enter(node) } }
                                .accessibilityAction(named: Text(L("common.revealInFinder"))) { actions.reveal(node) }
                                .accessibilityAction(named: Text(L("large.copyPath"))) { actions.copyPath(node) }
                                .accessibilityAction(named: Text(L("lens.moveToTrashMenu"))) { actions.trash(node) }
                        }
                    }
                PlanetLabel(title: title, totalSize: totalSize, hovered: hoveredNode, canGoUp: canGoUp,
                            highlighted: overPlanet && canGoUp)
                    .frame(width: metrics.planetR * 1.55)
                    .position(metrics.center)
                    .allowsHitTesting(false)
                    .opacity(progress)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    let h = SunburstGeometry.hit(p, metrics: metrics, arcs: arcs, extra: 8)
                    let id: String? = { if case .arc(let i) = h, i < tiles.count { return tiles[i].id } else { return nil } }()
                    if id != hover.id { hover.id = id }
                    let planet = h == .planet
                    if planet != overPlanet { overPlanet = planet }
                case .ended:
                    hover.id = nil
                    overPlanet = false
                }
            }
            // Single click selects (or goes up on the planet), double click enters: same as the old treemap.
            .gesture(
                SpatialTapGesture(count: 2).onEnded { e in
                    switch SunburstGeometry.hit(e.location, metrics: metrics, arcs: arcs, extra: 8) {
                    case .arc(let i): if i < tiles.count { actions.enter(tiles[i]) }
                    case .planet: if canGoUp { goUp() }
                    case .none: break
                    }
                }
                .exclusively(before: SpatialTapGesture().onEnded { e in
                    switch SunburstGeometry.hit(e.location, metrics: metrics, arcs: arcs, extra: 8) {
                    case .arc(let i): if i < tiles.count { actions.toggle(tiles[i]) }
                    case .planet: if canGoUp { goUp() }
                    case .none: break
                    }
                })
            )
            .contextMenu {
                if let node = hoveredNode { SpaceNodeMenu(node: node, actions: actions) }
            }
        }
        .onAppear {
            progress = 0
            withAnimation(.easeOut(duration: reduceMotion ? 0.2 : 0.35)) { progress = 1 }
        }
        .onChange(of: hoverObject.id) { _, new in
            lift = 0
            guard new != nil, !reduceMotion else { if new != nil { lift = 1 }; return }
            DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.14)) { lift = 1 } }
        }
    }
}

// MARK: - Centre of the planet

private struct PlanetLabel: View {
    let title: String
    let totalSize: Int64
    let hovered: SpaceNode?
    let canGoUp: Bool
    let highlighted: Bool

    var body: some View {
        VStack(spacing: 3) {
            if let n = hovered {
                Text(n.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
                    .truncationMode(.middle)
                Text(n.sizeText).font(.mcLabel(11)).foregroundStyle(Theme.gold)
                if totalSize > 0 {
                    Text(String(format: "%.1f%%", Double(max(n.size, 0)) / Double(totalSize) * 100))
                        .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.muted)
                }
            } else {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
                    .truncationMode(.middle)
                SizeText(bytes: totalSize, font: .system(size: 11.5, weight: .semibold, design: .monospaced))
                if canGoUp {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.up").font(.system(size: 8, weight: .bold))
                        Text(L("lens.hint.up")).font(.system(size: 9.5))
                    }
                    .foregroundStyle(highlighted ? Theme.gold : Theme.muted)
                    .padding(.top, 2)
                }
            }
        }
        .foregroundStyle(Theme.text)
        .animation(nil, value: hovered?.id)
    }
}

// MARK: - Drawing

/// Animatable canvas: `progress` drives the grow-out + sweep entrance, `lift` the hover lift.
private struct SunburstCanvas: View, @preconcurrency Animatable {
    let tiles: [SpaceNode]
    let arcs: [SunburstGeometry.Arc]
    let metrics: SunburstGeometry.Metrics
    let selection: Set<String>
    let hoverID: String?
    let overPlanet: Bool
    let reduceMotion: Bool
    var progress: Double
    var lift: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, lift) }
        set { progress = newValue.first; lift = newValue.second }
    }

    private static let dirColors: [UInt32] = [0xC9922F, 0x6B3BB8, 0xE0A83A, 0x5A2FA8, 0xA9772A, 0x7B4FCB]
    private static let fileColors: [UInt32] = [0x5A5068, 0x4A4258, 0x655A74]
    private static let gap: CGFloat = 2
    private static let inset: CGFloat = 1.5

    private func color(_ node: SpaceNode, order: Int) -> Color {
        switch node.kind {
        case .free: return Color(hex: 0x1A1A1A)
        case .other, .merged: return Color(hex: 0x303030)
        case .item:
            if selection.contains(node.id) { return Color(hex: 0xF2BD52) }
            if node.isDirectory { return Color(hex: Self.dirColors[order % Self.dirColors.count]) }
            return Color(hex: Self.fileColors[order % Self.fileColors.count])
        }
    }

    private func sector(c: CGPoint, r0: CGFloat, r1: CGFloat, a0: Double, a1: Double) -> Path? {
        let i0 = Double((Self.gap / 2 + Self.inset) / max(r0, 1)), i1 = Double((Self.gap / 2 + Self.inset) / max(r1, 1))
        let s0 = a0 + i0, e0 = a1 - i0, s1 = a0 + i1, e1 = a1 - i1
        guard e0 > s0, e1 > s1, r1 - r0 > 2 * Self.inset + 1 else { return nil }
        var p = Path()
        let ro = r1 - Self.inset, ri = r0 + Self.inset
        let n = max(2, Int(ceil((e1 - s1) / 0.05)))
        for k in 0...n {
            let t = Double(k) / Double(n)
            let pt = SunburstGeometry.point(center: c, radius: ro, angle: s1 + (e1 - s1) * t)
            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        for k in (0...n).reversed() {
            let t = Double(k) / Double(n)
            p.addLine(to: SunburstGeometry.point(center: c, radius: ri, angle: s0 + (e0 - s0) * t))
        }
        p.closeSubpath()
        return p
    }

    private func short(_ s: String) -> String {
        s.count > 20 ? String(s.prefix(9)) + "…" + String(s.suffix(9)) : s
    }

    var body: some View {
        Canvas { ctx, _ in
            let m = metrics, c = m.center
            // Decorative world: faint orbit, track and a few dots.
            let orbit = Path(ellipseIn: CGRect(x: c.x - m.outerR - 12, y: c.y - m.outerR - 12,
                                               width: (m.outerR + 12) * 2, height: (m.outerR + 12) * 2))
            ctx.stroke(orbit, with: .color(Theme.line2.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
            for a in [0.7, 2.3, 4.1, 5.4] {
                let p = SunburstGeometry.point(center: c, radius: m.outerR + 12, angle: a)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)),
                         with: .color(Theme.gold.opacity(0.35)))
            }
            let mid = (m.innerR + m.outerR) / 2
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - mid, y: c.y - mid, width: mid * 2, height: mid * 2)),
                       with: .color(Theme.line.opacity(0.9)), lineWidth: m.outerR - m.innerR)

            // Planet.
            let planet = Path(ellipseIn: CGRect(x: c.x - m.planetR, y: c.y - m.planetR, width: m.planetR * 2, height: m.planetR * 2))
            ctx.fill(planet, with: .color(Color(hex: 0x14111D)))
            ctx.stroke(planet, with: .color(overPlanet ? Theme.gold : Theme.line2), lineWidth: overPlanet ? 1.5 : 1)
            let inner = m.planetR * 0.86
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - inner, y: c.y - inner, width: inner * 2, height: inner * 2)),
                       with: .color(Theme.line2.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [1, 4]))

            // Arcs.
            let thickness = m.outerR - m.innerR
            for (order, arc) in arcs.enumerated() where arc.index < tiles.count {
                let node = tiles[arc.index]
                let delay = Stagger.delay(order) / 0.33 * 0.3
                let local = reduceMotion ? 1 : min(max((progress - delay) / 0.7, 0), 1)
                var a0 = arc.start, a1 = arc.end
                if !reduceMotion { let sweep = (1 - local) * 0.6; a0 += sweep; a1 += sweep }
                let r1 = m.innerR + thickness * CGFloat(local)
                let isHover = node.id == hoverID
                var center = c
                if isHover {
                    let d = 5 * CGFloat(lift)
                    center = CGPoint(x: c.x + d * CGFloat(sin(arc.mid)), y: c.y - d * CGFloat(cos(arc.mid)))
                }
                guard let path = sector(c: center, r0: m.innerR, r1: r1, a0: a0, a1: a1) else { continue }
                let selected = selection.contains(node.id)
                var opacity = reduceMotion ? progress : min(local * 1.4, 1)
                if node.isProtected && node.kind == .item { opacity *= 0.62 }
                if node.isPending { opacity *= 0.6 }
                if hoverID != nil && !isHover { opacity *= 1 - 0.28 * lift }
                let fill = color(node, order: order)
                var layer = ctx
                layer.opacity = opacity
                layer.fill(path, with: .color(fill))
                layer.stroke(path, with: .color(fill), style: StrokeStyle(lineWidth: Self.inset * 2, lineJoin: .round))
                if isHover { layer.fill(path, with: .color(.white.opacity(0.14 * lift))) }
                if node.kind == .free {
                    layer.stroke(path, with: .color(Theme.line2), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                if selected { layer.stroke(path, with: .color(Theme.text), style: StrokeStyle(lineWidth: 2, lineJoin: .round)) }

                // Label when it fits (horizontal text, so check both extents at this angle).
                if progress >= 1 {
                    let rm = (m.innerR + m.outerR) / 2
                    guard CGFloat(arc.span) * rm >= 34 else { continue }
                    let fg: Color = selected ? .black : Theme.text
                    let nameT = ctx.resolve(Text(short(node.name)).font(.system(size: 11, weight: .semibold)).foregroundStyle(fg))
                    let sizeT = ctx.resolve(Text(node.sizeText).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(fg.opacity(0.8)))
                    let w = max(nameT.measure(in: CGSize(width: 400, height: 40)).width,
                                sizeT.measure(in: CGSize(width: 400, height: 40)).width)
                    let p = SunburstGeometry.point(center: center, radius: rm, angle: arc.mid)
                    // The whole label box must sit inside this arc (radius and angle), so labels
                    // never spill into a neighbour.
                    let hw = (w + 8) / 2, hh: CGFloat = 15
                    let corners = [CGPoint(x: p.x - hw, y: p.y - hh), CGPoint(x: p.x + hw, y: p.y - hh),
                                   CGPoint(x: p.x - hw, y: p.y + hh), CGPoint(x: p.x + hw, y: p.y + hh)]
                    let fits = corners.allSatisfy { c in
                        let dx = Double(c.x - center.x), dy = Double(c.y - center.y)
                        let r = CGFloat((dx * dx + dy * dy).squareRoot())
                        guard r >= m.innerR + 2, r <= m.outerR - 2 else { return false }
                        var a = atan2(dx, -dy); if a < 0 { a += 2 * .pi }
                        return a >= arc.start + 0.02 && a <= arc.end - 0.02
                    }
                    guard fits else { continue }
                    ctx.draw(nameT, at: CGPoint(x: p.x, y: p.y - 6), anchor: .center)
                    ctx.draw(sizeT, at: CGPoint(x: p.x, y: p.y + 7), anchor: .center)
                }
            }
        }
    }
}
