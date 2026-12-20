import SwiftUI

enum WeekCampusScene: Equatable, Sendable {
    case arrival, studying, changed, rest, planning
}

/// The clock tower belongs to the weekly view. Its roof, windows and the path
/// across campus survive the reduction from an empty term to a compact header.
struct WeekCampusArt: View {
    let persona: CampusPersona
    let density: DecorationDensity
    let scene: WeekCampusScene
    let ink: Color
    let paper: Color
    var response: Bool = false

    var body: some View {
        GeometryReader { proxy in
            if density.showsCharacter {
                let scale = min(proxy.size.width / 128, proxy.size.height / 74)
                let figure = placement
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in
                        WeekCampusDrawing(context: context, ink: ink, paper: paper,
                                          rich: density.showsExtras, response: response).draw(scene)
                    }
                    InkFigure(persona: persona, pose: figure.pose, ink: ink, paper: paper, response: response)
                        .frame(width: figure.height * 0.6, height: figure.height)
                        .position(x: figure.x, y: figure.bottom - figure.height / 2)
                }
                .frame(width: 128, height: 74)
                .scaleEffect(scale)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // The cat walks on four paws and fills the lower half of its drawing.
    // Keep the feet on the path, the book on the desktop and the seat at y = 44.
    private var placement: (pose: InkPose, x: CGFloat, bottom: CGFloat, height: CGFloat) {
        let cat = persona == .cat
        switch scene {
        case .arrival:
            return (.walk, response ? (cat ? 35 : 40) : 32, 69, cat ? 103 : 65)
        case .changed:
            return (.walk, response ? (cat ? 30 : 34) : 29, 69, cat ? 94 : 65)
        case .studying:
            // InkFigure draws the desktop at 98% of the frame height.
            let height: CGFloat = 92
            return (.reading, 33, 69 + height * 0.02, height)
        case .rest:
            let height: CGFloat = 67
            return (.seated, 44, 44 + height * 0.4, height)
        case .planning:
            return (.standing, 29, 69, cat ? 88 : 65)
        }
    }
}

private struct WeekCampusDrawing {
    var context: GraphicsContext
    let ink: Color
    let paper: Color
    let rich: Bool
    let response: Bool

    func draw(_ scene: WeekCampusScene) {
        switch scene {
        case .arrival:
            sun(x: 66, y: response ? 12 : 17)
            tower(x: 95, baseline: 69, scale: 0.86)
            if rich { tree(x: 122, ground: 69, height: 28) }
        case .changed:
            tower(x: 106, baseline: 69, scale: 0.66)
            if rich { sun(x: 70, y: 13) }
            signpost()
        case .studying:
            library()
        case .rest:
            evening()
        case .planning:
            almanac()
        }
        if scene != .rest { line([(1, 69), (127, 69)], weight: 1.4) }
    }

    private func line(_ points: [(CGFloat, CGFloat)], weight: CGFloat = 1.25,
                      color: Color? = nil) {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        context.stroke(path, with: .color(color ?? ink),
                       style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round))
    }

    private func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                       _ color: Color, radius: CGFloat = 0) {
        let bounds = CGRect(x: x, y: y, width: w, height: h)
        context.fill(Path(roundedRect: bounds, cornerRadius: radius), with: .color(color))
    }

    private func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
        let bounds = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
        context.fill(Path(ellipseIn: bounds), with: .color(color))
    }

    private func sun(x: CGFloat, y: CGFloat) {
        if rich {
            let light = GraphicsContext.Shading.radialGradient(
                Gradient(colors: [ink.opacity(0.15), ink.opacity(0)]),
                center: CGPoint(x: x, y: y), startRadius: 4, endRadius: 15)
            context.fill(Path(ellipseIn: CGRect(x: x - 15, y: y - 15, width: 30, height: 30)), with: light)
        }
        disc(x, y, 5, ink)
    }

    // Draw the same landmark in the distance, at the gate or through a window.
    private func tower(x: CGFloat, baseline: CGFloat, scale: CGFloat) {
        var site = self
        site.context.translateBy(x: x, y: baseline - 64 * scale)
        site.context.scaleBy(x: scale, y: scale)
        site.belfry()
    }

    private func belfry() {
        block(-28, 40, 56, 24, ink.opacity(0.32))
        block(-29, 38, 58, 2, ink.opacity(0.85))
        for x: CGFloat in [-24, -17, 13, 20] {
            block(x, 44, 4, 7, paper, radius: 0.7)
            if rich { block(x, 54, 4, 6, ink.opacity(0.55), radius: 0.7) }
        }
        block(-10, 20, 20, 44, paper)
        block(-10, 20, 20, 44, ink.opacity(0.64))
        block(-12, 36, 24, 2, ink.opacity(0.8))
        block(-12, 19, 24, 2, ink.opacity(0.8))
        var roof = Path()
        roof.addLines([CGPoint(x: -11, y: 18), CGPoint(x: 0, y: 3), CGPoint(x: 11, y: 18)])
        roof.closeSubpath()
        context.fill(roof, with: .color(ink.opacity(0.76)))
        if rich {
            line([(0, 0), (0, 5)], weight: 1.25)
            line([(0, 4), (-4, 17)], color: paper.opacity(0.78))
            for x: CGFloat in [-6, -1, 4] { block(x, 41, 2, 7, paper, radius: 1) }
        }
        disc(0, 28, 6.7, paper)
        line([(0, 24), (0, 28), (3, 30)], weight: 2)
        block(-4, 51, 8, 13, paper, radius: 4)
        block(-4, 56, 8, 8, paper)
    }

    private func tree(x: CGFloat, ground: CGFloat, height: CGFloat) {
        let top = ground - height
        let canopy = CGRect(x: x - height * 0.19, y: top, width: height * 0.38, height: height * 0.76)
        context.fill(Path(ellipseIn: canopy), with: .color(ink.opacity(0.78)))
        line([(x, ground), (x, top + height * 0.65)], weight: 1.4)
        line([(x, top + height * 0.69), (x, top + height * 0.38)], color: paper)
    }

    private func signpost() {
        line([(70, 31), (70, 69)], weight: 2.4)
        var arrow = Path()
        arrow.addLines([CGPoint(x: 59, y: 32), CGPoint(x: 78, y: 32), CGPoint(x: 85, y: 39),
                        CGPoint(x: 78, y: 46), CGPoint(x: 59, y: 46)])
        arrow.closeSubpath()
        context.fill(arrow, with: .color(ink))
        line([(64, 39), (78, 39)], weight: 1.8, color: paper)
        line([(75, 36), (78, 39), (75, 42)], weight: 1.8, color: paper)
        if rich {
            line([(60, 69), (58, 64)], weight: 1.5)
            line([(61, 69), (64, 62)], weight: 1.5)
        }
    }

    private func library() {
        // An open book against the library window. The tabletop is the horizon.
        let window = Path(roundedRect: CGRect(x: 69, y: 6, width: 54, height: 48), cornerRadius: 4)
        var view = self
        view.context.clip(to: window)
        view.context.fill(window, with: .color(ink.opacity(0.12)))
        view.tower(x: 107, baseline: 55, scale: 0.66)
        view.sun(x: 82, y: response ? 15 : 21)
        if rich { view.tree(x: 79, ground: 55, height: 23) }
        line([(93, 6), (93, 54)], weight: 2.2, color: paper)
        context.stroke(window, with: .color(ink.opacity(0.78)), lineWidth: 1.3)
        line([(66, 54), (126, 54)], weight: 1.7)
        block(83, 64, 30, 5, ink, radius: 1.8)
        block(86, 58, 28, 5, ink, radius: 1.8)
        block(85, 65.5, 12, 2, paper)
        block(102, 59.5, 10, 2, paper)
    }

    private func evening() {
        tower(x: 105, baseline: 44, scale: 0.60)
        tree(x: 11, ground: 44, height: 35)
        disc(77, 12, 7, ink)
        disc(80, 9, 6.5, paper)
        if rich {
            disc(87, 8, 1.3, ink)
            disc(92, 14, 1, ink)
            tree(x: 20, ground: 44, height: 17)
        }
        line([(1, 44), (127, 44)], weight: 1.5)
        block(13, 44, 59, 2.5, ink.opacity(0.78), radius: 1)
        for x: CGFloat in [17, 67] {
            line([(x, 46), (x, 66)], weight: 1.5, color: ink.opacity(0.68))
        }
    }

    private func almanac() {
        // An unfilled page suggests planning rather than made-up course dates.
        tower(x: 107, baseline: 69, scale: 0.72)
        if rich { sun(x: 64, y: 10) }
        block(55, 23, 44, 46, paper, radius: 6)
        block(56, 24, 41, 45, ink.opacity(0.76), radius: 6)
        block(58, 35, 37, 32, paper, radius: 4)
        for x: CGFloat in [65, 87] {
            block(x - 2, 19, 4, 11, paper, radius: 2)
            block(x - 1, 19, 2, 10, ink, radius: 1)
        }
        for column in 0..<4 {
            let x = 63 + CGFloat(column) * 9
            for row in 0..<3 {
                let y = 42 + CGFloat(row) * 9
                disc(x, y, 2.25, ink.opacity(0.34))
            }
        }
        if response {
            disc(84, 54, 11, ink)
            line([(79, 54), (83, 58), (90, 50)], weight: 2.5, color: paper)
        }
        if rich { tree(x: 121, ground: 69, height: 27) }
    }
}
